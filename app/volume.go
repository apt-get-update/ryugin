//go:build !silica

// The volume is PipeWire's stream volume, the one the desktop's mixer shows (through pactl,
// libpulse): Ryūgin plays at full and its slider sets its stream's, both ways. Without
// pactl, no volume of its own: the system's alone.
package main

import (
	"bufio"
	"encoding/json"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"sync"
	"time"
)

type sinkInput struct {
	Index  int    `json:"index"`
	Client string `json:"client"`
	Mute   bool   `json:"mute"`
	Volume map[string]struct {
		Value int `json:"value"`
	} `json:"volume"`
}

// 0 muted, 1 full (100 %; more is clipped).
func (s sinkInput) level() float64 {
	sum, n := 0, 0
	for _, c := range s.Volume {
		sum += c.Value
		n++
	}
	if s.Mute || n == 0 {
		return 0
	}
	return min(1, float64(sum)/float64(n)/65536)
}

func pactlJSON(v any, args ...string) error {
	out, err := exec.Command("pactl", append([]string{"-f", "json"}, args...)...).Output()
	if err != nil {
		return err
	}
	return json.Unmarshal(out, v)
}

// This process's streams: the sink inputs of its clients.
func ownStreams() []sinkInput {
	var clients []struct {
		Index      int               `json:"index"`
		Properties map[string]string `json:"properties"`
	}
	var inputs []sinkInput
	if pactlJSON(&clients, "list", "clients") != nil || pactlJSON(&inputs, "list", "sink-inputs") != nil {
		return nil
	}
	pid := strconv.Itoa(os.Getpid())
	mine := map[string]bool{}
	for _, c := range clients {
		if c.Properties["application.process.id"] == pid {
			mine[strconv.Itoa(c.Index)] = true
		}
	}
	var out []sinkInput
	for _, s := range inputs {
		if mine[s.Client] {
			out = append(out, s)
		}
	}
	return out
}

type sysVolume struct {
	mu     sync.Mutex
	want   *float64 // asked for: set by the worker (the last one only, a slider sends many)
	busy   bool
	before bool      // asked before a stream was there: set on the first one
	quiet  time.Time // until then, the stream's changes are this app's own: not told back
	send   func(map[string]any)
}

// QML is told whether the volume is the system's; then each change of the stream's.
func startVolume(send func(map[string]any)) {
	if _, err := exec.LookPath("pactl"); err != nil {
		send(map[string]any{"cmd": "systemVolume", "available": false})
		return
	}
	v := &sysVolume{send: send}
	setVolume = v.ask
	send(map[string]any{"cmd": "systemVolume", "available": true})
	go v.watch()
}

var sinkEvent = regexp.MustCompile(`'(new|change)' on sink-input #`)

// The mixer's changes, and a new stream (the first song, after a pause...).
func (v *sysVolume) watch() {
	cmd := exec.Command("pactl", "subscribe")
	out, err := cmd.StdoutPipe()
	if err != nil || cmd.Start() != nil {
		return
	}
	v.report()
	lines := bufio.NewScanner(out)
	for lines.Scan() {
		if sinkEvent.MatchString(lines.Text()) {
			v.report()
		}
	}
}

func (v *sysVolume) report() {
	l := ownStreams()
	if len(l) == 0 {
		return
	}
	v.mu.Lock()
	early := v.before && v.want != nil
	v.before = false
	echo := v.busy || time.Now().Before(v.quiet) // a wheel or a slider at work: no jump back
	v.mu.Unlock()
	if early {
		v.work()
		return
	}
	if echo {
		return
	}
	v.send(map[string]any{"cmd": "systemVolume", "value": l[0].level()})
}

func (v *sysVolume) ask(level float64) {
	v.mu.Lock()
	v.want = &level
	run := !v.busy
	v.busy = true
	v.mu.Unlock()
	if run {
		go v.work()
	}
}

// Sets the last level asked for on the streams, until none is left to set.
func (v *sysVolume) work() {
	for {
		v.mu.Lock()
		want := v.want
		v.want = nil
		if want == nil {
			v.busy = false
			v.mu.Unlock()
			return
		}
		v.quiet = time.Now().Add(500 * time.Millisecond)
		v.mu.Unlock()
		l := ownStreams()
		if len(l) == 0 {
			v.mu.Lock()
			v.want, v.before, v.busy = want, true, false
			v.mu.Unlock()
			return
		}
		pct := strconv.Itoa(int(*want*100+0.5)) + "%"
		for _, s := range l {
			i := strconv.Itoa(s.Index)
			_ = exec.Command("pactl", "set-sink-input-volume", i, pct).Run()
			if s.Mute && *want > 0 { // muted in the mixer, raised here
				_ = exec.Command("pactl", "set-sink-input-mute", i, "0").Run()
			}
		}
		v.mu.Lock()
		v.quiet = time.Now().Add(500 * time.Millisecond)
		v.mu.Unlock()
	}
}
