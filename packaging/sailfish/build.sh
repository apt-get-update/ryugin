#!/bin/sh
# Builds the Sailfish OS package (aarch64) with the Sailfish SDK, and installs it on a phone.
#
#   build.sh                 build RPMS/ryugin-*.aarch64.rpm
#   build.sh install PHONE   build, then install on the phone at PHONE (its ssh name):
#                                 developer mode and SSH on, Chum with its testing repo
#   build.sh reef TESTED     build for Reef, check it as its review does, then sign it
#                                 (REEF_KEY: your gpg key id) and upload it (REEF_API_KEY);
#                                 TESTED: the releases tested on, the first one built for
#                                 (5.2.0.22,5.2.0.23). Without the keys it stops before.
#
# Needs go, aarch64-linux-gnu-gcc and rpm-tools here. Everything builds on this machine; the
# SDK's engine (VirtualBox) only runs the first time, to set its target up (Chum's Qt 6) and
# copy the phone's libraries into .sysroot/ (rm -rf .sysroot to do it again). A new
# BuildRequires in the spec (gstreamer-1.0 for the gapless C engine) needs that reset too:
# the pull and the library copy below run only on that first run. The engine is plain C
# (no QObject, no moc): nothing extra to generate.
# Env: SFOS (the SDK target's release, 5.1.0.11), SDK (~/SailfishOS). The UI is the native
# Silica one (qml-sailfish/, Keel: Silica on Qt 6).
# A package built for an older release runs on newer phones (5.1 target, 5.2 phone); the
# phone takes its Qt 6 from its own release's Chum.
set -e
cd "$(dirname "$0")/../.." # the repo
SFOS=${SFOS:-5.1.0.11}
SDK_DIR=${SDK:-$HOME/SailfishOS}
PATH=$SDK_DIR/bin:$PATH
T=SailfishOS-$SFOS-aarch64
R=$(echo "$SFOS" | cut -d. -f1,2)_aarch64 # Chum's repos: 5.1_aarch64 (Qt 6 is in testing)
target() { sfdk tools exec "$T" "$@"; }

S=$SDK_DIR/mersdk/targets/$T.default
L=$PWD/.sysroot
if [ ! -e "$L/lib/ld-linux-aarch64.so.1" ]; then
# The build engine's default route can point at the SDK's internal network (the emulator):
# send it through VirtualBox's NAT, or nothing downloads.
sfdk engine exec sudo sh -c 'PATH=/usr/sbin:/sbin:$PATH; ip route replace default via 10.0.2.2 dev eth0 2>/dev/null || { route del default; route add default gw 10.0.2.2 eth0; }' || true

if ! target ssu lr 2>/dev/null | grep -q "sailfishos:/chum:/testing/$R/"; then
    for repo in chum chum-testing; do target ssu rr $repo >/dev/null 2>&1 || true; done
    target ssu ar chum "https://repo.sailfishos.org/obs/sailfishos:/chum/$R/"
    target ssu ar chum-testing "https://repo.sailfishos.org/obs/sailfishos:/chum:/testing/$R/"
    target zypper ref -f
fi

sfdk -c target="$T" build-requires pull || true # the spec's BuildRequires (Qt 6, gstreamer devel) into the target

# The Go binary is cross-built on this machine: the SDK's engine is 32-bit, too small for
# Go's compiler on Qt's bindings. The C/C++ parts compile with Arch's aarch64 compiler
# against the target's files (the phone's glibc and Qt); its newer libstdc++ is linked in.
# The SDK keeps only the target's headers here: its libraries are copied once from the
# engine into .sysroot/ (lib64, where Arch's compiler does not look by itself).
    sfdk engine exec sh -c "cd /srv/*/targets/$T.default && tar -cf '$PWD/.sysroot.tar' \$(ls -d usr/lib64/*.so* usr/lib64/*.a usr/lib64/*.o usr/lib64/pulseaudio lib lib64 2>/dev/null)"
    rm -rf "$L" && mkdir -p "$L" && tar -C "$L" -xf .sysroot.tar && rm .sysroot.tar
    sfdk engine stop || true
fi
command -v aarch64-linux-gnu-g++ >/dev/null || { echo "install aarch64-linux-gnu-gcc" >&2; exit 1; }
export PKG_CONFIG_SYSROOT_DIR="$S" PKG_CONFIG_LIBDIR="$S/usr/lib64/pkgconfig:$S/usr/share/pkgconfig" \
    CC="aarch64-linux-gnu-gcc --sysroot=$S" CXX="aarch64-linux-gnu-g++ --sysroot=$S" \
    CGO_CFLAGS=-O2 CGO_CXXFLAGS="-O2 -Wno-sfinae-incomplete" \
    CGO_LDFLAGS="--sysroot=$L -B$L/usr/lib64 -L$L/usr/lib64 -Wl,-rpath-link,$L/usr/lib64 -Wl,-rpath-link,$L/usr/lib64/pulseaudio -static-libstdc++ -static-libgcc" \
    GO111MODULE=on GOOS=linux GOARCH=arm64 CGO_ENABLED=1 GOFLAGS=-buildvcs=false
version=$(awk '/^Version:/ { print $2 }' packaging/sailfish/ryugin.spec)
# Keel: its SailfishApp (headers, library) from the Keel fork's RPMs into .keel/ (main_silica.go).
# Built with Chum's Qt 6.8.4, as the SDK target's. Rebuild the RPMs with keel/ (see the fork's notes).
K=$PWD/.keel KEEL=${KEEL_RPMS:-$HOME/Projects/git.neptune.one/dragon/keel/RPMS/5.2.0.15} tags=silica
if [ ! -e "$K/usr/lib64/libkeel-sailfishapp.so" ]; then
    rm -rf "$K" && mkdir -p "$K"
    for rpm in "$KEEL"/shipwright-keel-sailfishapp-0.1.0-17.1.aarch64.rpm "$KEEL"/shipwright-keel-sailfishapp-devel-0.1.0-17.1.aarch64.rpm; do
        (cd "$K" && rpm2cpio "$rpm" | cpio -idm --quiet)
    done
fi
# A bar over the C++ files (Qt's bindings: only the first build compiles them). On an
# error, the build runs again without the bar to show it.
total=$(go list -deps -f '{{range .CXXFiles}}{{println .}}{{end}}' ./app | grep -c . || true)
if ! { go build -x -trimpath -tags "$tags" -ldflags "-s -w -X main.version=$version" -o ryugin ./app 2>&1; echo "exit $?"; } | awk -v total="$total" '
    /^exit [0-9]+$/ { code = $2 }
    match($0, / -c [^ ]*\.cpp/) {
        n++; if (total < n) total = n; w = int(30 * n / total)
        printf "\r[%s%s] %d/%d %-36s", substr(bar, 1, w), substr(dots, 1, 30 - w), n, total, substr($0, RSTART + 4, RLENGTH - 4)
        fflush()
    }
    BEGIN { bar = "##############################"; dots = ".............................." }
    END { if (n) print ""; exit code }'; then
    go build -trimpath -tags "$tags" -ldflags "-s -w -X main.version=$version" -o ryugin ./app
    exit 1
fi

make -s qm # the translations

# The package, by this machine's rpmbuild: the shaders are the committed .qsb (format 9,
# which the phone's Qt 6.8 reads); no strip or debug package (x86 tools, arm binary).
command -v rpmbuild >/dev/null || { echo "install rpm-tools" >&2; exit 1; }
rpmbuild -bb --target aarch64-linux --nodeps --quiet \
    --define "_topdir $PWD/.rpmbuild" --define "_rpmdir $PWD/RPMS" --define "src $PWD" \
    --define "_build_name_fmt %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" \
    --define "debug_package %{nil}" --define "__os_install_post %{nil}" \
    --define "_binary_payload w9.gzdio" --define "_rpmformat 4" \
    --define "reef $([ "$1" = reef ] && echo 1 || echo 0)" --define "probes ${PROBES:-0}" packaging/sailfish/ryugin.spec
rm -rf .rpmbuild
rpm=$(ls -t RPMS/ryugin-*.aarch64.rpm | head -1)
echo "built: $rpm"

if [ "$1" = install ]; then
    [ -n "$2" ] || { echo "usage: $0 install PHONE" >&2; exit 1; }
    # Keel comes from the fork's RPMs: install them on the phone before this package (see the fork's notes).
    scp "$rpm" "$2:"
    # Closing it by signal crashes the home screen: the user swipes it away first.
    ! ssh "$2" pgrep -f "'^/usr/bin/ryugin( |\$)'" >/dev/null || { echo "Ryūgin is open on $2: swipe it away, then install again" >&2; exit 1; }
    # Chum's repos, as install.sh adds them.
    ssh -t "$2" "devel-su sh -c 'new=; repo() { ssu lr | grep -q \" - \$1 \" || { ssu ar \$1 \"https://repo.sailfishos.org/obs/sailfishos:/\$2/%(releaseMajorMinor)_%(arch)/\"; new=1; }; }
        repo sailfishos-chum chum; repo sailfishos-chum-testing chum:/testing; [ -z \"\$new\" ] || pkcon refresh
        pkcon -y install-local $(basename "$rpm")'"
    ssh "$2" "rm $(basename "$rpm")"
    echo "installed on $2: start Ryūgin from the app grid"
fi

if [ "$1" = reef ]; then
    [ -n "$2" ] || { echo "usage: $0 reef TESTED (5.2.0.22,5.2.0.23)" >&2; exit 1; }
    # Reef's automated review (docs/developers/review-checklist.md in shipwright-open):
    # no scriptlets, files only in the app's own paths.
    [ -z "$(rpm -qp --scripts "$rpm")" ] || { echo "reef: scriptlets left" >&2; exit 1; }
    bad=$(rpm -qpl "$rpm" | grep -vE '^/usr/(bin/ryugin|share/ryugin(/.*)?|share/applications/ryugin\.desktop|share/icons/hicolor/[0-9]+x[0-9]+/apps/ryugin\.png)$' || true)
    [ -z "$bad" ] || { echo "reef: files outside the app's paths: $bad" >&2; exit 1; }
    echo "reef: passes the local checks"
    [ -n "$REEF_KEY" ] || { echo "reef: set REEF_KEY to sign it" >&2; exit 0; }
    rpmsign --addsign --define "_gpg_name $REEF_KEY" "$rpm"
    [ -n "$REEF_API_KEY" ] || { echo "reef: signed; set REEF_API_KEY to upload it" >&2; exit 0; }
    curl -fsS -H "Authorization: Bearer $REEF_API_KEY" -H 'Content-Type: application/x-rpm' \
        --data-binary @"$rpm" \
        "https://dev.reefstore.app/v1/apps/ryugin/builds?release=${2%%,*}&arch=aarch64&tested_on=$2"
    echo
    echo "reef: uploaded; its review answers at GET /v1/uploads/{id} (the id above)"
fi
