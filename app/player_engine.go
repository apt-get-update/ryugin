// The gapless engine (kdab's player_engine.c, plain C playbin3) wired to the JSON bridge, on
// the desktop and the phone. Commands arrive on the Qt main thread from QML; the engine's
// callbacks fire on its GMainLoop thread, so every bridge call goes through post
// (mainthread.Start, never Wait).
package main

/*
#cgo pkg-config: gstreamer-1.0 libpulse
#include <stdlib.h>
#include <stdint.h>
#include "player_engine.h"

// The Go callbacks below, exported to C. player_new_go hands them to the engine with the
// handle as userdata; the callbacks turn it back into the *engine.
extern void goPlayerState(void *ud, long pos_ms, long dur_ms, int state, int status);
extern void goPlayerTrack(void *ud, char *new_uri);
extern void goPlayerError(void *ud, int code, char *msg);

static Player *player_new_go(uintptr_t ud)
{
    // cgo exports char* (not const char*); cast to the engine's const-qualified typedefs.
    return player_new(goPlayerState, (PlayerTrackFn)goPlayerTrack,
                      (PlayerErrorFn)goPlayerError, (void *)ud);
}
*/
import "C"

import (
	"runtime/cgo"
	"unsafe"
)

// engine owns the C player and the bridge sender. The handle, not the Go pointer, is what C
// holds as userdata (a Go pointer to a struct with a func field must not cross into C).
type engine struct {
	p      *C.Player
	h      cgo.Handle
	send   func(map[string]any)
	post   func(func()) // onto the Qt main thread: mainthread.Start
	preamp float64      // dB (setRg): on top of each song's own gain
}

func newEngine(send func(map[string]any), post func(func())) *engine {
	e := &engine{send: send, post: post}
	e.h = cgo.NewHandle(e)
	e.p = C.player_new_go(C.uintptr_t(e.h))
	loud.told = func() { send(map[string]any{"cmd": "loudness"}) }
	send(map[string]any{"cmd": "engine"}) // QML tells its settings: nothing it said while it loaded was heard
	return e
}

// free quits the engine's loop and joins its thread (player_free), then drops the handle.
func (e *engine) free() {
	C.player_free(e.p)
	e.h.Delete()
}

// route sends the player commands to the engine, every other message to handle.
func (e *engine) route(handle func(string)) func(string) {
	return func(msg string) {
		if cmd, ok := parsePlayerCmd(msg); ok { // not an MPRIS state update
			e.do(cmd)
			return
		}
		handle(msg)
	}
}

// do runs a QML command. Called on the Qt main thread; the engine guards its own loop.
func (e *engine) do(cmd playerCmd) {
	switch cmd.Action {
	case "setUri":
		cString(cmd.URI, func(c *C.char) { C.player_set_uri(e.p, c, e.gain(cmd.URI)) })
	case "setNextUri":
		cString(cmd.URI, func(c *C.char) { C.player_set_next_uri(e.p, c, e.gain(cmd.URI)) })
	case "setRg":
		e.preamp = cmd.Preamp
		loud.set(cmd.Rg != 0)
		C.player_set_rg(e.p, C.int(cmd.Rg), e.gain(cmd.URI))
	case "play":
		C.player_play(e.p)
	case "pause":
		C.player_pause(e.p)
	case "stop":
		C.player_stop(e.p)
	case "seek":
		C.player_seek(e.p, C.long(cmd.Ms))
	case "setDevice":
		cString(cmd.Sink, func(c *C.char) { C.player_set_device(e.p, c) })
	}
}

func (e *engine) gain(uri string) C.double { return C.double(loud.gain(uri, e.preamp)) }

// cString passes s to f as a C string, freed once f returns (the engine g_strdup's what it keeps).
func cString(s string, f func(*C.char)) {
	c := C.CString(s)
	f(c)
	C.free(unsafe.Pointer(c))
}

// The callbacks run on the engine's GMainLoop thread. Copy any C string here, before it is
// freed, and queue the bridge call onto the Qt main thread.

//export goPlayerState
func goPlayerState(ud unsafe.Pointer, posMs, durMs C.long, state, status C.int) {
	e := cgo.Handle(uintptr(ud)).Value().(*engine)
	e.post(func() {
		e.send(playerStateMsg(int64(posMs), int64(durMs), int(state), int(status)))
	})
}

//export goPlayerTrack
func goPlayerTrack(ud unsafe.Pointer, newURI *C.char) {
	e := cgo.Handle(uintptr(ud)).Value().(*engine)
	uri := C.GoString(newURI)
	e.post(func() { e.send(playerTrackMsg(uri)) })
}

//export goPlayerError
func goPlayerError(ud unsafe.Pointer, code C.int, msg *C.char) {
	e := cgo.Handle(uintptr(ud)).Value().(*engine)
	s := C.GoString(msg)
	e.post(func() { e.send(playerErrorMsg(int(code), s)) })
}
