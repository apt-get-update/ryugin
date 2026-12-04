#!/bin/sh
# make test-car: Ryūgin played to a car over Bluetooth, in a VM (QEMU, Arch Linux, BlueZ's
# two virtual radios: hci1 the phone, hci0 the car). What a car does to the volumes, the
# phone's and Ryūgin's own. The first run downloads Arch's cloud image and sets it up
# (about 5 minutes), kept in ~/.cache/ryugin-car; each run starts again from that copy.
# Needs KVM; QEMU and genisoimage from the system or, without them, from nix.
set -e
cd "$(dirname "$0")/../.."
c=${XDG_CACHE_HOME:-$HOME/.cache}/ryugin-car
mkdir -p "$c"
tool() { if command -v "$1" >/dev/null; then "$@"; else nix shell nixpkgs#qemu nixpkgs#cdrkit -c "$@"; fi; }
vm() { ssh -q -i "$c/key" -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 arch@127.0.0.1 "$@"; }
boot() {
    tool qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 4096 -drive file="$1",if=virtio \
        -drive file="$c/seed.iso",media=cdrom -nic user,model=virtio,hostfwd=tcp:127.0.0.1:2222-:22 \
        -display none -serial file:"$c/serial.log" -pidfile "$c/qemu.pid" &
    trap 'kill "$(cat "$c/qemu.pid" 2>/dev/null)" 2>/dev/null' EXIT
    i=0
    until vm true 2>/dev/null; do
        i=$((i + 1))
        [ $i -lt 60 ] || { echo "FAIL!  : the VM does not start ($c/serial.log)"; exit 1; }
        sleep 3
    done
}
halt() { vm sudo poweroff || true; wait || true; trap - EXIT; }

if [ ! -f "$c/base.qcow2" ]; then
    echo "setting the VM up (once)..."
    [ -f "$c/cloud.qcow2" ] || curl -fL -o "$c/cloud.qcow2" https://geo.mirror.pkgbuild.com/images/latest/Arch-Linux-x86_64-cloudimg.qcow2
    [ -f "$c/key" ] || ssh-keygen -q -t ed25519 -N "" -f "$c/key"
    printf '#cloud-config\nusers:\n  - name: arch\n    sudo: ALL=(ALL) NOPASSWD:ALL\n    shell: /bin/bash\n    ssh_authorized_keys:\n      - %s\n' "$(cat "$c/key.pub")" > "$c/user-data"
    printf 'instance-id: car\nlocal-hostname: car\n' > "$c/meta-data"
    tool genisoimage -quiet -output "$c/seed.iso" -volid cidata -joliet -rock "$c/user-data" "$c/meta-data"
    tool qemu-img create -q -f qcow2 -b "$c/cloud.qcow2" -F qcow2 "$c/base.tmp.qcow2" 20G
    boot "$c/base.tmp.qcow2"
    scp -q -i "$c/key" -P 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null tests/car/provision.sh arch@127.0.0.1:
    vm sh provision.sh
    halt
    mv "$c/base.tmp.qcow2" "$c/base.qcow2"
fi

go build -o "$c/ryugin" ./app
go build -o "$c/mock" ./tests/mocknavidrome
make -s qm
tar czf "$c/qml.tgz" qml
tool qemu-img create -q -f qcow2 -b "$c/base.qcow2" -F qcow2 "$c/run.qcow2"
boot "$c/run.qcow2"
scp -q -i "$c/key" -P 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    "$c/ryugin" "$c/mock" "$c/qml.tgz" tests/car/agent.py tests/car/proxy.py tests/car/cases.sh arch@127.0.0.1:
s=0
vm sh cases.sh || s=$?
halt
exit $s
