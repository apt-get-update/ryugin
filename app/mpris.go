// MPRIS (org.mpris.MediaPlayer2) on the session bus: playerctl, media keys and shell
// media widgets see and control the player.
package main

import (
	"os"
	"regexp"
	"sync"

	"github.com/godbus/dbus/v5"
	"github.com/godbus/dbus/v5/introspect"
	"github.com/godbus/dbus/v5/prop"
)

const (
	busName     = "org.mpris.MediaPlayer2." + "ryugin"
	objPath     = "/org/mpris/MediaPlayer2"
	rootIface   = "org.mpris.MediaPlayer2"
	playerIface = "org.mpris.MediaPlayer2.Player"
	appIface    = "org.freedesktop.Application"
)

// Times in microseconds.
type playerState struct {
	Status   string   `json:"status"`
	Position int64    `json:"position"`
	Volume   *float64 `json:"volume"` // 0 too: muted (nil: not sent)
	Seeked   bool     `json:"seeked"`
	Track    *track   `json:"track"`
	CanPlay  *bool    `json:"canPlay"` // false until connected to Navidrome
	Shuffle  *bool    `json:"shuffle"`
	Loop     string   `json:"loop"` // None, Playlist, Track
}

type track = struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Artist string `json:"artist"`
	Album  string `json:"album"`
	Art    string `json:"art"`
	Length int64  `json:"length"`
}

func metadata(t *track) map[string]dbus.Variant {
	meta := map[string]dbus.Variant{}
	if t == nil {
		return meta
	}
	meta["mpris:trackid"] = dbus.MakeVariant(dbus.ObjectPath("/org/ryugin/track/t" + notPath.ReplaceAllString(t.ID, "_")))
	meta["mpris:length"] = dbus.MakeVariant(t.Length)
	meta["xesam:title"] = dbus.MakeVariant(t.Title)
	meta["xesam:artist"] = dbus.MakeVariant([]string{t.Artist})
	meta["xesam:album"] = dbus.MakeVariant(t.Album)
	if t.Art != "" {
		meta["mpris:artUrl"] = dbus.MakeVariant(t.Art)
	}
	return meta
}

type mpris struct {
	conn  *dbus.Conn
	props *prop.Properties
	send  func(map[string]any)
	mu    sync.Mutex
	art   string // the song's cover, as QML sent it
}

type rootObj struct{ m *mpris }
type playerObj struct{ m *mpris }

func (r rootObj) Raise() *dbus.Error {
	r.m.send(map[string]any{"cmd": "raise"})
	return nil
}
func (r rootObj) Quit() *dbus.Error { r.m.send(map[string]any{"cmd": "quit"}); return nil }

// A second launch: org.freedesktop.Application's Activate, with the launcher's activation
// token, which a Wayland compositor (KWin, niri) asks for before it raises a window on
// another workspace. Qt's requestActivate reads it from XDG_ACTIVATION_TOKEN.
type appObj struct{ m *mpris }

func (a appObj) Activate(platform map[string]dbus.Variant) *dbus.Error {
	if t, ok := platform["activation-token"].Value().(string); ok && t != "" {
		_ = os.Setenv("XDG_ACTIVATION_TOKEN", t)
	}
	a.m.send(map[string]any{"cmd": "raise"})
	return nil
}

func (p playerObj) cmd(name string) *dbus.Error {
	p.m.send(map[string]any{"cmd": name})
	return nil
}
func (p playerObj) Next() *dbus.Error      { return p.cmd("next") }
func (p playerObj) Previous() *dbus.Error  { return p.cmd("previous") }
func (p playerObj) Pause() *dbus.Error     { return p.cmd("pause") }
func (p playerObj) PlayPause() *dbus.Error { return p.cmd("playPause") }
func (p playerObj) Stop() *dbus.Error      { return p.cmd("stop") }
func (p playerObj) Play() *dbus.Error      { return p.cmd("play") }

// MPRIS Seek: vet keeps the name "Seek" for io.Seeker.
func (p playerObj) SeekBy(offset int64) *dbus.Error {
	p.m.send(map[string]any{"cmd": "seek", "offset": offset})
	return nil
}
func (p playerObj) SetPosition(_ dbus.ObjectPath, position int64) *dbus.Error {
	p.m.send(map[string]any{"cmd": "setPosition", "position": position})
	return nil
}
func (p playerObj) OpenUri(string) *dbus.Error { return nil }

// Anonymous when the bus allows only that (the tests' bus).
var sessionBus = sync.OnceValues(func() (*dbus.Conn, error) {
	conn, err := dbus.ConnectSessionBus()
	if err != nil {
		if c, err2 := dbus.Connect(os.Getenv("DBUS_SESSION_BUS_ADDRESS"), dbus.WithAuth(dbus.AuthAnonymous())); err2 == nil {
			return c, nil
		}
	}
	return conn, err
})

func newMpris(conn *dbus.Conn, send func(map[string]any)) (*mpris, error) {
	m := &mpris{conn: conn, send: send}
	ro := func(v any) *prop.Prop { return &prop.Prop{Value: v, Emit: prop.EmitTrue} }
	props := prop.Map{
		rootIface: {
			"CanQuit":             ro(true),
			"CanRaise":            ro(true),
			"HasTrackList":        ro(false),
			"Identity":            ro("Ryūgin"),
			"DesktopEntry":        ro(appID),
			"SupportedUriSchemes": ro([]string{}),
			"SupportedMimeTypes":  ro([]string{}),
		},
		playerIface: {
			"PlaybackStatus": ro("Stopped"),
			"LoopStatus": {Value: "None", Writable: true, Emit: prop.EmitTrue, Callback: func(c *prop.Change) *dbus.Error {
				m.send(map[string]any{"cmd": "setLoop", "value": c.Value})
				return nil
			}},
			"Rate": ro(1.0),
			"Shuffle": {Value: false, Writable: true, Emit: prop.EmitTrue, Callback: func(c *prop.Change) *dbus.Error {
				m.send(map[string]any{"cmd": "setShuffle", "value": c.Value})
				return nil
			}},
			"Metadata": ro(map[string]dbus.Variant{}),
			"Volume": {Value: 1.0, Writable: true, Emit: prop.EmitTrue, Callback: func(c *prop.Change) *dbus.Error {
				m.send(map[string]any{"cmd": "volume", "value": c.Value})
				return nil
			}},
			"Position":      {Value: int64(0), Emit: prop.EmitFalse},
			"MinimumRate":   ro(1.0),
			"MaximumRate":   ro(1.0),
			"CanGoNext":     ro(true),
			"CanGoPrevious": ro(true),
			"CanPlay":       ro(true),
			"CanPause":      ro(true),
			"CanSeek":       ro(true),
			"CanControl":    ro(true),
		},
	}
	// Exports fail only on a bad object path: objPath is a good one.
	m.props, _ = prop.Export(conn, objPath, props)
	_ = conn.Export(rootObj{m}, objPath, rootIface)
	_ = conn.Export(appObj{m}, objPath, appIface)
	_ = conn.ExportWithMap(playerObj{m}, map[string]string{"SeekBy": "Seek"}, objPath, playerIface)
	node := &introspect.Node{Name: objPath, Interfaces: []introspect.Interface{
		introspect.IntrospectData,
		prop.IntrospectData,
		{Name: rootIface, Methods: introspect.Methods(rootObj{m}), Properties: m.props.Introspection(rootIface)},
		{Name: appIface, Methods: introspect.Methods(appObj{m})},
		{Name: playerIface, Methods: playerMethods(m), Properties: m.props.Introspection(playerIface),
			Signals: []introspect.Signal{{Name: "Seeked", Args: []introspect.Arg{{Name: "Position", Type: "x"}}}}},
	}}
	_ = conn.Export(introspect.NewIntrospectable(node), objPath, "org.freedesktop.DBus.Introspectable")
	if _, err := conn.RequestName(busName, dbus.NameFlagDoNotQueue); err != nil {
		return nil, err
	}
	return m, nil
}

var notPath = regexp.MustCompile(`[^A-Za-z0-9_]`)

func (m *mpris) update(s playerState) {
	if s.Status != "" {
		m.set("PlaybackStatus", s.Status)
	}
	m.modes(s)
	m.props.SetMust(playerIface, "Position", s.Position)
	if s.Track != nil { // QML sends it only when it changes
		m.setTrack(*s.Track)
	}
	if s.Seeked {
		_ = m.conn.Emit(objPath, playerIface+".Seeked", s.Position)
	}
}

// The cover as the relay's cached file: BlueZ's cover art for cars (in review, 2026) reads
// only a file:// JPEG. Not cached yet: fetched, then the metadata again.
func (m *mpris) setTrack(t track) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.art = t.Art
	if p, u := coverFile(t.Art); p != "" && exists(p) {
		t.Art = fileURL(p)
	} else if p != "" {
		go m.fetchArt(t, p, u)
	}
	m.props.SetMust(playerIface, "Metadata", metadata(&t))
}

func (m *mpris) fetchArt(t track, p, u string) {
	relayed.fetch(u)
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.art == t.Art && exists(p) { // still the song playing
		t.Art = fileURL(p)
		m.props.SetMust(playerIface, "Metadata", metadata(&t))
	}
}

// The volume only when sent: 0 too, muted (shell widgets show it so).
func (m *mpris) modes(s playerState) {
	if s.CanPlay != nil {
		m.set("CanPlay", *s.CanPlay)
	}
	if s.Shuffle != nil {
		m.set("Shuffle", *s.Shuffle)
	}
	if s.Loop != "" {
		m.set("LoopStatus", s.Loop)
	}
	if s.Volume != nil {
		m.set("Volume", *s.Volume)
	}
}

// Only when it differs: clients get no needless signals.
func (m *mpris) set(name string, value any) {
	if old, err := m.props.Get(playerIface, name); err == nil && old.Value() == value {
		return
	}
	m.props.SetMust(playerIface, name, value)
}

func playerMethods(m *mpris) []introspect.Method {
	methods := introspect.Methods(playerObj{m})
	for i := range methods {
		if methods[i].Name == "SeekBy" {
			methods[i].Name = "Seek"
		}
	}
	return methods
}

// A copy that runs is asked to show its window. The name is taken later, by newMpris once
// the player is exported: Sailfish's lock screen reads it the moment the name appears and
// ignores a player it could not read then.
func running() bool {
	conn, err := sessionBus()
	if err != nil {
		return false
	}
	var owned bool
	if conn.BusObject().Call("org.freedesktop.DBus.NameHasOwner", 0, busName).Store(&owned) != nil || !owned {
		return false
	}
	obj := conn.Object(busName, objPath)
	token := map[string]dbus.Variant{"activation-token": dbus.MakeVariant(os.Getenv("XDG_ACTIVATION_TOKEN"))}
	if obj.Call(appIface+".Activate", 0, token).Err != nil {
		obj.Call(rootIface+".Raise", 0) // an older copy
	}
	return true
}
