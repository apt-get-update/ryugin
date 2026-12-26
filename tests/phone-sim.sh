#!/bin/sh
# The real program playing on a fake phone: Tenrai's simulator (its test/phone-sim.sh: PipeWire,
# WirePlumber and Tenrai as shipped, with a fake audio HAL, headset jack, Bluetooth and calls, in
# a sandbox) runs tests/phone-sim/cases.py. The songs are tones from the mock Navidrome, measured
# where the phone's HAL gets them: this PC stays silent.
#
# It runs the desktop build: the C engine, Player.qml, MPRIS and the relay are the phone's too.
# Not proven here: main_silica.go, the Silica pages, Sailjail, the phone's own Qt and GStreamer
# and its codecs, nor the real HAL.
#
# Usage: tests/phone-sim.sh [-l] [-k] [CASE...]   -l lists the cases, -k keeps the logs
# TENRAI: Tenrai's repo (default: the one next to this one).
set -eu
cd "$(dirname "$0")/.."
sim=${TENRAI:-../tenrai}/test/phone-sim.sh
[ -x "$sim" ] || { echo "SKIP   : tests/phone-sim not run (no $sim; TENRAI=<Tenrai's repo>)"; exit 0; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
go build -o "$tmp/ryugin" ./app
go build -o "$tmp/mock" ./tests/mocknavidrome
cp -r qml tests/phone-sim/cases.py "$tmp"

# The songs, 60 s each: tones with peaks of -6, -12 and -18 dBFS, so the HAL's level tells which
# one plays. From a WAV: the encoder then knows the length and writes a seek table.
mkdir "$tmp/audio"
cd "$tmp/audio"
pcm=audio/x-raw,rate=48000,channels=2
flac() { # NAME SEEKPOINTS [TAGS]: from the file wav
    gst-launch-1.0 -q filesrc location=wav ! wavparse ! taginject tags="${3:-title=$1}" ! \
        flacenc seekpoints="$2" ! filesink location="$1.flac"
}
tone() { # NAME VOLUME FREQUENCY [TAGS]
    gst-launch-1.0 -q audiotestsrc volume="$2" freq="$3" samplesperbuffer=4800 num-buffers=600 ! "$pcm" ! wavenc ! filesink location=wav
    flac "$1" -10 "${4:-}"
}
tone s0 0.5 440
tone s1 0.25 660
tone s2 0.125 880
# For the even volume: peaks of -1, -10 and -26 dBFS; the middle one's ReplayGain tag is 12 dB off.
tone loud 0.9 997
tone tagged 0.316 997 replaygain-track-gain=-20.0
tone faint 0.05 997
# As loud as s0, with no seek table (FFmpeg writes none): 10 s of noise (many bytes), then a tone (few).
gst-launch-1.0 -q concat name=c ! wavenc ! filesink location=wav \
    audiotestsrc wave=white-noise volume=0.5 samplesperbuffer=4800 num-buffers=100 ! "$pcm" ! c. \
    audiotestsrc volume=0.5 samplesperbuffer=4800 num-buffers=500 ! "$pcm" ! c.
flac untabled 0
rm wav
cd - > /dev/null

"$sim" -a "$tmp" "$@"
