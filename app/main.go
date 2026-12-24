// Ryūgin: a Navidrome player. The UI, Subsonic calls and playback are QML (qml/); Go adds
// MPRIS, the stream relay and cache, cover colours.
//
// Bridge: QML sends JSON to Go by setting goBridge.objectName; Go sends JSON to QML by
// setting the root window's goCommand property.
package main

import (
	"encoding/json"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"runtime"

	qt "github.com/mappu/miqt/qt6"
	"github.com/mappu/miqt/qt6/mainthread"
	"github.com/mappu/miqt/qt6/qml"
)

const appID = "ryugin"

// Set by the build: -ldflags "-X main.version=1.0.0".
var version = "dev"

func qmlDir(main string, dirs ...string) string {
	for _, dir := range dirs {
		if _, err := os.Stat(filepath.Join(dir, main)); dir != "" && err == nil {
			return dir
		}
	}
	return ""
}

func qtSetup() {
	qt.QCoreApplication_SetOrganizationName(appID)
	qt.QCoreApplication_SetApplicationName(appID)
	qt.QCoreApplication_SetApplicationVersion(version)
	qt.QGuiApplication_SetDesktopFileName(appID)
	// 8 bits per colour: left unset, EGL may give a 16-bit (RGB565) window, and every
	// gradient (the backdrop above all) shows bands.
	f := qt.NewQSurfaceFormat()
	f.SetRedBufferSize(8)
	f.SetGreenBufferSize(8)
	f.SetBlueBufferSize(8)
	f.SetAlphaBufferSize(8)
	qt.QSurfaceFormat_SetDefaultFormat(f)
}

// Qt runs on the main thread from the start: Keel makes its application in C, and the
// desktop checks D-Bus before making its own.
func init() { runtime.LockOSThread() }

// As Sailfish apps do: the English (ryugin_eng_en.qm) under the system's language.
func translate(dir string) {
	english, local := qt.NewQTranslator(), qt.NewQTranslator()
	english.Load4("ryugin_eng_en", dir)
	local.Load8(qt.NewQLocale(), "ryugin", "-", dir)
	qt.QCoreApplication_InstallTranslator(english)
	qt.QCoreApplication_InstallTranslator(local)
}

// The desktop theme's icons drawn by themeIcons; none on Sailfish OS.
var iconDir, iconNames string

func setContext(ctx *qml.QQmlContext) *qt.QObject {
	bridge := qt.NewQObject()
	ctx.SetContextProperty("goBridge", bridge)
	if iconDir != "" {
		ctx.SetContextProperty2("goIconDir", qt.NewQVariant14("file://"+iconDir+"/"))
		ctx.SetContextProperty2("goIconNames", qt.NewQVariant14(iconNames))
	}
	cache, _ := os.UserCacheDir()
	if prefix, err := streamProxy(nil, filepath.Join(cache, appID), filepath.Join(dataDir(), dataSub, "pinned")); err == nil {
		ctx.SetContextProperty2("goStreamProxy", qt.NewQVariant14(prefix))
	}
	return bridge
}

// The pinned songs' root: data, which a cache wipe leaves ($XDG_DATA_HOME, else ~/.local/share).
func dataDir() string {
	if d := os.Getenv("XDG_DATA_HOME"); filepath.IsAbs(d) {
		return d
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "share")
}

// From any goroutine.
func sender(root *qt.QObject) func(map[string]any) {
	n := 0
	return func(cmd map[string]any) {
		mainthread.Start(func() {
			n++
			cmd["n"] = n // a new value each time, so QML always sees a change
			data, _ := json.Marshal(cmd)
			v := qt.NewQVariant14(string(data))
			root.SetProperty("goCommand", v) // a copy: miqt frees none of its own
			v.Delete()
		})
	}
}

func startMpris(send func(map[string]any)) *mpris {
	conn, err := sessionBus()
	var player *mpris
	if err == nil {
		player, err = newMpris(conn, send)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "mpris:", err)
	}
	return player
}

// The stream's volume to set (the desktop: volume.go); nil when the system's is not reachable.
var setVolume func(float64)

// The speaker button: the stream's mute (volume.go); nil when the system's is not reachable.
var toggleMute func()

// The window border in the song's colours (border.go: Umbriel); nil elsewhere.
var setBorder func(focused, unfocused string)

// The asks for the system around the app: the stream's volume and mute, the window border.
type systemAsk struct {
	SetVolume  *float64 `json:"setVolume"`
	ToggleMute bool     `json:"toggleMute"`
	Border     *struct {
		Focused   string `json:"focused"`
		Unfocused string `json:"unfocused"`
	} `json:"border"`
}

// Done when it was one of those (false: the message is another's).
func (a systemAsk) do() bool {
	switch {
	case a.SetVolume != nil:
		if setVolume != nil {
			setVolume(*a.SetVolume)
		}
	case a.ToggleMute:
		if toggleMute != nil {
			go toggleMute()
		}
	case a.Border != nil:
		if setBorder != nil {
			go setBorder(a.Border.Focused, a.Border.Unfocused)
		}
	default:
		return false
	}
	return true
}

func fromQML(player *mpris, send func(map[string]any)) func(string) {
	return func(msg string) {
		var req struct {
			systemAsk
			CoverURL string  `json:"coverUrl"`
			Side     float64 `json:"side"`
			playerState
		}
		if json.Unmarshal([]byte(msg), &req) != nil || req.do() {
			return
		}
		switch {
		case req.CoverURL != "":
			go func() {
				c, w, f, err := coverLook(req.CoverURL, req.Side)
				if err != nil {
					log.Println("cover colour:", noURL(err))
					return
				}
				send(map[string]any{"cmd": "coverColor", "color": c, "wash": w, "flow": f, "url": req.CoverURL,
					"file": coverFileURL(req.CoverURL)})
			}()
		case player != nil:
			player.update(req.playerState)
		}
	}
}
