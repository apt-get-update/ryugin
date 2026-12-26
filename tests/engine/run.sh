#!/bin/sh
# Host proof for the plain-C gapless engine: silent (fakesink / wavenc!filesink,
# no sound card), then valgrind for zero leaks. Exits non-zero on any failure.
# Wire into make test (chair owns the Makefile): add `tests/engine/run.sh || rc=1`
# to the `test` target's rc chain.
set -e
cd "$(dirname "$0")/../.."

# -Wno-cast-function-type: the GStreamer bus watch stores a GstBusFunc through a
# GSourceFunc parameter (gst_bus_add_watch does the same cast); the source's
# dispatch calls it with bus+msg. A documented false positive, not a hidden bug.
CFLAGS="-std=c11 -O2 -g -Wall -Wextra -Wno-unused-parameter -Wno-cast-function-type -DPLAYER_ENGINE_TEST"
PKG="gstreamer-1.0 glib-2.0 libpulse"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bin="$tmp/test_engine"

echo "== build =="
# shellcheck disable=SC2086
gcc $CFLAGS -Iapp $(pkg-config --cflags $PKG) \
	app/player_engine.c app/loudness.c tests/engine/test_engine.c \
	$(pkg-config --libs $PKG) -lm -o "$bin"
echo "built $bin"

echo "== run (silent) =="
GST_DEBUG=0 "$bin"
echo "normal run: exit 0"

echo "== valgrind (leak-check=full) =="
# Only definite/indirect loss is an error. engine.supp names the two one-time
# loader/glib allocations made while GStreamer loads plugins (no engine frame;
# verified with --show-leak-kinds=all). ORC_CODE=backup keeps valgrind off ORC's
# generated SIMD paths.
GST_DEBUG=0 ORC_CODE=backup valgrind \
	--leak-check=full --show-leak-kinds=definite,indirect \
	--errors-for-leak-kinds=definite,indirect --error-exitcode=1 \
	--suppressions=tests/engine/engine.supp \
	--track-origins=yes "$bin"
echo "valgrind: exit 0 (0 engine bytes definitely/indirectly lost)"

echo "PASS   : engine host proof (splice, running-time, EOS/commands, device, valgrind)"