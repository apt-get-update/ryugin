#!/bin/sh
# tests/silica.sh PHONE [PAGE...]: Ryūgin's Silica UI (Keel) on a Sailfish OS phone, from
# this PC, with a picture of each page. Builds (packaging/sailfish/build.sh,
# NOBUILD=1 skips it), copies the binary, qml/ and qml-sailfish/ to ~/ryugin-silica on the
# phone (nothing is installed; Keel must be), starts it once per page (RYUGIN_PAGE, empty:
# the first page) and saves the window as tests/phone/<page>.png, with the log beside it.
# PLAY=1 plays first (MPRIS); the page "cover" draws the home screen's card over the
# window. PAUSE=1 pauses after playing. SCROLL=1 keeps it open 60 s and logs where the
# page is each frame it moves ("scroll:"), while someone scrolls it. LANDSCAPE=1 turns
# the device to landscape. PERF=1 opens and closes a page for 20 s and logs the slow
# frames ("perf:"); PERF=Page:fling flings the page's list instead. Each run logs the
# app's memory before it quits ("mem:"). KEYBOARD=1 opens the keyboard on the page's first text field.
# LOCALE (e.g. en_GB.utf8): the app's language, else the phone's.
# OFFLINE=1 (no PAGE): the offline round, silent (nothing plays), the phone's network left
# on (ssh needs it). Run 1, online: the first album known pinned, its songs downloaded (5 min
# at most), then each one whole in ~/.local/share/dragon/ryugin/pinned (the app writes in
# its data folder). Run 2, Navidrome out of reach (a dead port): the albums, that album,
# the queue and search, each with Api offline, the album listing its songs from the pin's
# kept list. Run 3: that album unpinned and its songs gone, only when run 1 pinned it (the
# user's own pins stay his). Files: tests/phone/pin-*, offline-*, unpin-*.
# Each run then checks the app still runs and quits when asked (as closing its card asks),
# and fails on a crash or a QML error (a broken assignment, a binding loop); the script
# exits 1 if any page failed.
set -e
cd "$(dirname "$0")/.."
phone=${1:?usage: tests/silica.sh PHONE [PAGE...]}
shift
[ -n "$NOBUILD" ] || packaging/sailfish/build.sh >/dev/null
tar chf - ryugin qml qml-sailfish | ssh "$phone" 'rm -rf ryugin-silica && mkdir ryugin-silica && tar xf - -C ryugin-silica'
mkdir -p tests/phone
out=$(mktemp)
trap 'rm -f "$out"' EXIT
# pages PAGE...: each page once, as the switches say (and the offline round's pin, dead and
# unpin; tag: its files' prefix).
pages() {
for page in "$@"; do
    [ "$page" = home ] && p= || p=$page
    name=$tag$page
    ssh "$phone" "sh -s '$p' '$PLAY' '$PAUSE' '$SCROLL' '$LANDSCAPE' '$PERF' '$KEYBOARD' '$LOCALE' '$pin' '$dead' '$unpin'" <<'EOF'
dir=$HOME/ryugin-silica
log=$HOME/.cache/dragon/ryugin/ryugin/ryugin.log
# Until every copy is gone: one still on D-Bus makes the next show it and quit (one copy).
pkill -f '^/usr/bin/ryugin' || true; pkill -f "^$dir/ryugin" || true
i=0; while pgrep -f "ryugin$|ryugin " >/dev/null && [ $i -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
dbus-send --system --type=method_call --dest=com.nokia.mce /com/nokia/mce/request com.nokia.mce.request.req_display_state_on
rm -f /tmp/ryugin-shot.png "$log" # an old "shot:" would end the run at once
. /etc/locale.conf 2>/dev/null; [ -z "$8" ] || LANG=$8; export LANG
RYUGIN_QML=$dir/qml-sailfish RYUGIN_PAGE=$1 RYUGIN_SHOT=/tmp/ryugin-shot.png RYUGIN_SCROLL=$4 RYUGIN_LANDSCAPE=$5 RYUGIN_PERF=$6 RYUGIN_KEYBOARD=$7 RYUGIN_PIN=$9 RYUGIN_OFFLINE=${10} RYUGIN_UNPIN=${11} setsid "$dir/ryugin" </dev/null >/dev/null 2>&1 &
if [ -n "$2" ]; then
    sleep 3
    dbus-send --session --type=method_call --dest=org.mpris.MediaPlayer2.ryugin /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player.Play
    [ -z "$3" ] || { sleep 2; dbus-send --session --type=method_call --dest=org.mpris.MediaPlayer2.ryugin /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player.Pause; }
fi
# The picture is whole once the log says so.
i=0; while ! grep -q "^.*shot:" "$log" 2>/dev/null && [ $i -lt 30 ]; do sleep 0.5; i=$((i + 1)); done
[ -z "$4" ] || sleep 60
[ -z "$6" ] || sleep 18
[ -z "$7" ] || sleep 3 # the keyboard opens at 3 s
# The pin's songs on the device, or not (5 min at most).
i=0; while [ -n "$9" ] && ! grep -q "pin: done\|pin: error\|pin: metered" "$log" && [ $i -lt 300 ]; do sleep 1; i=$((i + 1)); done
# Still running, then gone within 3 s of a quit (MPRIS Quit: the card's close asks the same).
if ! pgrep -f "^$dir/ryugin" >/dev/null; then
    echo "FAIL   : not running any more (a crash?)"
else
    pid=$(pgrep -f "^$dir/ryugin" | head -1)
    awk '/^VmRSS/ { r = $2 } /^RssAnon/ { a = $2 } /^Threads/ { t = $2 } END { printf "mem: rss %d MB, own %d MB, threads %d\n", r / 1024, a / 1024, t }' "/proc/$pid/status"
    dbus-send --session --type=method_call --dest=org.mpris.MediaPlayer2.ryugin /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Quit
    i=0; while pgrep -f "^$dir/ryugin" >/dev/null && [ $i -lt 12 ]; do sleep 0.25; i=$((i + 1)); done
    if pgrep -f "^$dir/ryugin" >/dev/null; then echo "FAIL   : did not quit"; pkill -9 -f "^$dir/ryugin"; fi
fi
grep -q "native crash\|SIGSEGV\|fatal error" "$log" && echo "FAIL   : a crash in the log"
grep "keyboard:" "$log" || true
EOF
    scp -q "$phone:/tmp/ryugin-shot.png" "tests/phone/$name.png" || echo "FAIL   : no picture of $page"
    scp -q "$phone:.cache/dragon/ryugin/ryugin/ryugin.log" "tests/phone/$name.log"
    grep -E "\[W\]|\[C\]|qml:.*rror" "tests/phone/$name.log" | grep -v "swap buffers\|libGLES_mali\|mapper.mediatek" || true
    # A broken assignment or a binding loop is a bug, not noise: the run fails on it.
    if grep -E "non-existent property|TypeError|ReferenceError|Binding loop|is not defined" "tests/phone/$name.log" >/dev/null; then
        echo "FAIL   : a QML error on $page"
    fi
    # A Subsonic token (32 hex, t=) in the log: the relay's URLs must hold none.
    if grep -Eq '(t%3D|[?&]t=)[0-9a-f]{32}' "tests/phone/$name.log"; then
        echo "FAIL   : a token in the log of $page"
    fi
    # A page left drawn behind the current one once the stack settles (SCROLL=1's panes trace).
    if grep -q "STRAY" "tests/phone/$name.log"; then
        grep "STRAY" "tests/phone/$name.log" | head -3
        echo "FAIL   : a page left drawn on $page"
    fi
done
}

# OFFLINE=1: the offline round. It reads the app's "pin:", "offline:", "mirror:", "tracks:"
# and "unpin:" lines (qml-sailfish/ryugin.qml).
offline() {
    PLAY='' PAUSE=''
    pinned=.local/share/dragon/ryugin/pinned
    # How many of the song ids given are whole files there.
    here() { ssh "$phone" "cd $pinned 2>/dev/null && for s in $*; do [ -s \"\$s\" ] && echo \"\$s\"; done" | wc -l; }
    pin=1 tag=pin-
    pages home
    pin='' log=tests/phone/pin-home.log
    album=$(awk '/pin: [^ ]+ (new|kept)$/ { print $(NF - 1), $NF; exit }' "$log")
    songs=$(sed -n 's/.*pin: songs //p' "$log" | head -1)
    id=${album% *}
    if [ -z "$album" ]; then
        echo "FAIL   : no album pinned (none known?)"
        return
    fi
    echo "pin    : album $album"
    if grep -q "pin: metered" "$log"; then
        echo "FAIL   : on mobile data, nothing downloaded: run it on Wi-Fi"
        return
    elif ! grep -q "pin: done" "$log"; then
        echo "FAIL   : its songs not on the device within 5 min ($(grep -o 'pin: error.*' "$log" || echo still downloading))"
        return
    fi
    n=$(set -- $songs; echo $#)
    have=$(here $songs)
    if [ "$n" -eq 0 ] || [ "$have" -ne "$n" ]; then
        echo "FAIL   : $have of its $n songs in ~/$pinned"
    else
        echo "pin    : its $n songs in ~/$pinned"
    fi
    # Nothing else on its way (no other pin): no half file may stay.
    if grep -q "pin: done .* loading 0" "$log" && ssh "$phone" "ls -a $pinned" | grep -q '^\.part-'; then
        echo "FAIL   : a .part file left in ~/$pinned"
    fi

    dead=1 tag=offline-
    pages AlbumsPage "AlbumPage?albumId=$id" QueuePage SearchPage
    for page in AlbumsPage "AlbumPage?albumId=$id" QueuePage SearchPage; do
        grep -q "offline: yes" "tests/phone/offline-$page.log" || echo "FAIL   : $page not offline"
    done
    log="tests/phone/offline-AlbumPage?albumId=$id.log"
    kept=$(sed -n "s/.*mirror: album $id \([0-9]*\) tracks.*/\1/p" "$log" | head -1)
    shown=$(sed -n 's/.*tracks: \([0-9]*\).*/\1/p' "$log" | tail -1)
    if [ -z "$kept" ] || [ "$kept" -eq 0 ] || [ "$shown" != "$kept" ]; then
        echo "FAIL   : the album offline: ${kept:-no} songs kept, ${shown:-none} listed"
    else
        echo "offline: the album lists its $kept songs kept"
    fi

    if [ "${album#* }" != new ]; then
        echo "unpin  : none (the album was the user's pin already)"
        return
    fi
    unpin=$id tag=unpin-
    pages home
    unpin='' dead='' log=tests/phone/unpin-home.log
    left=$(sed -n "s/.*unpin: $id done, \([0-9]*\) kept.*/\1/p" "$log" | head -1)
    have=$(here $songs)
    if [ -z "$left" ]; then
        echo "FAIL   : not unpinned ($(grep -o 'unpin:.*' "$log" || echo no unpin line))"
    elif [ "$have" -ne "$left" ]; then
        echo "FAIL   : unpinned, yet $have of its songs still in ~/$pinned ($left kept by other pins)"
    else
        echo "unpin  : done, its songs gone ($left kept by other pins)"
    fi
}

pin='' dead='' unpin='' tag=''
if [ -n "$OFFLINE" ]; then offline; else pages "${@:-home}"; fi 2>&1 | tee "$out"
! grep -q "^FAIL" "$out"
