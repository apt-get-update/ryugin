package main

import (
	"encoding/binary"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// sineWav is 1 s of a 997 Hz sine, mono, 16 bit: its loudness is its level in dBFS.
func sineWav(db float64) []byte {
	const rate = 48000
	b := []byte("RIFF")
	b = binary.LittleEndian.AppendUint32(b, 36+2*rate)
	b = append(b, "WAVEfmt "...)
	for _, v := range []uint32{16, 1 | 1<<16, rate, 2 * rate, 2 | 16<<16} {
		b = binary.LittleEndian.AppendUint32(b, v)
	}
	b = binary.LittleEndian.AppendUint32(append(b, "data"...), 2*rate)
	for i := range rate {
		v := 32767 * math.Pow(10, db/20) * math.Sin(2*math.Pi*997*float64(i)/rate)
		b = binary.LittleEndian.AppendUint16(b, uint16(int16(math.Round(v))))
	}
	return b
}

func relayURL(id string) string {
	return "http://127.0.0.1:1/key/?u=" + url.QueryEscape("https://navidrome/rest/stream?id="+id)
}

func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(20 * time.Second); !ok(); time.Sleep(10 * time.Millisecond) {
		if time.Now().After(end) {
			t.Fatal("waited in vain for", what)
		}
	}
}

func newLoudness(file string, dirs ...string) *loudness {
	l := &loudness{told: func() {}}
	l.open(file, dirs...)
	return l
}

func wantGain(t *testing.T, l *loudness, id string, preamp, want float64) {
	t.Helper()
	if got := l.gain(relayURL(id), preamp); math.Abs(got-want) > 0.05 {
		t.Errorf("gain of %s, pre-amp %v: %.2f dB, want %.2f", id, preamp, got, want)
	}
}

func TestLoudnessGain(t *testing.T) {
	file := filepath.Join(t.TempDir(), "loudness")
	wantGain(t, newLoudness(file), "new", 0, evenLUFS-usualLUFS) // none measured
	_ = os.WriteFile(file, []byte("loud -6.00 1.0000\nnormal -12.00 0.9000\nquiet -30.00 0.5000\nsilent -70.00 0.0000\n"+
		"bad x 1\nbad -9.00 x\nbad -9.00\ncut -9.00 0.9"), 0o600)
	l := newLoudness(file)
	wantGain(t, l, "loud", 0, -12)
	wantGain(t, l, "loud", 3, -9)
	wantGain(t, l, "quiet", 0, 6.02) // its peak at full scale, not over: 12 dB would clip
	wantGain(t, l, "quiet", -9, 3)
	wantGain(t, l, "silent", 0, 20)
	for _, id := range []string{"new", "cut", "bad"} { // as the median song (-12)
		wantGain(t, l, id, 0, -6)
	}
	wantGain(t, l, "new", 12, 0) // its peak is not known: never louder than the file
	for _, uri := range []string{"", "file:///a.flac", "%", strings.Replace(relayURL("loud"), "stream", "getCoverArt", 1)} {
		if id := songID(uri); id != "" {
			t.Errorf("songID(%q) = %q", uri, id)
		}
	}
}

// Bounded: the last ones measured stay, in the file too.
func TestLoudnessBounded(t *testing.T) {
	file := filepath.Join(t.TempDir(), "loudness")
	var b strings.Builder
	for i := range measuresMax + 5 {
		_, _ = fmt.Fprintf(&b, "s%d -10.00 1.0000\n", i)
	}
	_ = os.WriteFile(file, []byte(b.String()), 0o600)
	for range 2 {
		l := newLoudness(file)
		_, first := l.songs["s0"]
		_, last := l.songs[fmt.Sprintf("s%d", measuresMax+4)]
		if first || !last || len(l.songs) > measuresMax {
			t.Errorf("%d songs kept, the first %v, the last %v", len(l.songs), first, last)
		}
	}
	if data, _ := os.ReadFile(file); len(data) >= b.Len() {
		t.Error("the file still grows")
	}
}

// The songs on the disk are measured only when it is on, once, and the next run knows them.
func TestLoudnessMeasured(t *testing.T) {
	dir := t.TempDir()
	songs, pins, file := filepath.Join(dir, "songs"), filepath.Join(dir, "pins"), filepath.Join(dir, "loudness")
	for _, d := range []string{songs, pins} {
		_ = os.Mkdir(d, 0o700)
	}
	for name, data := range map[string][]byte{"songs/a": sineWav(-30), "pins/b": sineWav(-10), "songs/broken": []byte("no song"), "songs/.part-1": sineWav(-10)} {
		_ = os.WriteFile(filepath.Join(dir, name), data, 0o600)
	}
	l := newLoudness(file, songs, pins)
	told := make(chan bool, 9)
	l.told = func() { told <- true }
	l.look()
	if l.busy {
		t.Error("off, and it measures")
	}
	l.set(true)
	idle := func() bool { l.mu.Lock(); defer l.mu.Unlock(); return !l.busy }
	eventually(t, "the measures", idle)
	<-told
	<-told
	l.set(true) // nothing left
	eventually(t, "the second look", idle)
	l.set(false)
	for _, l := range []*loudness{l, newLoudness(file, songs, pins)} {
		wantGain(t, l, "a", 0, 12)
		wantGain(t, l, "b", 0, -8)
		if len(l.songs) != 2 {
			t.Error("measured:", l.songs)
		}
	}
	if data, _ := os.ReadFile(file); strings.Count(string(data), "\n") != 2 {
		t.Errorf("a line for each song, once: %q", data)
	}
	if len(l.bad) != 1 || len(told) != 0 {
		t.Error("the broken one:", l.bad, len(told))
	}
}

// Switched off as it measures: the songs left wait.
func TestLoudnessStops(t *testing.T) {
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "a"), sineWav(-30), 0o600)
	l := newLoudness(filepath.Join(t.TempDir(), "loudness"), dir)
	l.busy = true
	if p := l.next(); p != "" || l.busy {
		t.Errorf("off: next %q, busy %v", p, l.busy)
	}
}

// A song played through the relay is measured once downloaded.
func TestLoudnessDownloaded(t *testing.T) {
	navidrome := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write(sineWav(-28)) }))
	defer navidrome.Close()
	prefix, err := streamProxy(navidrome.Client().Transport, t.TempDir(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	loud.set(true)
	defer loud.set(false)
	uri := prefix + url.QueryEscape(navidrome.URL+"/rest/stream?id=x")
	res, err := http.Get(uri)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = io.Copy(io.Discard, res.Body)
	_ = res.Body.Close()
	eventually(t, "the song's gain", func() bool { return math.Abs(loud.gain(uri, 0)-10) < 0.05 })
}
