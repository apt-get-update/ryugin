# In the VM, once (tests/car/run.sh): BlueZ, PipeWire, Qt; BlueZ's virtual radios (btvirt,
# not packaged); a tone for Ryūgin to play.
set -e
sudo pacman-key --init >/dev/null 2>&1
sudo pacman-key --populate archlinux >/dev/null 2>&1
sudo pacman -Syu --noconfirm --needed base-devel git glib2 dbus libical readline python-dbus python-gobject \
    bluez bluez-utils pipewire pipewire-audio pipewire-pulse wireplumber libpulse \
    qt6-base qt6-declarative qt6-multimedia qt6-multimedia-ffmpeg qt6-imageformats qt6-svg >/tmp/pacman.log
git clone -q --depth 1 -b 5.88 https://github.com/bluez/bluez.git 2>/dev/null
cd bluez
./bootstrap >/tmp/bluez.log 2>&1
./configure --enable-testing --disable-manpages --disable-systemd --disable-cups --disable-obex >>/tmp/bluez.log 2>&1
make -j4 emulator/btvirt >>/tmp/bluez.log 2>&1
sudo install emulator/btvirt /usr/local/bin/
cd && rm -rf bluez
# An ssh login has no seat: WirePlumber would leave Bluetooth alone.
mkdir -p ~/.config/wireplumber/wireplumber.conf.d
printf 'wireplumber.profiles = {\n  main = {\n    monitor.bluez.seat-monitoring = disabled\n  }\n}\n' > ~/.config/wireplumber/wireplumber.conf.d/80-ssh.conf
ffmpeg -nostdin -loglevel error -f lavfi -i "sine=frequency=440:duration=600" -ac 2 -ar 44100 -y tone.flac
mkdir -p ~/.config/ryugin
printf '[server]\nurl=http://127.0.0.1:4533\nuser=u\ntoken=t\nsalt=s\n' > ~/.config/ryugin/ryugin.conf
