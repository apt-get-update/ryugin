// Even volume: every song at the same loudness. Each one is measured here once
// (loudness.c), its tags left alone: made by different tools, they disagree by 10 dB.
package main

/*
#cgo LDFLAGS: -lm
#include <stdlib.h>
#include "loudness.h"
*/
import "C"

import (
	"fmt"
	"log"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	evenLUFS    = -18.0 // ReplayGain 2's level: nearly every song reaches it without a clipped peak
	usualLUFS   = -11.0 // a song not measured yet, with none measured to compare it to
	measuresMax = 10000 // songs remembered, the last ones measured (400 KB)
)

type measured struct{ lufs, peak float64 }

// loudness holds the songs measured, by id: in memory, and a line each ("id lufs peak") in
// file, kept when the song leaves the cache.
type loudness struct {
	mu    sync.Mutex
	file  string
	dirs  []string // the songs' folders: whole files only, but the ".part-*"
	songs map[string]measured
	bad   map[string]bool // paths that cannot be measured, not tried again in this run
	on    bool
	busy  bool
	told  func() // a song was measured
}

var loud = &loudness{told: func() {}}

// open reads the songs measured in the last runs. A line cut short (killed as it was
// written, a full disk) does not count.
func (l *loudness) open(file string, dirs ...string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.file, l.dirs, l.songs, l.bad = file, dirs, map[string]measured{}, map[string]bool{}
	data, _ := os.ReadFile(file)
	lines := strings.SplitAfter(string(data), "\n")
	if old := len(lines) - measuresMax; old > 0 {
		lines = lines[old:]
		if os.WriteFile(file+".new", []byte(strings.Join(lines, "")), 0o644) == nil {
			_ = os.Rename(file+".new", file)
		}
	}
	for _, line := range lines {
		f := strings.Fields(line)
		if len(f) != 3 || !strings.HasSuffix(line, "\n") {
			continue
		}
		lufs, err1 := strconv.ParseFloat(f[1], 64)
		peak, err2 := strconv.ParseFloat(f[2], 64)
		if err1 == nil && err2 == nil {
			l.songs[f[0]] = measured{lufs, peak}
		}
	}
}

// gain is the dB that bring the song of a relay URL to evenLUFS + preamp, but never its peak
// over full scale: a quiet song with a loud moment stays quieter rather than distorted. A
// song not measured yet is taken for the usual one here.
func (l *loudness) gain(uri string, preamp float64) float64 {
	l.mu.Lock()
	defer l.mu.Unlock()
	m, ok := l.songs[songID(uri)]
	if !ok {
		m = measured{l.usual(), 1}
	}
	return min(evenLUFS+preamp-m.lufs, -20*math.Log10(m.peak), 20) // 20: GStreamer's volume stops there
}

// l.mu held. The median of the songs measured.
func (l *loudness) usual() float64 {
	if len(l.songs) == 0 {
		return usualLUFS
	}
	all := make([]float64, 0, len(l.songs))
	for _, m := range l.songs {
		all = append(all, m.lufs)
	}
	slices.Sort(all)
	return all[len(all)/2]
}

// "" when uri is no song through the relay.
func songID(uri string) string {
	u := asked(uri)
	if u == nil || isCover(u) {
		return ""
	}
	return cacheKey(u)
}

// Off: nothing more is measured.
func (l *loudness) set(on bool) {
	l.mu.Lock()
	l.on = on
	l.mu.Unlock()
	l.look()
}

// look measures the songs on the disk that are not yet, one after the other.
func (l *loudness) look() {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.on && !l.busy {
		l.busy = true
		go func() {
			for p := l.next(); p != ""; p = l.next() {
				l.measure(p)
			}
		}()
	}
}

// The newest song not measured: the one just downloaded, to play next. "": done (busy no more).
func (l *loudness) next() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	path, newest := "", time.Time{}
	for _, dir := range l.dirs {
		entries, _ := os.ReadDir(dir)
		for _, e := range entries {
			p := filepath.Join(dir, e.Name())
			_, known := l.songs[e.Name()]
			if known || l.bad[p] || strings.HasPrefix(e.Name(), ".part-") {
				continue
			}
			if i, err := e.Info(); err == nil && i.ModTime().After(newest) {
				path, newest = p, i.ModTime()
			}
		}
	}
	if !l.on {
		path = ""
	}
	l.busy = path != ""
	return path
}

func (l *loudness) measure(path string) {
	var lufs, peak C.double
	ok := false
	cString(path, func(c *C.char) { ok = C.loudness_measure(c, &lufs, &peak) != 0 })
	l.mu.Lock()
	defer l.mu.Unlock()
	if !ok {
		log.Println("loudness: not measured:", filepath.Base(path))
		l.bad[path] = true
		return
	}
	id := filepath.Base(path)
	l.songs[id] = measured{float64(lufs), float64(peak)}
	if f, err := os.OpenFile(l.file, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644); err == nil {
		_, _ = fmt.Fprintf(f, "%s %.2f %.4f\n", id, lufs, peak) // one write: whole or not at all
		_ = f.Close()
	}
	go l.told()
}
