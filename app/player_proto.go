// The player's bridge protocol: commands up from QML, state/track/error down to it.
// Pure data and mapping, so the host tests cover them; the cgo wiring is player_engine.go.
package main

import "encoding/json"

// QMediaPlayer's enums as the QML mirror reads them (miqt qt6/multimedia/gen_qmediaplayer.go).
// Qt 6 inserts StalledMedia=3, so Buffering..Invalid are 4..7 — not Qt 5's 3..6.
const (
	playbackStopped = 0
	playbackPlaying = 1
	playbackPaused  = 2

	statusNoMedia    = 0
	statusLoading    = 1
	statusLoaded     = 2
	statusStalled    = 3
	statusBuffering  = 4
	statusBuffered   = 5
	statusEndOfMedia = 6
	statusInvalid    = 7
)

// playerCmd is a command from QML: {cmd:"player", action:..., uri?, ms?, sink?, rg?, preamp?}.
// setRg: rg is even volume (0 off, 1 on), preamp the dB added to it, uri the song playing.
type playerCmd struct {
	Cmd    string  `json:"cmd"`
	Action string  `json:"action"`
	URI    string  `json:"uri"`
	Ms     int64   `json:"ms"`
	Sink   string  `json:"sink"`
	Rg     int     `json:"rg"`
	Preamp float64 `json:"preamp"`
}

// parsePlayerCmd reads a bridge message; ok when it is a player command. Any action counts:
// an unknown one is a no-op in the engine, never an MPRIS state update.
func parsePlayerCmd(msg string) (cmd playerCmd, ok bool) {
	if json.Unmarshal([]byte(msg), &cmd) != nil {
		return playerCmd{}, false
	}
	return cmd, cmd.Cmd == "player"
}

// The messages down to QML, as the sender's maps (main.go's sender). Position and duration
// are milliseconds; the state and status ints pass through as the engine reports them.
func playerStateMsg(position, duration int64, playbackState, mediaStatus int) map[string]any {
	return map[string]any{
		"cmd":           "playerState",
		"position":      position,
		"duration":      duration,
		"playbackState": playbackState,
		"mediaStatus":   mediaStatus,
	}
}

func playerTrackMsg(uri string) map[string]any {
	return map[string]any{"cmd": "playerTrack", "uri": uri}
}

func playerErrorMsg(code int, errorString string) map[string]any {
	return map[string]any{"cmd": "playerError", "code": code, "errorString": errorString}
}
