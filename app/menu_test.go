//go:build !silica

package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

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
