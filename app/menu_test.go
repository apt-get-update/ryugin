//go:build !silica

package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	qt "github.com/mappu/miqt/qt6"
)

// Qt wants its widgets on the main thread: tests hand it their Qt work through onQt.

var qtWork = make(chan func())

func TestMain(m *testing.M) {
	done := make(chan int)
	go func() { done <- m.Run() }()
	for {
		select {
		case f := <-qtWork:
			f()
		case code := <-done:
			os.Exit(code)
		}
	}
}

var qtApp bool

func onQt(f func()) {
	ch := make(chan struct{})
	qtWork <- func() {
		defer close(ch)
		if !qtApp {
			os.Setenv("QT_QPA_PLATFORM", "offscreen")
			os.Setenv("LC_ALL", "C.UTF-8") // the English texts (make qm), as the tests compare
			qt.NewQApplication(os.Args)
			translate("../qml/translations")
			qtApp = true
		}
		f()
	}
	<-ch
}

// The global menu as AT-SPI (and so Noctalia's appmenu, atspi-menu.py) sees it: a menu bar
// in a window of the app, top-level items each wrapping a popup menu, and items that send
// commands QML knows.
func TestGlobalMenu(t *testing.T) {
	qml := ""
	for _, f := range []string{"../qml/Main.qml", "../qml/Player.qml"} {
		b, err := os.ReadFile(f)
		if err != nil {
			t.Fatal(err)
		}
		qml += string(b)
	}
	onQt(func() { // t.Error and return here: t.Fatal off the test goroutine hangs
		var sent []map[string]any
		bar := newMenuBar(func(c map[string]any) { sent = append(sent, c) })

		found := false
		for _, w := range qt.QGuiApplication_TopLevelWindows() {
			found = found || w.UnsafePointer() == bar.WindowHandle().UnsafePointer()
		}
		if !found {
			t.Error("the menubar has no window: AT-SPI would not list it")
			return
		}
		if bar.IsVisible() {
			t.Error("the menubar is shown")
		}

		a := qt.QAccessible_QueryAccessibleInterface(bar.QObject)
		if a.Role() != qt.QAccessible__MenuBar {
			t.Error("role", a.Role())
			return
		}
		var tops []string
		items := 0
		for i := 0; i < a.ChildCount(); i++ {
			top := a.Child(i)
			tops = append(tops, top.Text(qt.QAccessible__Name))
			if top.Role() != qt.QAccessible__MenuItem || top.ChildCount() != 1 || top.Child(0).Role() != qt.QAccessible__PopupMenu {
				t.Errorf("%q is not menu item > popup menu", tops[i])
				return
			}
			popup := top.Child(0)
			if popup.ChildCount() == 0 {
				t.Errorf("%q is empty while closed", tops[i])
				return
			}
			for _, act := range qt.UnsafeNewQMenu(popup.Object().UnsafePointer()).Actions() {
				if act.IsSeparator() {
					continue
				}
				items++
				act.Trigger()
				c := sent[len(sent)-1]
				if !strings.Contains(qml, `"`+c["cmd"].(string)+`"`) {
					t.Errorf("%q sends %v, which QML does not handle", act.Text(), c)
				}
			}
		}
		if strings.Join(tops, ",") != "Ryūgin,Playback,View,Go" {
			t.Error("menus", tops)
		}
		if len(sent) != items || items < 15 {
			t.Errorf("%d items sent %d commands", items, len(sent))
		}
		// Each click sends its own copy: send adds a counter to it.
		sent[0]["n"] = 1
		if _, shared := sent[len(sent)-1]["n"]; shared && len(sent) > 1 {
			t.Error("the items share one command map")
		}
	})
}

// The tray, made headless (no tray to show it): a click shows or hides the window.
func TestTray(t *testing.T) {
	onQt(func() {
		var sent []map[string]any
		tray, ok := newTray("../qml", func(c map[string]any) { sent = append(sent, c) })
		if ok || tray.IsVisible() {
			t.Error("a tray with no tray")
		}
		tray.Activated(qt.QSystemTrayIcon__Context)
		tray.Activated(qt.QSystemTrayIcon__Trigger)
		if len(sent) != 1 || sent[0]["cmd"] != "toggleWindow" {
			t.Error(sent)
		}
		if tray.ContextMenu().Actions()[0].Text() != "Show / hide" {
			t.Error("menu")
		}
	})
}

// A theme icon whose SVG is gone (a broken link): nothing drawn, no crash.
func TestDrawIconGone(t *testing.T) {
	dir := t.TempDir()
	drawIcon([]string{filepath.Join(dir, "gone.svg")}, filepath.Join(dir, "gone"))
	if entries, _ := os.ReadDir(dir); len(entries) != 0 {
		t.Error("drawn:", entries)
	}
}

// Each size from the design nearest above it: Breeze's 16, 22 and 24 px ones, a symbolic one
// first, a scalable one only alone.
func TestNearestIconSize(t *testing.T) {
	breeze := []string{"/b/actions/16/x.svg", "/b/actions/22/x.svg", "/b/actions/24/x.svg"}
	for px, want := range map[int]string{10: "16", 16: "16", 17: "22", 20: "22", 22: "22", 23: "24", 64: "24"} {
		if got := nearest(breeze, px); !strings.Contains(got, "/"+want+"/") {
			t.Errorf("%d px: %s", px, got)
		}
	}
	papirus := []string{"/p/22x22/actions/x.svg", "/p/symbolic/actions/x.svg"}
	if got := nearest(papirus, 20); got != papirus[1] {
		t.Error("symbolic first:", got)
	}
	if got := nearest([]string{"/a/scalable/x.svg", "/a/32/x.svg"}, 20); got != "/a/32/x.svg" {
		t.Error("a sized one before a scalable one:", got)
	}
}

// The stream's level from pactl: the channels' mean, 0 muted, at most full; QML's asks reach
// the setter.
func TestStreamVolume(t *testing.T) {
	var s sinkInput
	if json.Unmarshal([]byte(`{"index":5,"client":"7","mute":false,"volume":{"front-left":{"value":32768},"front-right":{"value":65536}}}`), &s) != nil || s.Client != "7" {
		t.Fatal("pactl's JSON", s)
	}
	if l := s.level(); l != 0.75 {
		t.Error("mean", l)
	}
	s.Mute = true
	if s.level() != 0 {
		t.Error("muted")
	}
	s.Mute, s.Volume["front-left"] = false, struct {
		Value int `json:"value"`
	}{131072}
	if s.level() != 1 {
		t.Error("over 100 % clipped")
	}
	var got []float64
	setVolume = func(v float64) { got = append(got, v) }
	defer func() { setVolume = nil }()
	fromQML(nil, nil)(`{"setVolume":0.4,"nonce":1}`)
	if len(got) != 1 || got[0] != 0.4 {
		t.Error("asked", got)
	}
}

// On Umbriel, the border rule for Ryūgin's window; nothing odd gets into the file, and no colour removes it.
func TestUmbrielBorder(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	t.Setenv("PATH", "") // no umbriel to reload
	path := umbrielBorderFile()
	umbrielBorder("#e2b55e", "#1d1f21")
	got, err := os.ReadFile(path)
	if err != nil || !strings.Contains(string(got), "match.app_id = \"^ryugin$\"") ||
		!strings.Contains(string(got), "border_color_focused = \"#e2b55eFF\"") || !strings.Contains(string(got), "border_color_unfocused = \"#1d1f21FF\"") {
		t.Fatalf("rule: %q, %v", got, err)
	}
	if umbrielRule("#e2b55e\"\n[x]", "#1d1f21") != "" || umbrielRule("red", "#1d1f21") != "" {
		t.Fatal("a colour that is not #rrggbb got into the rule")
	}
	umbrielBorder("", "")
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatal("the rule stayed with no colour")
	}
}

// The speaker button with no stream yet (paused, nothing loaded): kept for the first one,
// and a second press takes it back.
func TestMuteBeforeStream(t *testing.T) {
	t.Setenv("PATH", "") // no pactl: no stream
	v := &sysVolume{send: func(map[string]any) { t.Fatal("nothing to tell without a stream") }}
	v.toggleMute()
	if !v.mute {
		t.Fatal("the mute is not kept for the first stream")
	}
	v.toggleMute()
	if v.mute {
		t.Fatal("a second press does not take it back")
	}
}

// Where it goes with no XDG_CONFIG_HOME; the same colours again leave the file alone; a folder
// it may not write to: nothing written, nothing removed, no crash.
func TestUmbrielBorderEdges(t *testing.T) {
	home := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", "")
	t.Setenv("HOME", home)
	t.Setenv("PATH", "")
	path := umbrielBorderFile()
	if path != filepath.Join(home, ".config", "umbriel", "ryugin.toml") {
		t.Fatal("path", path)
	}
	umbrielBorder("#e2b55e", "#1d1f21")
	stamp := time.Unix(1, 0)
	os.Chtimes(path, stamp, stamp)
	umbrielBorder("#e2b55e", "#1d1f21")
	if fi, err := os.Stat(path); err != nil || !fi.ModTime().Equal(stamp) {
		t.Fatal("the same rule was written again")
	}
	if os.Getuid() == 0 {
		t.Skip("root writes anywhere")
	}
	os.Chmod(path, 0o400)
	os.Chmod(filepath.Dir(path), 0o500)
	defer os.Chmod(filepath.Dir(path), 0o755)
	umbrielBorder("", "")
	umbrielBorder("#000000", "#111111")
	if got, _ := os.ReadFile(path); !strings.Contains(string(got), "#e2b55eFF") {
		t.Fatalf("the rule changed in a folder it may not write to: %q", got)
	}
}

// QML's speaker button and border reach their setters.
func TestSystemAsks(t *testing.T) {
	done := make(chan string, 2)
	toggleMute = func() { done <- "mute" }
	setBorder = func(f, u string) { done <- f + u }
	defer func() { toggleMute, setBorder = nil, nil }()
	fromQML(nil, nil)(`{"toggleMute":true,"nonce":1}`)
	fromQML(nil, nil)(`{"border":{"focused":"#a","unfocused":"#b"},"nonce":2}`)
	got := map[string]bool{<-done: true, <-done: true}
	if !got["mute"] || !got["#a#b"] {
		t.Fatal(got)
	}
}

// A pactl of its own, in PATH: this process's stream #7 (client 3), another app's #8. Its
// level and mute are files, as PipeWire keeps them.
func fakePactl(t *testing.T) string {
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, "vol"), []byte("32768\n"), 0o644)
	os.WriteFile(filepath.Join(dir, "mute"), []byte("false\n"), 0o644)
	script := fmt.Sprintf(`#!/bin/sh
d=%s
[ "$1" = -f ] && shift 2
case "$1 $2" in
"list clients") echo '[{"index":3,"properties":{"application.process.id":"%d"}},{"index":4,"properties":{}}]' ;;
"list sink-inputs")
    if [ -e $d/none ]; then echo '[]'; exit; fi
    printf '[{"index":7,"client":"3","mute":%%s,"volume":{"front-left":{"value":%%s}}},{"index":8,"client":"4","mute":false,"volume":{}}]' "$(cat $d/mute)" "$(cat $d/vol)" ;;
set-sink-input-volume*) p=${3%%\%%}; echo $((p * 65536 / 100)) > $d/vol ;;
set-sink-input-mute*)
    m=false
    if [ "$3" = 1 ] || { [ "$3" = toggle ] && [ "$(cat $d/mute)" = false ]; }; then m=true; fi
    echo $m > $d/mute ;;
subscribe*) echo "Event 'remove' on client #9"; echo "Event 'change' on sink-input #7" ;;
esac
`, dir, os.Getpid())
	os.WriteFile(filepath.Join(dir, "pactl"), []byte(script), 0o755)
	t.Setenv("PATH", dir+":"+os.Getenv("PATH"))
	return dir
}

// What the volume tells QML, safe from the timers' goroutines.
type told struct {
	mu  sync.Mutex
	got []map[string]any
}

func (r *told) send(m map[string]any) { r.mu.Lock(); r.got = append(r.got, m); r.mu.Unlock() }

func (r *told) count() int { r.mu.Lock(); defer r.mu.Unlock(); return len(r.got) }

// Waits for a message with that level (about), 2 s at most.
func (r *told) level(t *testing.T, want float64) {
	t.Helper()
	for range 200 {
		r.mu.Lock()
		for _, m := range r.got {
			if v, ok := m["value"].(float64); ok && v > want-0.01 && v < want+0.01 {
				r.mu.Unlock()
				return
			}
		}
		r.mu.Unlock()
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("no level %v in %v", want, r.got)
}

func readFile(path string) string {
	b, _ := os.ReadFile(path)
	return strings.TrimSpace(string(b))
}

// No pactl: QML is told the volume is not its own.
func TestVolumeNoPactl(t *testing.T) {
	t.Setenv("PATH", "")
	var r told
	startVolume(r.send)
	if r.count() != 1 || r.got[0]["available"] != false {
		t.Fatal(r.got)
	}
	(&sysVolume{send: r.send}).watch() // no pactl to watch: it returns
}

// With PipeWire: the stream's level at start and on the mixer's change, the slider's level
// set on the stream (and read back after the quiet window), its echo not told back, the mute
// kept by PipeWire, a slider raised over a mixer's mute, and asks made before a stream.
func TestVolumeThroughPactl(t *testing.T) {
	dir := fakePactl(t)
	var r told
	startVolume(r.send)
	if r.got[0]["available"] != true {
		t.Fatal(r.got)
	}
	r.level(t, 0.5)
	defer func() { setVolume, toggleMute = nil, nil }()

	v := &sysVolume{send: r.send}
	v.ask(0.8)
	r.level(t, 0.8) // after the quiet window
	if readFile(dir+"/vol") != "52428" {
		t.Fatal("the slider's level is not on the stream:", readFile(dir+"/vol"))
	}

	v.want = new(0.7)
	v.work()
	n := r.count()
	v.report() // in the quiet window: its own change, not told back
	if r.count() != n {
		t.Fatal("an echo was told back:", r.got[n:])
	}

	v.toggleMute()
	r.level(t, 0)
	if readFile(dir+"/mute") != "true" {
		t.Fatal("not muted in PipeWire")
	}
	v.want = new(0.3) // the slider raised while muted in the mixer: unmuted
	v.work()
	if readFile(dir+"/mute") != "false" || readFile(dir+"/vol") != "19660" {
		t.Fatal("not unmuted at 30 %:", readFile(dir+"/mute"), readFile(dir+"/vol"))
	}

	os.WriteFile(dir+"/none", nil, 0o644) // no stream: the asks wait for the first one
	v.want = new(0.6)
	v.work()
	if !v.before || v.want == nil || *v.want != 0.6 {
		t.Fatal("the level is not kept for the first stream")
	}
	v.report() // still none: nothing to tell
	os.Remove(dir + "/none")
	v.report() // the first stream: at 60 %
	if v.before || readFile(dir+"/vol") != "39321" {
		t.Fatal("the first stream did not get the level:", readFile(dir+"/vol"))
	}
	time.Sleep(600 * time.Millisecond)
	os.WriteFile(dir+"/none", nil, 0o644)
	v.toggleMute() // the speaker button, then the first stream: muted
	os.Remove(dir + "/none")
	v.report()
	if readFile(dir+"/mute") != "true" {
		t.Fatal("the first stream is not muted")
	}
	time.Sleep(600 * time.Millisecond) // the last read-back, before the fake pactl goes
}
