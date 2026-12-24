#!/bin/sh
# Every test: code quality, Go unit tests, then the QML tests (logic and UI) against a mock Navidrome,
# headless. Usage: tests/run.sh [qmltestrunner args, e.g. -functions]
set -e
cd "$(dirname "$0")/.."
QT_BIN=${QT_BIN:-/usr/lib/qt6/bin} # Arch's Qt, or the Nix shell's (flake.nix)
tmp=$(mktemp -d)
# A whole run (no arguments) that fails after the lint: the tests badge turns red.
nargs=$# linted='' tested=''
failbadge() {
    [ "$1" -ne 0 ] && [ -n "$linted" ] && [ -z "$tested" ] && [ "$nargs" -eq 0 ] || return 0
    n=$(sed -n 's/^Totals: [0-9]* passed, \([0-9]*\) failed.*/\1/p' "$tmp/log" 2>/dev/null)
    if [ "${n:-0}" -gt 0 ]; then v="$n failed"; else v=failed; fi
    tests/badge.sh tests "$v" fail > docs/tests.svg
}
trap 'failbadge $?; kill "$mock" 2>/dev/null; rm -rf "$tmp"' EXIT

# Code quality: Go (.golangci.yml: vet, staticcheck, errors, complexity, length, copies)
# and QML, with no warning. qmllint's import check is off: it reports singletons that the
# qmldir declares (a qmllint bug); a broken import fails the QML tests anyway.
# Every tool runs; the lint badge counts their findings (file:line:col lines, qmllint's Warning).
rc=0
golangci-lint run ./app/... ./tests/... > "$tmp/lint" 2>&1 || rc=1 # not ./...: makepkg's packaging/arch/pkg is unreadable while it builds
golangci-lint run --build-tags silica ./app >> "$tmp/lint" 2>&1 || rc=1 # the Sailfish OS build too
"$QT_BIN/qmllint" -E -I qml --import disable -W 0 qml/*.qml >> "$tmp/lint" 2>&1 || rc=1
# A phone page that sets forwardNavigation replaces Silica's default (forward only to a
# page attached): it must ask pageStack.nextPage, or a forward swipe goes nowhere.
if grep -rnE '^\s*forwardNavigation:' qml-sailfish | grep -v 'nextPage(\|: false' >> "$tmp/lint"; then
    echo "  ^ forwardNavigation without pageStack.nextPage" >> "$tmp/lint"; rc=1
fi
cat "$tmp/lint"
if [ $rc -ne 0 ]; then
    n=$(grep -cE '^[^ :]+:[0-9]+:[0-9]+: |^Warning' "$tmp/lint" || true)
    if [ "$n" -gt 0 ]; then v="$n issues"; else v=failed; fi
    tests/badge.sh lint "$v" fail > docs/lint.svg
    exit 1
fi
tests/badge.sh lint clean > docs/lint.svg
linted=1
echo "PASS   : code quality (golangci-lint, qmllint)"
# Go's coverage: the unit tests and the real program's runs below, together.
cov="$tmp/cov"
mkdir -p "$cov"
make -s qm # the translations: the tests read the English, as the app loads it
# No session bus: no tray, no other player (the same in a sandbox and on a desktop).
DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent go test -covermode=atomic ./app -args -test.gocoverdir="$cov"

go build -o "$tmp/mock" ./tests/mocknavidrome
"$tmp/mock" -addr 127.0.0.1:4533 &
mock=$!
# Wait until it listens: 127.0.0.1:4533 in /proc/net/tcp (hex), state 0A; 5 s at most.
i=0
until grep -q " 0100007F:11B5 00000000:0000 0A " /proc/net/tcp; do
    i=$((i + 1)); [ $i -le 50 ] || { echo "the mock Navidrome does not start" >&2; exit 1; }
    sleep 0.1
done

QT_QPA_PLATFORM=offscreen XDG_CONFIG_HOME="$tmp/config" QML_XHR_ALLOW_FILE_READ=1 QT_LOGGING_RULES="qt.multimedia*=false" \
    "$QT_BIN/qmltestrunner" -input tests/qml -translation qml/translations/ryugin_eng_en.qm "$@" 2>&1 | tee "$tmp/log"
grep -q "^Totals: .* 0 failed" "$tmp/log"
# A QML warning is a bug too (a bad binding, a missing property); only the headless
# platform's own notes are allowed, and KDE Purpose's (KLocalizedQmlContext, ShareMenu.qml).
if grep "^QWARN" "$tmp/log" | grep -v "PulseAudioService\|does not support raise\|does not support propagateSizeHints\|id=unresizable\|id=late\|Cannot filter events for objects in a different thread"; then
    echo "QML warnings" >&2
    exit 1
fi
# The phone UI's host tests, against a Keel build: KEEL_QML=<keel build>/qml.
if [ -n "$KEEL_QML" ]; then
    QT_QPA_PLATFORM=offscreen XDG_CONFIG_HOME="$tmp/config" \
        "$QT_BIN/qmltestrunner" -import "$KEEL_QML" -input tests/sailfish 2>&1 | tee "$tmp/silica" | grep -E "^(PASS|FAIL|Totals)"
    grep -q "^Totals: .* 0 failed" "$tmp/silica"
else
    echo "SKIP   : tests/sailfish (KEEL_QML unset: a Keel build's qml/)"
fi

# The desktop's conditions, set here so the run does not depend on the session that starts
# it: qt6ct names the icon theme (hicolor, no config of its own), Umbriel the window border.
# A stub umbriel first in PATH: the border rule is written for the test, not the real one.
mkdir "$tmp/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/umbriel"
chmod +x "$tmp/bin/umbriel"
export PATH="$tmp/bin:$PATH" QT_QPA_PLATFORMTHEME=qt6ct XDG_CURRENT_DESKTOP=umbriel

# The real program, 6 s against the mock: Go, the tray, the global menu and Main.qml
# together must start without a QML error. No session bus, so a running player is not
# asked to show itself instead.
go build -covermode=atomic -o "$tmp/sgd" ./app
export GOCOVERDIR="$cov"
mkdir -p "$tmp/config/ryugin"
printf '[server]\nurl=http://127.0.0.1:4533\nuser=u\ntoken=t\nsalt=s\n' > "$tmp/config/ryugin/ryugin.conf"
# A KDE colour scheme (kdeglobals names it), as on Plasma: the app takes its colours.
printf '[General]\nColorScheme=Test\n' > "$tmp/config/kdeglobals"
mkdir -p "$tmp/home/.local/share/color-schemes"
printf '[Colors:Window]\nBackgroundNormal=30,26,16\nForegroundNormal=bad\n' > "$tmp/home/.local/share/color-schemes/Test.colors"
# An icon theme (hicolor here), with a sized SVG and a symbolic one (it wins), inheriting another.
icons="$tmp/home/.icons/hicolor"
mkdir -p "$icons/16/actions" "$icons/symbolic/actions"
printf '[Icon Theme]\nInherits=ryugin-test\n' > "$icons/index.theme"
svg='<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path d="M2 2h12v12H2z"/></svg>'
echo "$svg" > "$icons/16/actions/edit-find-symbolic.svg"
echo "$svg" > "$icons/symbolic/actions/edit-find-symbolic.svg"
echo "$svg" > "$icons/symbolic/actions/go-home-symbolic.svg"
HOME="$tmp/home" QT_QPA_PLATFORM=offscreen XDG_CONFIG_HOME="$tmp/config" RYUGIN_QML="$PWD/qml" DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent \
    timeout 6 "$tmp/sgd" > "$tmp/run.log" 2>&1 || [ $? -eq 124 ]
# "quit: terminated" (main_desktop.go): Main.qml loaded and the program ran until timeout's SIGTERM.
grep -q "quit: terminated" "$tmp/run.log" || { cat "$tmp/run.log"; echo "the program did not start" >&2; exit 1; }
if grep "qml/.*:[0-9]*:\|TypeError\|ReferenceError\|Binding loop" "$tmp/run.log"; then
    echo "the program logs QML errors" >&2
    exit 1
fi
echo "PASS   : the program starts cleanly"

# A broken Main.qml: it says so and exits.
mkdir "$tmp/bad"
echo "Item {" > "$tmp/bad/Main.qml"
if QT_QPA_PLATFORM=offscreen XDG_CONFIG_HOME="$tmp/config" RYUGIN_QML="$tmp/bad" DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent \
    "$tmp/sgd" 2>&1 | grep -q "QML failed to load"; then echo "PASS   : a broken Main.qml is reported"; else echo "FAIL   : a broken Main.qml" >&2; exit 1; fi

# The same program on a session bus of its own: MPRIS from QML through Go (mpris_test.go),
# and as on Sailfish OS (container_test.go).
HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/config" RYUGIN_BIN="$tmp/sgd" go test -count=1 -run 'TestProgramOn' ./app

# Every test passed: the README's badges (Go tests counted in the source, QML from Totals).
go=$(cat app/*_test.go | grep -c '^func Test')
qml=$(sed -n 's/^Totals: \([0-9]*\) passed.*/\1/p' "$tmp/log")
[ "$nargs" -gt 0 ] || tests/badge.sh tests "$((go + qml)) pass" > docs/tests.svg
tested=1

# 100 % of the Go code is run by the tests; the badge in the README says so.
go tool covdata textfmt -i="$cov" -o "$tmp/cov.txt"
go tool cover -func="$tmp/cov.txt" | awk '$NF != "100.0%"'
pct=$(go tool cover -func="$tmp/cov.txt" | awk '/^total:/ { print $NF }')
# In the Nix shell, no desktop theme (qt6ct, KDE's style): its code is not run. The gaps
# are shown, as a hint of how the app is elsewhere, and the badge is left as it is.
if [ -n "$IN_NIX_SHELL" ]; then
    echo "NOTE   : Go coverage $pct in the Nix shell (no desktop theme)"
    exit 0
fi
tests/badge.sh coverage "$pct" "$pct" > docs/coverage.svg
[ "$pct" = "100.0%" ] || { grep " 0$" "$tmp/cov.txt"; echo "Go coverage: $pct" >&2; exit 1; }
echo "PASS   : Go coverage $pct"
