package main

import (
	"encoding/json"
	"fmt"
	"reflect"
	"testing"
)

func TestParsePlayerCmd(t *testing.T) {
	cases := []struct {
		msg    string
		ok     bool
		action string
	}{
		{`{"cmd":"player","action":"setUri","uri":"file:///a.flac"}`, true, "setUri"},
		{`{"cmd":"player","action":"setNextUri","uri":"file:///b.flac"}`, true, "setNextUri"},
		{`{"cmd":"player","action":"play"}`, true, "play"},
		{`{"cmd":"player","action":"pause"}`, true, "pause"},
		{`{"cmd":"player","action":"stop"}`, true, "stop"},
		{`{"cmd":"player","action":"seek","ms":1234}`, true, "seek"},
		{`{"cmd":"player","action":"setDevice","sink":"bluez_sink"}`, true, "setDevice"},
		{`{"cmd":"player","action":"setRg","rg":2,"preamp":1.5}`, true, "setRg"},
		{`{"cmd":"player","action":"bogus"}`, true, "bogus"}, // consumed, a no-op in the engine
		{`{"cmd":"coverColor","url":"x"}`, false, ""},
		{`{"status":"Playing","position":0}`, false, ""},
		{`not json`, false, ""},
		{``, false, ""},
	}
	for _, c := range cases {
		cmd, ok := parsePlayerCmd(c.msg)
		if ok != c.ok || cmd.Action != c.action {
			t.Errorf("parsePlayerCmd(%q) = (%+v, %v), want ok=%v action=%q", c.msg, cmd, ok, c.ok, c.action)
		}
	}
}

func TestParsePlayerCmdFields(t *testing.T) {
	cmd, ok := parsePlayerCmd(`{"cmd":"player","action":"setUri","uri":"file:///a.flac","ms":5,"sink":"s","rg":2,"preamp":1.5,"nonce":0.1}`)
	if !ok {
		t.Fatal("a player command was not recognised")
	}
	if cmd.URI != "file:///a.flac" || cmd.Ms != 5 || cmd.Sink != "s" || cmd.Rg != 2 || cmd.Preamp != 1.5 {
		t.Errorf("fields = %+v, want uri=file:///a.flac ms=5 sink=s rg=2 preamp=1.5", cmd)
	}
	// absent rg/preamp mean off and no added gain
	cmd, ok = parsePlayerCmd(`{"cmd":"player","action":"play"}`)
	if !ok || cmd.Rg != 0 || cmd.Preamp != 0 {
		t.Errorf("defaults = %+v ok=%v, want rg=0 preamp=0", cmd, ok)
	}
}

// assertMsg compares a bridge map with the JSON QML must receive, key order aside.
func assertMsg(t *testing.T, got map[string]any, want string) {
	t.Helper()
	data, err := json.Marshal(got)
	if err != nil {
		t.Fatal(err)
	}
	var g, w map[string]any
	if err := json.Unmarshal(data, &g); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(want), &w); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(g, w) {
		t.Errorf("got %s, want %s", data, want)
	}
}

func TestPlayerStateMsg(t *testing.T) {
	// Every state and status forwards unchanged; the ints are Qt 6's (StalledMedia=3 shifts
	// Buffering..Invalid to 4..7). Position and duration are milliseconds.
	cases := []struct {
		state, status, wantState, wantStatus int
	}{
		{playbackStopped, statusNoMedia, 0, 0},
		{playbackPlaying, statusLoading, 1, 1},
		{playbackPaused, statusLoaded, 2, 2},
		{playbackPlaying, statusStalled, 1, 3},
		{playbackPlaying, statusBuffering, 1, 4},
		{playbackPlaying, statusBuffered, 1, 5},
		{playbackStopped, statusEndOfMedia, 0, 6},
		{playbackStopped, statusInvalid, 0, 7},
	}
	for _, c := range cases {
		got := playerStateMsg(1500, 240000, c.state, c.status)
		want := fmt.Sprintf(`{"cmd":"playerState","position":1500,"duration":240000,"playbackState":%d,"mediaStatus":%d}`, c.wantState, c.wantStatus)
		assertMsg(t, got, want)
	}
}

func TestPlayerTrackMsg(t *testing.T) {
	assertMsg(t, playerTrackMsg("file:///b.flac"), `{"cmd":"playerTrack","uri":"file:///b.flac"}`)
}

func TestPlayerErrorMsg(t *testing.T) {
	assertMsg(t, playerErrorMsg(1, "no such file"), `{"cmd":"playerError","code":1,"errorString":"no such file"}`)
}
