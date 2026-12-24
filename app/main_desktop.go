//go:build !silica

package main

import (
	"fmt"
	"io/fs"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"syscall"

	qt "github.com/mappu/miqt/qt6"
	"github.com/mappu/miqt/qt6/mainthread"
	"github.com/mappu/miqt/qt6/qml"
)

func main() {
	if running() {
		return
	}
	startQt()
	log.Println("start, pid", os.Getpid())
	// $RYUGIN_QML, next to the binary, or the installed copy.
	exe, _ := os.Executable()
	dir := qmlDir("Main.qml", os.Getenv("RYUGIN_QML"), filepath.Join(filepath.Dir(exe), "qml"), "/usr/share/"+appID+"/qml")
	translate(filepath.Join(dir, "translations"))
	iconDir, iconNames = themeIcons(dir)
	root, bridge := loadQML(dir)
	send := sender(root)

	_, hasTray := newTray(dir, send)
	root.SetProperty("hasTray", qt.NewQVariant8(hasTray))
	newMenuBar(send)
	startVolume(send)
	eng := newEngine(send, mainthread.Start)
	bridge.OnObjectNameChanged(eng.route(fromQML(startMpris(send), send)))

	// SIGTERM (a logout, tests/run.sh) quits cleanly.
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGTERM, os.Interrupt)
	go func() { log.Println("quit:", <-quit); mainthread.Start(qt.QCoreApplication_Quit) }()

	qt.QGuiApplication_Exec()
	eng.free()
	log.Println("exit")
}

// The sizes Icon.qml asks for.
const iconMin, iconMax = 10, 64

// The fullscreen player's backdrops are made from each cover (color.go).
const backdrops = true

// The pinned songs: $XDG_DATA_HOME/ryugin/pinned.
const dataSub = appID

// A PNG per size, drawn once: sharp at their size (one resized was a blur), and nothing to
// draw while the app runs (a theme lookup per Icon took a page ~0.7 s more).
func themeIcons(qmlDir string) (string, string) {
	src, err := os.ReadFile(filepath.Join(qmlDir, "Icons.qml"))
	theme := qt.QIcon_ThemeName()
	if err != nil || theme == "" {
		return "", ""
	}
	cache, _ := os.UserCacheDir()
	_ = os.RemoveAll(filepath.Join(cache, appID, "icons")) // 2.0's, drawn from one size
	dir := filepath.Join(cache, appID, "theme-icons", theme)
	_ = os.MkdirAll(dir, 0o755) // none: no PNG saved, so QML draws Lucide's
	var names []string
	for name, svgs := range themeSVGs(theme, themeNames(string(src))) {
		names = append(names, name)
		drawIcon(svgs, filepath.Join(dir, name))
	}
	lucideIcons(string(src), dir)
	return dir, strings.Join(names, " ")
}

// In the buttons' text colour, for TextButton: KDE's style draws a file icon as it is (a
// data: URL drew nothing, a colour asked was not put on).
func lucideIcons(src, dir string) {
	colour := qt.QGuiApplication_Palette().ColorWithCr(qt.QPalette__ButtonText).Name()
	if i := strings.Index(src, "property var svg:"); i >= 0 {
		src = src[i:]
	}
	for _, m := range regexp.MustCompile(`"([a-z0-9-]+)": "((?:[^"\\]|\\.)*)"`).FindAllStringSubmatch(src, -1) {
		body := strings.NewReplacer(`\"`, `"`, "COLOR", colour).Replace(m[2])
		_ = os.WriteFile(filepath.Join(dir, "lucide-"+m[1]+".svg"),
			[]byte(`<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24">`+body+`</svg>`), 0o644)
	}
}

func themeNames(src string) map[string][]string {
	if i := strings.Index(src, "property var theme:"); i >= 0 {
		src = src[i:]
	}
	if i := strings.Index(src, "})"); i >= 0 {
		src = src[:i]
	}
	names := map[string][]string{}
	for _, m := range regexp.MustCompile(`": "([a-z0-9-]+)"`).FindAllStringSubmatch(src, -1) {
		names[m[1]] = nil
	}
	return names
}

// Every SVG of each name, from the first theme that has it: a design per size (Breeze draws
// a 16, a 22 and a 24 px one).
func themeSVGs(theme string, found map[string][]string) map[string][]string {
	missing := func() map[string]bool {
		m := map[string]bool{}
		for name, l := range found {
			if len(l) == 0 {
				m[name] = true
			}
		}
		return m
	}
	themes := []string{theme}
	// Up the inherited themes only while names are missing (the next one can be big).
	for i := 0; i < len(themes) && len(missing()) > 0; i++ {
		want := missing()
		for _, base := range qt.QIcon_ThemeSearchPaths() {
			dir := filepath.Join(base, themes[i])
			themes = inherit(themes, dir)
			_ = filepath.WalkDir(dir, pickSVG(found, want))
		}
	}
	for name := range missing() {
		delete(found, name)
	}
	return found
}

func pickSVG(found map[string][]string, want map[string]bool) fs.WalkDirFunc {
	return func(path string, _ fs.DirEntry, err error) error {
		name := strings.TrimSuffix(filepath.Base(path), ".svg")
		if err == nil && want[name] && strings.HasSuffix(path, ".svg") {
			found[name] = append(found[name], path)
		}
		return nil
	}
}

// A directory named for its size: "22" (Breeze), "22x22" (Papirus).
var sizeDir = regexp.MustCompile(`^(\d+)(?:x\d+)?$`)

// The design to draw at px: a symbolic one first; the smallest of at least px (a 16 px design
// scaled up blurs), else the largest; one with no size (scalable) only when none has one.
func nearest(paths []string, px int) string {
	if sym := slices.DeleteFunc(slices.Clone(paths), func(p string) bool { return !strings.Contains(p, "/symbolic/") }); len(sym) > 0 {
		paths = sym
	}
	best, bestSize := paths[0], 0
	for _, p := range paths {
		if size := dirSize(p); size > 0 && (bestSize == 0 || closer(size, bestSize, px)) {
			best, bestSize = p, size
		}
	}
	return best
}

// The size a theme's directory names (0: none, scalable).
func dirSize(path string) int {
	size := 0
	for _, part := range strings.Split(filepath.Dir(path), string(filepath.Separator)) {
		if m := sizeDir.FindStringSubmatch(part); m != nil {
			size, _ = strconv.Atoi(m[1])
		}
	}
	return size
}

// A design of size better than one of best for px: at least px and smaller, or both below
// px and larger.
func closer(size, best, px int) bool {
	if size >= px {
		return size < best || best < px
	}
	return best < px && size > best
}

func inherit(themes []string, dir string) []string {
	for _, t := range strings.Split(readIni(filepath.Join(dir, "index.theme"))["Icon Theme"]["Inherits"], ",") {
		if t = strings.TrimSpace(t); t != "" && !slices.Contains(themes, t) {
			themes = append(themes, t)
		}
	}
	return themes
}

func drawIcon(svgs []string, base string) {
	icons := map[string]*qt.QIcon{}
	for px := iconMin; px <= iconMax; px++ {
		svg := nearest(svgs, px)
		changed, err := os.Stat(svg)
		if err != nil {
			continue // a broken link: nothing to draw
		}
		png := fmt.Sprintf("%s@%d.png", base, px)
		if done, err := os.Stat(png); err == nil && done.ModTime().After(changed.ModTime()) {
			continue
		}
		if icons[svg] == nil {
			icons[svg] = qt.NewQIcon4(svg)
		}
		icons[svg].Pixmap(qt.NewQSize2(px, px)).Save(png)
	}
}

func startQt() {
	qtSetup()
	qt.NewQApplication(os.Args) // widgets, for the tray icon and the desktop's style
	desktopStyle()
	kdePalette()
}

// The desktop's widget style (Kvantum, Breeze...) through KDE's org.kde.desktop, when
// installed and none is chosen.
func desktopStyle() {
	dir := filepath.Join(qt.QLibraryInfo_Path(qt.QLibraryInfo__QmlImportsPath), "org/kde/desktop")
	if _, err := os.Stat(dir); err == nil && os.Getenv("QT_QUICK_CONTROLS_STYLE") == "" {
		_ = os.Setenv("QT_QUICK_CONTROLS_STYLE", "org.kde.desktop")
	}
}

// As Dolphin's KColorSchemeManager does: else Kvantum puts its own colours, a blue its theme
// set for other desktops.
func kdePalette() {
	path := qt.QCoreApplication_Instance().Property("KDE_COLOR_SCHEME_PATH").ToString()
	if path == "" {
		home, _ := os.UserHomeDir()
		cfg, _ := os.UserConfigDir()
		if name := readIni(filepath.Join(cfg, "kdeglobals"))["General"]["ColorScheme"]; name != "" {
			for _, dir := range []string{filepath.Join(home, ".local/share/color-schemes"), "/usr/share/color-schemes"} {
				if _, err := os.Stat(filepath.Join(dir, name+".colors")); err == nil {
					path = filepath.Join(dir, name+".colors")
					break
				}
			}
		}
	}
	scheme := readIni(path)
	if len(scheme) == 0 {
		return
	}
	pal := qt.QGuiApplication_Palette()
	for _, r := range []struct {
		role       qt.QPalette__ColorRole
		group, key string
	}{
		{qt.QPalette__Window, "Colors:Window", "BackgroundNormal"}, {qt.QPalette__WindowText, "Colors:Window", "ForegroundNormal"},
		{qt.QPalette__Base, "Colors:View", "BackgroundNormal"}, {qt.QPalette__AlternateBase, "Colors:View", "BackgroundAlternate"},
		{qt.QPalette__Text, "Colors:View", "ForegroundNormal"}, {qt.QPalette__PlaceholderText, "Colors:View", "ForegroundInactive"},
		{qt.QPalette__Link, "Colors:View", "ForegroundLink"},
		{qt.QPalette__Button, "Colors:Button", "BackgroundNormal"}, {qt.QPalette__ButtonText, "Colors:Button", "ForegroundNormal"},
		{qt.QPalette__Highlight, "Colors:Selection", "BackgroundNormal"}, {qt.QPalette__HighlightedText, "Colors:Selection", "ForegroundNormal"},
		{qt.QPalette__ToolTipBase, "Colors:Tooltip", "BackgroundNormal"}, {qt.QPalette__ToolTipText, "Colors:Tooltip", "ForegroundNormal"},
	} {
		var red, green, blue int
		if _, err := fmt.Sscanf(scheme[r.group][r.key], "%d,%d,%d", &red, &green, &blue); err == nil {
			pal.SetColor2(r.role, qt.NewQColor3(red, green, blue))
		}
	}
	qt.QApplication_SetPalette(pal)
}

func readIni(path string) map[string]map[string]string {
	out := map[string]map[string]string{}
	b, err := os.ReadFile(path)
	if path == "" || err != nil {
		return out
	}
	group := ""
	for _, line := range strings.Split(string(b), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			group = line[1 : len(line)-1]
		} else if k, v, ok := strings.Cut(line, "="); ok {
			if out[group] == nil {
				out[group] = map[string]string{}
			}
			out[group][k] = v
		}
	}
	return out
}

func loadQML(dir string) (*qt.QObject, *qt.QObject) {
	engine := qml.NewQQmlApplicationEngine()
	bridge := setContext(engine.RootContext())
	engine.LoadWithFilePath(filepath.Join(dir, "Main.qml"))
	roots := engine.RootObjects()
	if len(roots) == 0 {
		log.Fatal("QML failed to load (set RYUGIN_QML to the qml folder)")
	}
	return roots[0], bridge
}
