package main

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

// silentWav writes 0.2 s of zeros: 8 kHz, mono, 16 bit.
func silentWav(t *testing.T, path string) string {
	data := make([]byte, 3200)
	h := []any{[]byte("RIFF"), uint32(36 + len(data)), []byte("WAVEfmt "), uint32(16), uint16(1), uint16(1),
		uint32(8000), uint32(16000), uint16(2), uint16(16), []byte("data"), uint32(len(data))}
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	for _, v := range h {
		binary.Write(f, binary.LittleEndian, v)
	}
	f.Write(data)
	return "file://" + path
}

// The real engine, silent (fakesink): the bridge's commands, the gapless splice to the next
// song, the end, and an error, as QML gets them.
func TestEngine(t *testing.T) {
	t.Setenv("RYUGIN_AUDIOSINK", "fakesink")
	dir := t.TempDir()
	a, b := silentWav(t, filepath.Join(dir, "a.wav")), silentWav(t, filepath.Join(dir, "b.wav"))
	var mu sync.Mutex
	var got []map[string]any
	e := newEngine(func(m map[string]any) { mu.Lock(); got = append(got, m); mu.Unlock() }, func(f func()) { f() })
	defer e.free()
	if len(got) != 1 || got[0]["cmd"] != "engine" {
		t.Fatal("QML is not asked for its settings:", got)
	}
	other := ""
	route := e.route(func(msg string) { other = msg })
	waitFor := func(what string, ok func(map[string]any) bool) {
		for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
			mu.Lock()
			for i, m := range got {
				if ok(m) {
					got = got[i+1:] // what came after stays for the next wait
					mu.Unlock()
					return
				}
			}
			mu.Unlock()
		}
		t.Fatal("waited in vain for", what)
	}
	cmd := func(action, arg string) { route(`{"cmd":"player","action":"` + action + `",` + arg + `}`) }

	route(`{"status":"Playing"}`)
	if other != `{"status":"Playing"}` {
		t.Fatal("not a player command: not handed on")
	}
	cmd("setRg", `"rg":1,"preamp":0,"uri":""`)
	defer loud.set(false)
	loud.told()
	waitFor("a song measured", func(m map[string]any) bool { return m["cmd"] == "loudness" })
	cmd("setUri", `"uri":"`+a+`"`)
	cmd("setNextUri", `"uri":"`+b+`"`)
	cmd("play", `"ms":0`)
	waitFor("the splice to b", func(m map[string]any) bool { return m["cmd"] == "playerTrack" && m["uri"] == b })
	waitFor("the end", func(m map[string]any) bool { return m["mediaStatus"] == statusEndOfMedia })
	cmd("seek", `"ms":0`)
	cmd("pause", `"ms":0`)
	cmd("setDevice", `"sink":""`)
	cmd("stop", `"ms":0`)
	waitFor("stopped", func(m map[string]any) bool { return m["mediaStatus"] == statusLoaded && m["position"] == int64(0) })
	cmd("setUri", `"uri":"file://`+filepath.Join(dir, "gone.flac")+`"`)
	waitFor("an error", func(m map[string]any) bool { return m["cmd"] == "playerError" && m["errorString"] != "" })
}
