package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/godbus/dbus/v5"
	"github.com/godbus/dbus/v5/prop"
)

// The relay adds the account to its server's requests only (QML's URLs hold no token),
// once told it by POST auth; a URL without the run's key is refused.
func TestRelaySigns(t *testing.T) {
	var mu sync.Mutex
	var got []string
	heard := func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		got = append(got, r.URL.Query().Get("u")+r.URL.Query().Get("t")+r.URL.Query().Get("s"))
		mu.Unlock()
		w.Write([]byte("\xff\xd8 a jpeg"))
	}
	navidrome := httptest.NewTLSServer(http.HandlerFunc(heard))
	defer navidrome.Close()
	other := httptest.NewTLSServer(http.HandlerFunc(heard))
	defer other.Close()
	prefix, err := streamProxy(navidrome.Client().Transport, t.TempDir(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	base := strings.TrimSuffix(prefix, "?u=")
	cover := func(server, id string) string {
		res, err := http.Get(prefix + url.QueryEscape(server+"/rest/getCoverArt?size=1&id="+id))
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		mu.Lock()
		defer mu.Unlock()
		return got[len(got)-1]
	}
	if a := cover(navidrome.URL, "a"); a != "" {
		t.Error("signed before auth:", a)
	}
	if res, err := http.Get(base + "auth"); err != nil || res.StatusCode != http.StatusMethodNotAllowed {
		t.Fatal("auth by GET:", err, res)
	}
	res, err := http.PostForm(base+"auth", url.Values{"url": {navidrome.URL}, "u": {"me"}, "t": {"tok"}, "s": {"salt"}})
	if err != nil || res.StatusCode != http.StatusAccepted {
		t.Fatal("auth:", err, res)
	}
	if a := cover(navidrome.URL, "b"); a != "metoksalt" {
		t.Error("its server, not signed:", a)
	}
	if a := cover(other.URL, "c"); a != "" {
		t.Error("another server got the token:", a)
	}
	p, _ := url.Parse(prefix)
	res, err = http.Get("http://" + p.Host + "/?u=" + url.QueryEscape(navidrome.URL+"/rest/getCoverArt?size=1&id=d"))
	if err != nil || res.StatusCode != http.StatusNotFound {
		t.Error("no key, not refused:", err, res)
	}
}

// The phone's player gets Navidrome's https stream over plain http, and can seek in it.
func TestStreamProxy(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rest/stream" || r.URL.Query().Get("id") != "s1" {
			http.NotFound(w, r)
			return
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	prefix, err := streamProxy(navidrome.Client().Transport, t.TempDir(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}

	req, _ := http.NewRequest("GET", prefix+url.QueryEscape(navidrome.URL+"/rest/stream?u=x&id=s1"), nil)
	req.Header.Set("Range", "bytes=100-109")
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if res.StatusCode != http.StatusPartialContent || !bytes.Equal(body, song[100:110]) {
		t.Fatalf("seek: %d %q", res.StatusCode, body)
	}

	res, err = http.Get(prefix + url.QueryEscape(navidrome.URL+"/rest/getUser?id=s1"))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusBadRequest {
		t.Error("only streams go through, got", res.StatusCode)
	}
	res, err = http.Get(prefix + url.QueryEscape("ftp://x/rest/stream?id=s1"))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusBadRequest {
		t.Error("only http and https go through, got", res.StatusCode)
	}
	res, err = http.Get(prefix + url.QueryEscape("ftp://h/rest/stream?id=s1"))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusBadRequest {
		t.Error("only http and https go through, got", res.StatusCode)
	}
}

// No socket left (too many open files): an error, not a crash.
func TestStreamProxyNoSocket(t *testing.T) {
	var old syscall.Rlimit
	syscall.Getrlimit(syscall.RLIMIT_NOFILE, &old)
	low := old
	low.Cur = 0
	syscall.Setrlimit(syscall.RLIMIT_NOFILE, &low)
	_, err := streamProxy(nil, t.TempDir(), t.TempDir())
	syscall.Setrlimit(syscall.RLIMIT_NOFILE, &old)
	if err == nil {
		t.Error("no error")
	}
}

// A song streamed whole is cached: it plays again (and seeks) with the server gone.
func TestSongCache(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("id") == "gone" { // Navidrome's error, with a 200
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"subsonic-response":{"status":"failed","error":{"code":0,"message":"no such file"}}}`))
			return
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	dir := t.TempDir()
	prefix, err := streamProxy(navidrome.Client().Transport, dir, filepath.Join(dir, "pinned"))
	if err != nil {
		t.Fatal(err)
	}
	get := func(id, rng string) (int, []byte) {
		req, _ := http.NewRequest("GET", prefix+url.QueryEscape(navidrome.URL+"/rest/stream?id="+id), nil)
		if rng != "" {
			req.Header.Set("Range", rng)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		body, _ := io.ReadAll(res.Body)
		return res.StatusCode, body
	}
	songs := filepath.Join(dir, "songs")
	cached := func(id string) bool {
		for range 100 {
			if _, err := os.Stat(filepath.Join(songs, id)); err == nil {
				return true
			}
			time.Sleep(20 * time.Millisecond)
		}
		return false
	}
	get("s1", "bytes=0-") // FFmpeg's first request: 206, every byte
	get("s2", "")         // 200
	get("s3", "bytes=100-109")
	get("..", "")   // not a file name: never cached
	get("gone", "") // an error: never cached
	if !cached("s1") || !cached("s2") || !cached("s3") {
		t.Fatal("not cached")
	}
	if entries, _ := os.ReadDir(songs); len(entries) != 3 {
		t.Error("only the songs are cached (a seek's too: downloaded whole), not a part, a bad id or an error:", entries)
	}

	navidrome.Close()
	if code, body := get("s1", "bytes=100-109"); code != http.StatusPartialContent || !bytes.Equal(body, song[100:110]) {
		t.Fatalf("from the cache: %d %q", code, body)
	}
}

// A cover cut short, or one with nowhere to go, is dropped.
func TestSongCacheDropped(t *testing.T) {
	dir := t.TempDir()
	for _, c := range []struct {
		total int64
		path  string
		read  int
	}{
		{10, filepath.Join(dir, "short"), 3},    // fewer bytes than said
		{3, filepath.Join(dir, "no", "dir"), 3}, // nowhere to go
		{-1, filepath.Join(dir, "cut"), 1},      // size unknown, not read to the end
	} {
		f, _ := os.CreateTemp(dir, ".part-*")
		body := &caching{ReadCloser: io.NopCloser(strings.NewReader("abc")), f: f, total: c.total, path: c.path}
		if c.read == 3 {
			io.ReadAll(body)
		} else {
			body.Read(make([]byte, c.read))
		}
		body.Close()
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 0 {
		t.Error("left:", entries)
	}
}

// Over its size, the cache drops the songs played longest ago.
func TestSongCacheTrim(t *testing.T) {
	dir := t.TempDir()
	for i, name := range []string{"old", "new"} {
		p := filepath.Join(dir, name)
		os.WriteFile(p, make([]byte, 10), 0o644)
		at := time.Now().Add(time.Duration(i-2) * time.Hour)
		os.Chtimes(p, at, at)
	}
	trim(dir, 15, 0)
	if _, err := os.Stat(filepath.Join(dir, "old")); err == nil {
		t.Error("the oldest song is kept")
	}
	if _, err := os.Stat(filepath.Join(dir, "new")); err != nil {
		t.Error("the newest song is gone")
	}
}

// The settings page: off (only the song playing and the next kept), its size, clear.
func TestSongCacheControl(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	prefix, err := streamProxy(navidrome.Client().Transport, dir, filepath.Join(dir, "pinned"))
	if err != nil {
		t.Fatal(err)
	}
	control := strings.TrimSuffix(prefix, "?u=") + "cache?"
	size := func(q string) string {
		res, err := http.Get(control + q)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		return string(b)
	}
	play := func(id string) {
		res, err := http.Get(prefix + url.QueryEscape(navidrome.URL+"/rest/stream?id="+id))
		if err != nil {
			t.Fatal(err)
		}
		io.Copy(io.Discard, res.Body)
		res.Body.Close()
		time.Sleep(100 * time.Millisecond) // the copy is renamed after the answer
	}
	songs, covers := filepath.Join(dir, "songs"), filepath.Join(dir, "covers")
	os.WriteFile(filepath.Join(covers, "cover.360.a"), []byte("jpeg"), 0o644)
	os.WriteFile(filepath.Join(dir, "pinned", "p1"), []byte("pinned!"), 0o644) // never cleared here
	old := filepath.Join(songs, "old")
	os.WriteFile(old, song, 0o644)
	os.Chtimes(old, time.Now().Add(-time.Hour), time.Now().Add(-time.Hour))

	size("on=0")
	play("s1")
	play("s2")
	play("s3")
	if entries, _ := os.ReadDir(songs); len(entries) != 2 || entries[0].Name() != "s2" || entries[1].Name() != "s3" {
		t.Error("off, only the 2 newest songs stay:", entries)
	}
	size("on=1")
	play("s1")
	if got := size(""); got != `{"songs":42000,"covers":4,"pins":7}` {
		t.Error("three songs:", got)
	}
	if got := size("limit=0.00002"); got != `{"songs":14000,"covers":4,"pins":7}` { // 21 KB: the newest song left
		t.Error("smaller:", got)
	}
	if _, err := os.Stat(filepath.Join(songs, "s1")); err != nil {
		t.Error("the newest song is gone")
	}
	if got := size("clear=songs"); got != `{"songs":0,"covers":4,"pins":7}` {
		t.Error("songs cleared, covers kept:", got)
	}
	if got := size("clear=covers"); got != `{"songs":0,"covers":0,"pins":7}` {
		t.Error("covers cleared:", got)
	}
}

// A cover (any size, sent chunked) is cached by id and size: it shows with the server gone.
// Navidrome's placeholder and errors are not.
func TestCoverCache(t *testing.T) {
	jpeg := bytes.Repeat([]byte("\xff\xd8jpeg"), 500)
	webp := append([]byte("RIFF\x00\x10\x00\x00WEBPVP8L"), bytes.Repeat([]byte{7}, 500)...) // Navidrome's placeholder
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rest/getCoverArt" {
			http.NotFound(w, r)
			return
		}
		switch r.URL.Query().Get("id") {
		case "al-2_0":
			w.Write(webp)
			return
		case "al-err": // a file it cannot open: its error, with a 200
			w.Header().Set("Content-Type", "application/json")
			w.Write([]byte(`{"subsonic-response":{"status":"failed"}}`))
			return
		case "al-404":
			http.NotFound(w, r)
			return
		}
		w.Write(jpeg[:100])
		w.(http.Flusher).Flush() // chunked: no Content-Length
		w.Write(jpeg[100:])
	}))
	dir := t.TempDir()
	prefix, err := streamProxy(navidrome.Client().Transport, dir, filepath.Join(dir, "pinned"))
	if err != nil {
		t.Fatal(err)
	}
	get := func(q string) (int, []byte) {
		res, err := http.Get(prefix + url.QueryEscape(navidrome.URL+"/rest/getCoverArt?"+q))
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		return res.StatusCode, b
	}
	get("id=al-1_0&size=300")
	get("id=al-1_0&size=../x")                                    // not a plain size: not cached
	if _, b := get("id=al-2_0&size=300"); !bytes.Equal(b, webp) { // the placeholder: shown, not cached
		t.Fatalf("placeholder: %d bytes", len(b))
	}
	get("id=al-err&size=300")
	if code, _ := get("id=al-404&size=300"); code != http.StatusNotFound {
		t.Error("404:", code)
	}
	for range 100 {
		if _, err := os.Stat(filepath.Join(dir, "covers", "cover.300.al-1_0")); err == nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if entries, _ := os.ReadDir(filepath.Join(dir, "covers")); len(entries) != 1 {
		t.Fatal("one cover cached:", entries)
	}
	// Cleared while it runs (Settings › Apps): the next cover is kept again.
	os.RemoveAll(filepath.Join(dir, "covers"))
	get("id=al-3_0&size=300")
	for range 100 {
		if _, err := os.Stat(filepath.Join(dir, "covers", "cover.300.al-3_0")); err == nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if _, err := os.Stat(filepath.Join(dir, "covers", "cover.300.al-3_0")); err != nil {
		t.Fatal("not kept after the cache was cleared:", err)
	}
	get("id=al-1_0&size=300") // back in the cache too, for the check below
	for range 100 {
		if _, err := os.Stat(filepath.Join(dir, "covers", "cover.300.al-1_0")); err == nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	get("id=dc-4%3A1&size=300") // a disc's cover: its ":" kept as "_"
	for range 100 {
		if _, err := os.Stat(filepath.Join(dir, "covers", "cover.300.dc-4_1")); err == nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	navidrome.Close()
	for _, q := range []string{"id=al-1_0&size=300", "id=dc-4%3A1&size=300"} {
		if code, b := get(q); code != http.StatusOK || !bytes.Equal(b, jpeg) {
			t.Fatalf("%s from the cache: %d, %d bytes", q, code, len(b))
		}
	}
}

// Covers fetched ahead: the ones missing, one at a time; not songs; also with songs off.
func TestCoverPrefetch(t *testing.T) {
	var asked []string
	var mu sync.Mutex
	navidrome := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		asked = append(asked, r.URL.Path+"?"+r.URL.Query().Get("id"))
		mu.Unlock()
		w.Write([]byte("jpeg " + r.URL.Query().Get("id")))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	prefix, err := streamProxy(nil, dir, filepath.Join(dir, "pinned"))
	if err != nil {
		t.Fatal(err)
	}
	covers := filepath.Join(dir, "covers")
	os.WriteFile(filepath.Join(covers, "cover.360.have"), []byte("jpeg have"), 0o644)
	base := strings.TrimSuffix(prefix, "?u=")
	post := func(list ...string) {
		res, err := http.Post(base+"prefetch", "text/plain", strings.NewReader(strings.Join(list, "\n")))
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
	}
	done := func(n int) bool {
		for range 100 {
			if entries, _ := os.ReadDir(covers); len(entries) == n {
				return true
			}
			time.Sleep(20 * time.Millisecond)
		}
		return false
	}
	cover := func(id string) string { return navidrome.URL + "/rest/getCoverArt?size=360&id=" + id }

	post(cover("a1"), cover("have"), navidrome.URL+"/rest/stream?id=s1", "ftp://x/rest/getCoverArt?id=f",
		cover("../x"), "http://127.0.0.1:1/rest/getCoverArt?size=360&id=gone", cover("a2"))
	if !done(3) { // a2 last: the list is done
		t.Fatal("a1 and a2 fetched")
	}
	mu.Lock()
	if strings.Join(asked, " ") != "/rest/getCoverArt?a1 /rest/getCoverArt?a2" {
		t.Error("asked:", asked)
	}
	mu.Unlock()
	if b, _ := os.ReadFile(filepath.Join(covers, "cover.360.a2")); string(b) != "jpeg a2" {
		t.Errorf("a2: %q", b)
	}

	http.Get(base + "cache?on=0") // the songs' switch: covers are always kept
	time.Sleep(100 * time.Millisecond)
	post(cover("a3"))
	if !done(4) {
		t.Error("songs off, a cover is not fetched")
	}
}

// quick makes the downloads' waits short for a test.
func quick(t *testing.T, giveUp time.Duration) {
	s, r, g := stallAfter, retryAfter, giveUpAfter
	stallAfter, retryAfter, giveUpAfter = 100*time.Millisecond, 10*time.Millisecond, giveUp
	t.Cleanup(func() { stallAfter, retryAfter, giveUpAfter = s, r, g })
}

// flaky is Navidrome on a network that comes and goes: the answer to each request, in
// turn ("half": the headers and half the song, then the connection drops; "drop": it
// drops at once; "silent": half, then nothing; "missing": a 404; "shortrange": 10 bytes
// from the Range asked; "short": the song but its last byte; "norange": the whole song,
// Range or not; "slow": the same, slowly; "chunked": the whole song, size unknown), then
// the song as asked.
func flaky(song []byte, turns ...string) *httptest.Server {
	var mu sync.Mutex
	return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		turn := ""
		if len(turns) > 0 {
			turn, turns = turns[0], turns[1:]
		}
		mu.Unlock()
		switch turn {
		case "half", "silent":
			w.Header().Set("Content-Length", strconv.Itoa(len(song)))
			w.Write(song[:len(song)/2])
			w.(http.Flusher).Flush()
			if turn == "silent" {
				<-r.Context().Done()
				return
			}
			panic(http.ErrAbortHandler)
		case "drop":
			panic(http.ErrAbortHandler)
		case "missing":
			http.NotFound(w, r)
		case "shortrange":
			var from int
			fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-", &from)
			w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", from, from+9, len(song)))
			w.Header().Set("Content-Length", "10")
			w.WriteHeader(http.StatusPartialContent)
			w.Write(song[from : from+10])
		case "short":
			w.Header().Set("Content-Length", strconv.Itoa(len(song)))
			w.Write(song[:len(song)-1])
			panic(http.ErrAbortHandler)
		case "norange":
			w.Write(song)
		case "slow": // as norange, a tenth every 20 ms
			for i := range 10 {
				w.Write(song[i*len(song)/10 : (i+1)*len(song)/10])
				w.(http.Flusher).Flush()
				time.Sleep(20 * time.Millisecond)
			}
		case "chunked":
			w.Write(song[:100])
			w.(http.Flusher).Flush()
			w.Write(song[100:])
		default:
			http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
		}
	}))
}

// listen starts the relay in front of navidrome, and gives a song's URL through it.
func listen(t *testing.T, navidrome *httptest.Server, dir string) func(id string) string {
	prefix, err := streamProxy(navidrome.Client().Transport, dir, filepath.Join(dir, "pinned"))
	if err != nil {
		t.Fatal(err)
	}
	return func(id string) string { return prefix + url.QueryEscape(navidrome.URL+"/rest/stream?id="+id) }
}

func fetchSong(_ *testing.T, u, rng string) (int, []byte) {
	return fetchSongCtx(context.Background(), u, rng)
}

func fetchSongCtx(ctx context.Context, u, rng string) (int, []byte) {
	req, _ := http.NewRequestWithContext(ctx, "GET", u, nil)
	if rng != "" {
		req.Header.Set("Range", rng)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return 0, nil
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(res.Body)
	return res.StatusCode, body
}

func waitFor(path string, there bool) bool {
	for range 300 {
		if _, err := os.Stat(path); (err == nil) == there {
			return true
		}
		time.Sleep(10 * time.Millisecond)
	}
	return false
}

func parts(dir string) []string {
	p, _ := filepath.Glob(filepath.Join(dir, "songs", ".part-*"))
	return p
}

// Wi-Fi lost on the way out, mobile data a moment after: the song plays on, whole, and is
// cached.
func TestSongTakenUpAgain(t *testing.T) {
	quick(t, time.Minute)
	song := bytes.Repeat([]byte("fLaC0123456789"), 20000)
	navidrome := flaky(song, "half", "missing", "shortrange", "half", "silent", "drop", "short", "norange")
	defer navidrome.Close()
	dir := t.TempDir()
	os.MkdirAll(filepath.Join(dir, "songs"), 0o755)
	os.WriteFile(filepath.Join(dir, "songs", ".part-1"), []byte("x"), 0o644) // the last run's
	stream := listen(t, navidrome, dir)
	if len(parts(dir)) != 0 {
		t.Error("the last run's part is kept")
	}
	if code, body := fetchSong(t, stream("s1"), ""); code != http.StatusOK || !bytes.Equal(body, song) {
		t.Fatalf("%d, %d bytes of %d", code, len(body), len(song))
	}
	if !waitFor(filepath.Join(dir, "songs", "s1"), true) {
		t.Fatal("not cached")
	}
}

// Taken up again from its start (no Range), a song skipped slowly up to where it stopped
// is not dead: each byte, skipped or not, puts the watch back.
func TestSongTakenUpSlowly(t *testing.T) {
	quick(t, 250*time.Millisecond) // the watch: 100 ms; a skip: 100 ms, read in 20 ms steps
	song := bytes.Repeat([]byte("fLaC0123456789"), 20000)
	navidrome := flaky(song, "half", "slow", "slow", "slow", "slow")
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	if code, body := fetchSong(t, stream("s1"), ""); code != http.StatusOK || !bytes.Equal(body, song) {
		t.Fatalf("%d, %d bytes of %d", code, len(body), len(song))
	}
	if !waitFor(filepath.Join(dir, "songs", "s1"), true) { // and the download done with its folder
		t.Fatal("not cached")
	}
}

// A song of unknown size plays to its end, and is cached.
func TestSongUnknownSize(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := flaky(song, "chunked", "chunked")
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	if code, body := fetchSong(t, stream("s1"), "bytes=100-"); code != http.StatusOK || !bytes.Equal(body, song) {
		t.Fatalf("%d, %d bytes", code, len(body))
	}
	if !waitFor(filepath.Join(dir, "songs", "s1"), true) {
		t.Fatal("not cached")
	}
}

// A Range out of the song: all of it.
func TestSongRangeOut(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := flaky(song)
	defer navidrome.Close()
	stream := listen(t, navidrome, t.TempDir())
	for i, rng := range []string{"bytes=-500", "bytes=999999-"} {
		if code, body := fetchSong(t, stream(fmt.Sprint("s", i)), rng); code != http.StatusPartialContent || !bytes.Equal(body, song) {
			t.Errorf("%s: %d, %d bytes", rng, code, len(body))
		}
	}
}

// No network for too long: the song stops where it got to, nothing is kept. With no
// answer at all, the player gets the relay's error.
func TestSongGivenUp(t *testing.T) {
	quick(t, 50*time.Millisecond)
	song := bytes.Repeat([]byte("fLaC0123456789"), 20000)
	drops := make([]string, 200)
	for i := range drops {
		drops[i] = "drop"
	}
	navidrome := flaky(song, append([]string{"half"}, drops...)...)
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	if _, body := fetchSong(t, stream("s1"), ""); len(body) != len(song)/2 {
		t.Errorf("%d bytes, not the half that came", len(body))
	}
	if code, _ := fetchSong(t, stream("s2"), ""); code != http.StatusBadGateway {
		t.Error("no answer:", code)
	}
	if entries, _ := os.ReadDir(filepath.Join(dir, "songs")); len(entries) != 0 {
		t.Error("kept:", entries)
	}
}

// The player gone while it waits for the song (or for bytes further on): nothing stays
// waiting.
func TestSongPlayerGone(t *testing.T) {
	quick(t, time.Minute)
	song := bytes.Repeat([]byte("fLaC0123456789"), 20000)
	navidrome := flaky(song, "silent", "drop", "drop", "drop", "drop", "drop", "drop", "drop", "drop")
	defer navidrome.Close()
	stream := listen(t, navidrome, t.TempDir())
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if _, body := fetchSongCtx(ctx, stream("s1"), "bytes=270000-"); len(body) != 0 {
		t.Error("bytes not there yet:", len(body))
	}
	ctx, cancel = context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if _, body := fetchSongCtx(ctx, stream("s2"), ""); len(body) != 0 {
		t.Error("no answer yet:", len(body))
	}
}

// The player stops reading (another song): the relay stops sending.
func TestSongPlayerStops(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 2_000_000) // 28 MB: more than the sockets hold
	navidrome := flaky(song)
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	res, err := http.Get(stream("s1"))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Read(make([]byte, 10))
	res.Body.Close()
	if !waitFor(filepath.Join(dir, "songs", "s1"), true) {
		t.Fatal("not downloaded to the end")
	}
}

// The connection breaks while the relay writes: copyOut returns at the write error.
// Direct, not a client that hangs up: under load the request's context wins that race.
type brokenWriter struct{ header http.Header }

func (w brokenWriter) Header() http.Header       { return w.header }
func (w brokenWriter) Write([]byte) (int, error) { return 0, io.ErrClosedPipe }
func (w brokenWriter) WriteHeader(int)           {}

func TestCopyOutWriteFails(t *testing.T) {
	path := filepath.Join(t.TempDir(), "song")
	if err := os.WriteFile(path, bytes.Repeat([]byte("x"), 100), 0o644); err != nil {
		t.Fatal(err)
	}
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	d := &download{n: 100, total: 100, ready: true, done: true, wake: make(chan struct{})}
	r, _ := http.NewRequest("GET", "http://127.0.0.1/", nil)
	(&relay{}).copyOut(brokenWriter{http.Header{}}, r, d, f, 0, -1)
}

// The next song is downloaded once the one playing is there; a song played stops the
// other downloads.
func TestSongAhead(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	gate := make(chan struct{})
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("id") {
		case "nf":
			http.NotFound(w, r)
			return
		case "s1":
			<-gate
		case "s4": // no network: it waits to try again
			panic(http.ErrAbortHandler)
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	songs := filepath.Join(dir, "songs")
	ahead := func(id, after string) {
		res, err := http.Get(strings.Replace(stream(id), "/?u=", "/ahead?after="+after+"&u=", 1))
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != http.StatusAccepted {
			t.Error("ahead:", res.StatusCode)
		}
	}

	ahead("s2", "") // nothing else: at once
	if !waitFor(filepath.Join(songs, "s2"), true) {
		t.Fatal("s2 not downloaded")
	}
	ahead("s2", "") // there
	ahead("..", "") // not a song id

	var wg sync.WaitGroup
	for range 2 { // played twice at once: one download
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, body := fetchSong(t, stream("s1"), ""); !bytes.Equal(body, song) {
				t.Error("s1:", len(body))
			}
		}()
	}
	for len(parts(dir)) == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	ahead("s1", "")   // being downloaded
	ahead("s3", "s1") // after s1
	time.Sleep(50 * time.Millisecond)
	if _, err := os.Stat(filepath.Join(songs, "s3")); err == nil {
		t.Error("s3 downloaded before s1 is there")
	}
	close(gate)
	wg.Wait()
	if !waitFor(filepath.Join(songs, "s3"), true) {
		t.Fatal("s3 not downloaded after s1")
	}

	ahead("s4", "s3")                                                        // never comes
	time.Sleep(200 * time.Millisecond)                                       // waiting to try again
	if _, body := fetchSong(t, stream("s5"), ""); !bytes.Equal(body, song) { // not after s5: s4 stops
		t.Error("s5:", len(body))
	}
	if !waitFor(filepath.Join(songs, "s5"), true) || !waitFor(filepath.Join(songs, "s4"), false) {
		t.Error("s5 not kept, or s4 kept")
	}
	for range 100 {
		if len(parts(dir)) == 0 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if p := parts(dir); len(p) != 0 {
		t.Error("s4's part kept:", p)
	}
	if code, _ := fetchSong(t, stream("nf"), ""); code != http.StatusNotFound {
		t.Error("Navidrome's 404:", code)
	}
}

// A song skipped for one on the disk stops its download: no data spent on it.
func TestSongSkipped(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", strconv.Itoa(len(song)))
		w.Write(song[:100])
		w.(http.Flusher).Flush()
		<-r.Context().Done() // the rest never comes
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	songs := filepath.Join(dir, "songs")
	os.WriteFile(filepath.Join(songs, "s2"), song, 0o644)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go fetchSongCtx(ctx, stream("s1"), "") // the player still reads it
	for len(parts(dir)) == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	if _, body := fetchSong(t, stream("s2"), ""); !bytes.Equal(body, song) {
		t.Error("s2:", len(body))
	}
	if !waitFor(filepath.Join(songs, "s1"), false) {
		t.Error("s1 kept")
	}
	for range 100 {
		if len(parts(dir)) == 0 {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Error("s1 still downloading:", parts(dir))
}

// The next song asked before the player asks for the one it follows (they race) goes on.
func TestSongAheadFirst(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	gate := make(chan struct{})
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("id") == "s7" {
			<-gate
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	res, err := http.Get(strings.Replace(stream("s7"), "/?u=", "/ahead?after=s6&u=", 1))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	for len(parts(dir)) == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	if _, body := fetchSong(t, stream("s6"), ""); !bytes.Equal(body, song) {
		t.Error("s6:", len(body))
	}
	close(gate)
	if !waitFor(filepath.Join(dir, "songs", "s7"), true) || !waitFor(filepath.Join(dir, "songs", "s6"), true) {
		t.Error("s7 stopped by the song it follows")
	}
}

// No room for the song (store not writable, or full): it plays all the same, from
// Navidrome, or as far as it got.
func TestSongNoRoom(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := flaky(song)
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	songs := filepath.Join(dir, "songs")
	os.Chmod(songs, 0o500)
	if _, body := fetchSong(t, stream("s1"), ""); !bytes.Equal(body, song) {
		t.Error("not writable:", len(body))
	}
	res, err := http.Get(strings.Replace(stream("s2"), "/?u=", "/ahead?u=", 1))
	if err == nil {
		res.Body.Close()
	}
	os.Chmod(songs, 0o755)

	signal.Ignore(syscall.SIGXFSZ)
	defer signal.Reset(syscall.SIGXFSZ)
	var old syscall.Rlimit
	syscall.Getrlimit(syscall.RLIMIT_FSIZE, &old)
	low := old
	low.Cur = 5000
	syscall.Setrlimit(syscall.RLIMIT_FSIZE, &low)
	_, body := fetchSong(t, stream("s3"), "")
	syscall.Setrlimit(syscall.RLIMIT_FSIZE, &old)
	if len(body) >= len(song) {
		t.Error("full: all of it", len(body))
	}
	if entries, _ := os.ReadDir(songs); len(entries) != 0 {
		t.Error("kept:", entries)
	}
}

// connman is Sailfish OS's network service, on a test bus: its services, the one in use
// first.
type connman struct{ services [][2]string } // type, state

//nolint:unparam // a D-Bus method returns its error
func (c *connman) GetServices() ([]struct {
	Path  dbus.ObjectPath
	Props map[string]dbus.Variant
}, *dbus.Error) {
	out := []struct {
		Path  dbus.ObjectPath
		Props map[string]dbus.Variant
	}{}
	for i, s := range c.services {
		out = append(out, struct {
			Path  dbus.ObjectPath
			Props map[string]dbus.Variant
		}{dbus.ObjectPath(fmt.Sprint("/net/connman/service/s", i)), map[string]dbus.Variant{"Type": dbus.MakeVariant(s[0]), "State": dbus.MakeVariant(s[1])}})
	}
	return out, nil
}

// Mobile data or not: NetworkManager's word (a desktop), else connman's (Sailfish OS).
func TestMetered(t *testing.T) {
	srv := privateBus(t)
	conn := anonymous(t)
	if metered(conn) {
		t.Error("nothing on the bus: metered")
	}
	nm, err := prop.Export(srv, "/org/freedesktop/NetworkManager", prop.Map{"org.freedesktop.NetworkManager": {"Metered": {Value: uint32(1)}}})
	if err != nil {
		t.Fatal(err)
	}
	srv.RequestName("org.freedesktop.NetworkManager", dbus.NameFlagDoNotQueue)
	for m, want := range map[uint32]bool{1: true, 3: true, 2: false, 4: false, 0: false} {
		nm.SetMust("org.freedesktop.NetworkManager", "Metered", m)
		if metered(conn) != want {
			t.Errorf("NetworkManager %d: not %v", m, want)
		}
	}
	c := &connman{}
	srv.Export(c, "/", "net.connman.Manager")
	srv.RequestName("net.connman", dbus.NameFlagDoNotQueue)
	for _, s := range []struct {
		services [][2]string
		want     bool
	}{
		{[][2]string{{"cellular", "ready"}, {"wifi", "idle"}}, true},
		{[][2]string{{"wifi", "online"}, {"cellular", "ready"}}, false},
		{[][2]string{{"wifi", "idle"}, {"cellular", "online"}}, true},
		{[][2]string{{"wifi", "idle"}}, false}, // offline (NetworkManager's 1 not asked)
	} {
		c.services = s.services
		if metered(conn) != s.want {
			t.Errorf("connman %v: not %v", s.services, s.want)
		}
	}
	onMeter() // the system bus, if any: no crash
}

// QML asks the relay whether the network costs.
func TestNetworkAsked(t *testing.T) {
	old := onMeter
	onMeter = func() bool { return true }
	defer func() { onMeter = old }()
	prefix, err := streamProxy(nil, t.TempDir(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	res, err := http.Get(strings.TrimSuffix(prefix, "?u=") + "network")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if string(b) != `{"metered":true}` {
		t.Error(string(b))
	}
}

// A Subsonic URL's token stays out of the log; other errors pass as they are.
func TestNoURL(t *testing.T) {
	_, err := http.Get("http://127.0.0.1:1/rest/stream?t=secret")
	if e := noURL(err); e == nil || strings.Contains(e.Error(), "secret") {
		t.Error("url error:", e)
	}
	if plain := errors.New("plain"); noURL(plain) != plain {
		t.Error("plain error changed")
	}
}

// relayBase is the relay's own address, for its other asks.
func relayBase(stream func(string) string) string {
	return strings.TrimSuffix(strings.SplitAfter(stream(""), "/?u=")[0], "?u=")
}

// pinsOf asks the relay's GET /pins.
func pinsOf(t *testing.T, base string) (songs map[string]pinState, size int64) {
	res, err := http.Get(base + "pins")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var a struct {
		Songs map[string]pinState `json:"songs"`
		Bytes int64               `json:"bytes"`
	}
	if err := json.NewDecoder(res.Body).Decode(&a); err != nil {
		t.Fatal(err)
	}
	return a.Songs, a.Bytes
}

// waitPins polls GET /pins until ok says yes; false after 3 s.
func waitPins(t *testing.T, base string, ok func(map[string]pinState) bool) bool {
	for range 300 {
		if songs, _ := pinsOf(t, base); ok(songs) {
			return true
		}
		time.Sleep(10 * time.Millisecond)
	}
	return false
}

func postTo(t *testing.T, u, body string) int {
	res, err := http.Post(u, "text/plain", strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	return res.StatusCode
}

// Pinned songs download 2 at a time, in a lane a song played does not stop; a song in the
// cache moves to the pins; a song played as it is pinned is downloaded once.
func TestPin(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	gate := make(chan struct{})
	var mu sync.Mutex
	now, most, asked := 0, 0, map[string]int{}
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id := r.URL.Query().Get("id")
		mu.Lock()
		asked[id]++
		if strings.HasPrefix(id, "g") {
			now++
			most = max(most, now)
		}
		mu.Unlock()
		if strings.HasPrefix(id, "g") {
			<-gate
			mu.Lock()
			now--
			mu.Unlock()
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	base := relayBase(stream)
	pinned, songs := filepath.Join(dir, "pinned"), filepath.Join(dir, "songs")
	os.WriteFile(filepath.Join(songs, "c1"), song, 0o644)         // in the cache
	os.WriteFile(filepath.Join(pinned, "p0"), []byte("x"), 0o644) // pinned already
	s := func(id string) string { return navidrome.URL + "/rest/stream?id=" + id }

	if res, err := http.Get(base + "pin"); err != nil || res.StatusCode != http.StatusMethodNotAllowed {
		t.Fatal("a GET pins:", res, err)
	}
	body := strings.Join([]string{s("g1"), s("g2"), s("g3"), s("g1"), s("c1"), s("p0"), s(".."),
		navidrome.URL + "/rest/getCoverArt?id=a", "ftp://x/rest/stream?id=f"}, "\n")
	if code := postTo(t, base+"pin", body); code != http.StatusAccepted {
		t.Fatal("pin:", code)
	}
	if !waitPins(t, base, func(p map[string]pinState) bool {
		return p["g1"].State == "loading" && p["g2"].State == "loading" && p["g3"].State == "queued"
	}) {
		t.Fatal("not 2 loading, 1 queued")
	}
	if p, _ := pinsOf(t, base); p["c1"] != (pinState{14000, 14000, "done"}) || p["p0"].State != "done" || len(p) != 5 {
		t.Error("the cached song is not moved, or more pins:", p)
	}
	if exists(filepath.Join(songs, "c1")) {
		t.Error("c1 still in the cache")
	}

	// A song played stops no pin; one played as it is pinned waits for its pin.
	if _, b := fetchSong(t, stream("s9"), ""); !bytes.Equal(b, song) {
		t.Error("s9:", len(b))
	}
	got := make(chan []byte)
	go func() { _, b := fetchSong(t, stream("g1"), ""); got <- b }()
	time.Sleep(100 * time.Millisecond)
	if p, _ := pinsOf(t, base); p["g1"].State != "loading" || p["g2"].State != "loading" {
		t.Error("a song played stops the pins:", p)
	}
	close(gate)
	if b := <-got; !bytes.Equal(b, song) {
		t.Error("g1 played:", len(b))
	}
	if !waitPins(t, base, func(p map[string]pinState) bool {
		return p["g1"].State == "done" && p["g2"].State == "done" && p["g3"].State == "done"
	}) {
		t.Fatal("not all done")
	}
	mu.Lock()
	if most != 2 || asked["g1"] != 1 || asked["c1"] != 0 {
		t.Errorf("at most %d at a time, g1 asked %d times, c1 %d", most, asked["g1"], asked["c1"])
	}
	mu.Unlock()
	if _, size := pinsOf(t, base); size != 4*14000+1 {
		t.Error("bytes:", size)
	}
	if b, _ := os.ReadFile(filepath.Join(pinned, "g3")); !bytes.Equal(b, song) {
		t.Error("g3:", len(b))
	}
	if exists(filepath.Join(songs, "g1")) {
		t.Error("the pinned song also cached")
	}
}

// A pinned song plays from the pins first, with the server gone too; the cache never
// trims them.
func TestPinPlayed(t *testing.T) {
	navidrome := flaky(nil)
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	navidrome.Close()
	os.WriteFile(filepath.Join(dir, "pinned", "p1"), []byte("pinned"), 0o644)
	os.WriteFile(filepath.Join(dir, "songs", "p1"), []byte("cached"), 0o644)
	if code, b := fetchSong(t, stream("p1"), ""); code != http.StatusOK || string(b) != "pinned" {
		t.Errorf("%d %q", code, b)
	}
	res, err := http.Get(strings.Replace(stream("p1"), "/?u=", "/cache?clear=songs&limit=0.000001&u=", 1))
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if string(b) != `{"songs":0,"covers":0,"pins":6}` || !exists(filepath.Join(dir, "pinned", "p1")) {
		t.Error("pins trimmed:", string(b))
	}
}

// Navidrome's error, or no room: the pin shows its error, and is tried again when asked.
// Unpinned, its files go and its downloads stop, also the ones waiting.
func TestPinFailedAndUnpinned(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("id") {
		case "nf":
			http.NotFound(w, r)
			return
		case "w1", "w2", "w3":
			<-r.Context().Done() // never comes
			return
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	base := relayBase(stream)
	pinned := filepath.Join(dir, "pinned")
	s := func(id string) string { return navidrome.URL + "/rest/stream?id=" + id }

	postTo(t, base+"pin", s("nf"))
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["nf"].State == "error" }) {
		t.Fatal("no error")
	}
	os.Chmod(pinned, 0o500)
	postTo(t, base+"pin", s("nf")+"\n"+s("ok")) // asked again; no room now
	if !waitPins(t, base, func(p map[string]pinState) bool {
		return p["nf"] == pinState{0, -1, "error"} && p["ok"].State == "error"
	}) {
		t.Fatal("no room, no error")
	}
	os.Chmod(pinned, 0o755)
	postTo(t, base+"pin", s("ok"))
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["ok"].State == "done" }) {
		t.Fatal("ok not pinned once there is room")
	}

	postTo(t, base+"pin", s("w1")+"\n"+s("w2")+"\n"+s("w3"))
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["w3"].State == "queued" }) {
		t.Fatal("w3 not queued")
	}
	if res, err := http.Get(base + "unpin?all=1"); err != nil || res.StatusCode != http.StatusMethodNotAllowed {
		t.Fatal("a GET unpins:", res, err)
	}
	if code := postTo(t, base+"unpin", "ok\nw1\nw3\nnf\n../x"); code != http.StatusOK {
		t.Error("unpin:", code)
	}
	p, size := pinsOf(t, base)
	if len(p) != 1 || p["w2"].State != "loading" || size != 0 || exists(filepath.Join(pinned, "ok")) {
		t.Error("unpinned:", p, size)
	}
	os.WriteFile(filepath.Join(dir, "x"), nil, 0o644) // "../x": not a pin, kept
	postTo(t, base+"unpin", "../x")
	if !exists(filepath.Join(dir, "x")) {
		t.Error("a file out of the pins removed")
	}
	postTo(t, base+"pin", s("ok")+"\n"+s("w3"))
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["ok"].State == "done" }) {
		t.Fatal("ok not pinned again")
	}
	postTo(t, base+"unpin?all=1", "")
	if p, size := pinsOf(t, base); len(p) != 0 || size != 0 {
		t.Error("all unpinned:", p, size)
	}
	for range 100 {
		if g, _ := filepath.Glob(filepath.Join(pinned, "*")); len(g) == 0 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if g, _ := filepath.Glob(filepath.Join(pinned, ".part-*")); len(g) != 0 {
		t.Error("parts kept:", g)
	}
}

// A song pinned as it plays is downloaded once: done, it goes to the pins; skipped, the
// pins' lane takes it up; unpinned, it stays a song in the cache; no room, its error shows.
func TestPinWhilePlayed(t *testing.T) {
	song := bytes.Repeat([]byte("fLaC0123456789"), 1000)
	gates := map[string]chan struct{}{"g": make(chan struct{}), "u": make(chan struct{}), "r": make(chan struct{})}
	var mu sync.Mutex
	asked := map[string]int{}
	navidrome := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id := r.URL.Query().Get("id")
		mu.Lock()
		asked[id]++
		n := asked[id]
		mu.Unlock()
		if id == "h" && n == 1 {
			<-r.Context().Done() // skipped before it comes
			return
		}
		if g := gates[id]; g != nil {
			<-g
		}
		http.ServeContent(w, r, "song.flac", time.Time{}, bytes.NewReader(song))
	}))
	defer navidrome.Close()
	dir := t.TempDir()
	stream := listen(t, navidrome, dir)
	base := relayBase(stream)
	pinned, songs := filepath.Join(dir, "pinned"), filepath.Join(dir, "songs")
	s := func(id string) string { return navidrome.URL + "/rest/stream?id=" + id }
	times := func(id string) int {
		mu.Lock()
		defer mu.Unlock()
		return asked[id]
	}
	// Played, and asked of Navidrome; then pinned.
	play := func(ctx context.Context, id string) chan []byte {
		got := make(chan []byte, 1)
		go func() { _, b := fetchSongCtx(ctx, stream(id), ""); got <- b }()
		for range 300 {
			if times(id) > 0 {
				break
			}
			time.Sleep(10 * time.Millisecond)
		}
		postTo(t, base+"pin", s(id))
		if !waitPins(t, base, func(p map[string]pinState) bool { return p[id].State == "loading" }) {
			t.Fatal(id, "not loading")
		}
		return got
	}

	got := play(context.Background(), "g")
	close(gates["g"])
	if b := <-got; !bytes.Equal(b, song) {
		t.Error("g played:", len(b))
	}
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["g"].State == "done" }) {
		t.Fatal("g not pinned")
	}
	if times("g") != 1 || exists(filepath.Join(songs, "g")) || !exists(filepath.Join(pinned, "g")) {
		t.Error("g asked", times("g"), "times, or not moved to the pins")
	}

	ctx, stop := context.WithCancel(context.Background())
	got = play(ctx, "h")
	stop() // its player gone
	<-got
	fetchSong(t, stream("s9"), "") // h skipped
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["h"].State == "done" }) {
		t.Fatal("h not pinned once skipped")
	}
	if times("h") != 2 {
		t.Error("h asked", times("h"), "times")
	}

	got = play(context.Background(), "u")
	postTo(t, base+"unpin", "u")
	if p, _ := pinsOf(t, base); p["u"].State != "" {
		t.Error("u still pinned:", p["u"])
	}
	close(gates["u"])
	if b := <-got; !bytes.Equal(b, song) {
		t.Error("u stopped by its unpin:", len(b))
	}
	if !waitFor(filepath.Join(songs, "u"), true) || exists(filepath.Join(pinned, "u")) {
		t.Error("u not a song in the cache")
	}

	play(context.Background(), "r")
	os.Chmod(pinned, 0o500) // no room
	defer os.Chmod(pinned, 0o755)
	close(gates["r"])
	if !waitPins(t, base, func(p map[string]pinState) bool { return p["r"].State == "error" }) {
		t.Error("r: no error")
	}
}
