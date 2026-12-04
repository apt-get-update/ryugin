# In the VM (tests/car/run.sh): the radios, the phone's audio and Ryūgin; the phone pairs
# with the car and plays to it; then each case. PASS/FAIL lines, as tests/run.sh.
P=00:AA:01:01:00:01 # hci1, the phone: mpris-proxy takes the last radio
C=00:AA:01:00:00:00 # hci0, the car
sink=bluez_output.00_AA_01_00_00_00.1 # the phone's audio to the car
fail=0
ok() { echo "PASS   : $1"; }
ko() { echo "FAIL!  : $1"; fail=1; }
check() { if [ "$1" ]; then ok "$2"; else ko "$2 ($3)"; fi; }

# The Bluetooth audio link's path, by radio, device and role (110a source, 110b sink).
link() {
    for t in $(busctl --system tree org.bluez | grep -oE "/org/bluez/$1/dev_$2/(sep[0-9]+/)?fd[0-9]+"); do
        busctl --system get-property org.bluez "$t" org.bluez.MediaTransport1 UUID | grep -q "\"$3" && echo "$t"
    done | head -1
}
level() { busctl --system get-property org.bluez "$1" org.bluez.MediaTransport1 Volume 2>/dev/null | awk '{print $2}'; }
phone() { pactl get-sink-volume $sink | grep -oE '[0-9]+%' | head -1 | tr -d %; }
ryugin() { busctl --user get-property org.mpris.MediaPlayer2.ryugin /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player "$1" | cut -d' ' -f2 | tr -d '"'; }
connect() { # the phone connects to the car, as phones do
    (echo "select $P"; sleep 1; echo "scan on"; sleep 8; echo "scan off"; sleep 1; echo "pair $C"; sleep 6
     echo "trust $C"; sleep 1; echo "connect $C"; sleep 10; echo quit) | bluetoothctl --agent off >/tmp/connect.log 2>&1
}

sudo modprobe hci_vhci
sudo systemctl start bluetooth
sudo sh -c 'nohup btvirt -l2 >/tmp/btvirt.log 2>&1 &'
sleep 3
systemctl --user start pipewire pipewire-pulse wireplumber
for i in 0 1; do
    for s in "power on" "bondable on" "connectable on" "discov yes"; do sudo btmgmt --index $i $s >/dev/null; done
done
sudo btmgmt --index 0 name car >/dev/null
sudo btmgmt --index 1 name phone >/dev/null
sudo sh -c 'nohup python3 /home/arch/agent.py >/tmp/agent.log 2>&1 &'
tar xzf qml.tgz
nohup ./mock -addr 127.0.0.1:4534 >/tmp/mock.log 2>&1 &
nohup python3 proxy.py >/tmp/proxy.log 2>&1 &
nohup mpris-proxy >/tmp/mpris-proxy.log 2>&1 &
QT_QPA_PLATFORM=offscreen RYUGIN_QML=$HOME/qml nohup ./ryugin >/tmp/ryugin.log 2>&1 &
sleep 8
dbus-monitor --session "type=method_call,member=Set,path=/org/mpris/MediaPlayer2" >/tmp/mpris-set.log 2>&1 &

connect
pactl set-default-sink $sink 2>/dev/null
busctl --user call org.mpris.MediaPlayer2.ryugin /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player Play
sleep 6
out=$(link hci1 00_AA_01_00_00_00 0000110a) # the phone's audio out
car=$(link hci0 00_AA_01_01_00_01 0000110b) # the car's audio in
check "$out" "the phone connects to the car and plays to it" "$(grep -E 'Failed|rror' /tmp/connect.log | tail -1)"
check "$(ryugin PlaybackStatus | grep Playing)" "Ryūgin plays to the car" "$(ryugin PlaybackStatus)"
own=$(ryugin Volume)

# A car with absolute volume (AVRCP 1.4+): one volume, the car's and the phone's.
check "$(level "$out")" "absolute volume: the phone's link carries a volume" "none"
busctl --system set-property org.bluez "$car" org.bluez.MediaTransport1 Volume q 30
sleep 3
v=$(phone)
check "$([ "${v:-0}" -ge 18 ] && [ "${v:-0}" -le 30 ] && echo y)" "the car turns down (30/127): the phone follows, at $v %" "$v %"
busctl --system set-property org.bluez "$car" org.bluez.MediaTransport1 Volume q 127
sleep 3
v=$(phone)
check "$([ "$v" = 100 ] && echo y)" "the car at the top: the phone at 100 %" "$v %"
pactl set-sink-volume $sink 0%
sleep 3
v=$(level "$car")
check "$([ "$v" = 0 ] && echo y)" "the phone muted (0 %): the car at 0 too" "car at $v"
pactl set-sink-volume $sink 50%
sleep 3
v=$(level "$car")
check "$([ "${v:-0}" -ge 55 ] && [ "${v:-0}" -le 70 ] && echo y)" "the phone at 50 %: the car at $v/127" "car at $v"

# A car's volume buttons as AVRCP keys: the phone's business (its volume keys), not Ryūgin's.
for i in 1 2 3; do busctl --system call org.bluez /org/bluez/hci0/dev_00_AA_01_01_00_01 org.bluez.MediaControl1 VolumeUp 2>/dev/null; sleep 1; done
check "$([ "$(ryugin Volume)" = "$own" ] && echo y)" "the car's volume keys: Ryūgin's own volume unchanged" "$(ryugin Volume)"

# A car without absolute volume: its volume and the phone's are two (the phone at 0 and
# the car at the top: the phone turned up plays at the car's top).
mkdir -p ~/.config/wireplumber/wireplumber.conf.d
printf 'monitor.bluez.properties = {\n  bluez5.enable-hw-volume = false\n}\n' > ~/.config/wireplumber/wireplumber.conf.d/81-no-abs-volume.conf
echo "select $P
disconnect $C" | bluetoothctl --agent off >/dev/null 2>&1
systemctl --user restart wireplumber
sleep 4
echo "select $P
connect $C" | (cat; sleep 10; echo quit) | bluetoothctl --agent off >/tmp/connect2.log 2>&1
pactl set-default-sink $sink 2>/dev/null
pactl set-sink-volume $sink 40%
sleep 2
car=$(link hci0 00_AA_01_01_00_01 0000110b)
busctl --system set-property org.bluez "$car" org.bluez.MediaTransport1 Volume q 127 2>/dev/null
sleep 3
v=$(phone)
check "$([ "$v" = 40 ] && echo y)" "no absolute volume: the car at the top, the phone stays at $v %" "$v %"

check "$([ "$(ryugin Volume)" = "$own" ] && echo y)" "Ryūgin's own volume: never changed by the car ($own)" "$(ryugin Volume)"
n=$(grep -c 'member=Set' /tmp/mpris-set.log)
check "$([ "$n" = 0 ] && echo y)" "nothing set Ryūgin's volume over MPRIS" "$n writes"
exit $fail
