package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"

	"github.com/godbus/dbus/v5"
)

// The settings change it. Covers have no limit: a whole library's take a few MB.
const songCacheLimit = 2 << 30

type store struct {
	dir   string
	off   atomic.Bool
	limit atomic.Int64
}

func newStore(dir string, limit int64) *store {
	_ = os.MkdirAll(dir, 0o755)
	parts, _ := filepath.Glob(filepath.Join(dir, ".part-*")) // the last run's, cut short
	for _, p := range parts {
		_ = os.Remove(p)
	}
	s := &store{dir: dir}
	s.limit.Store(limit)
	return s
}

// Only the song playing (now) and the next (want) download: a song skipped stops costing data.
// Pinned songs download in a lane of their own, which a song played stops not.
type relay struct {
	songs, covers        *store
	pinned               *store // never trimmed: the user's, kept for offline
	client               *http.Client
	fetching             atomic.Bool
	loader               *http.Client // no time limit: a song takes long
	mu                   sync.Mutex
	loads                map[string]*download // by song id
	now, want, after     string               // the song playing; the one asked ahead, and the one it follows
	next                 *url.URL             // want, to download once the song playing is there
	pinq                 []*url.URL           // pins waiting their turn (in memory only)
	pins                 map[string]*download // pins downloading, 2 at most, and failed ones until asked again
	stall, retry, giveUp time.Duration
	metered              func() bool
	sign                 *signer
}

// signer adds the account (u, t, s) to the requests for its server only: QML's URLs, the
// log and MPRIS's cover never hold the token, and no other host gets it.
type signer struct {
	next http.RoundTripper
	mu   sync.Mutex
	base *url.URL
	auth url.Values
}

func (s *signer) set(base *url.URL, auth url.Values) {
	s.mu.Lock()
	s.base, s.auth = base, auth
	s.mu.Unlock()
}

func (s *signer) RoundTrip(r *http.Request) (*http.Response, error) {
	s.mu.Lock()
	base, auth := s.base, s.auth
	s.mu.Unlock()
	if base != nil && r.URL.Scheme == base.Scheme && r.URL.Host == base.Host && strings.HasPrefix(r.URL.Path, base.Path+"/rest/") {
		r = r.Clone(r.Context())
		q := r.URL.Query()
		for k, v := range auth {
			q[k] = v
		}
		r.URL.RawQuery = q.Encode()
	}
	return s.next.RoundTrip(r)
}

func isCover(u *url.URL) bool { return strings.HasSuffix(u.Path, "/rest/getCoverArt") }

// Plain http on 127.0.0.1: Sailfish's FFmpeg has no https. Also the song and cover cache.
// QML asks prefix + escaped URL; prefix + "cache" | "prefetch" | "ahead?after=<id>&u=" | "network"
// | "pin" | "unpin" | "pins" | "auth". Pinned songs go in pins, out of the cache (dir).
// The prefix holds a key drawn for this run: other users and programs can't use the relay.
// The URLs carry no account: POST auth gives it, and the relay signs (signer).
func streamProxy(rt http.RoundTripper, dir, pins string) (prefix string, err error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return "", err
	}
	if rt == nil {
		rt = http.DefaultTransport
	}
	sign := &signer{next: rt}
	key := "/" + rand.Text()
	cache := &relay{
		songs:  newStore(filepath.Join(dir, "songs"), songCacheLimit),
		covers: newStore(filepath.Join(dir, "covers"), math.MaxInt64),
		pinned: newStore(pins, math.MaxInt64),
		client: &http.Client{Transport: sign, Timeout: time.Minute},
		loader: &http.Client{Transport: sign},
		loads:  map[string]*download{},
		pins:   map[string]*download{},
		stall:  stallAfter, retry: retryAfter, giveUp: giveUpAfter,
		metered: onMeter,
		sign:    sign,
	}
	relayed = cache
	loud.open(filepath.Join(dir, "loudness"), cache.songs.dir, cache.pinned.dir)
	target := func(r *http.Request) *url.URL { return relayable(r.URL.Query().Get("u")) }
	proxy := &httputil.ReverseProxy{Transport: sign, Rewrite: func(r *httputil.ProxyRequest) {
		r.Out.URL = target(r.In)
		r.Out.Host = ""
	}, ModifyResponse: func(res *http.Response) error {
		if isCover(res.Request.URL) { // a song comes here only as Navidrome's error
			cache.covers.save(res)
		}
		return nil
	}}
	serve := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rest, ok := strings.CutPrefix(r.URL.Path, key)
		if !ok {
			http.NotFound(w, r)
			return
		}
		r.URL.Path = rest
		if cache.answer(w, r) {
			return
		}
		u := target(r)
		switch {
		case u == nil:
			http.Error(w, "not a stream", http.StatusBadRequest)
		case r.URL.Path == "/ahead":
			cache.ahead(u, r.URL.Query().Get("after"))
			w.WriteHeader(http.StatusAccepted)
		case isCover(u):
			if !cache.covers.serve(w, r, cacheKey(u)) {
				proxy.ServeHTTP(w, r)
			}
		default:
			cache.song(w, r, u, proxy)
		}
	})
	go func() { _ = http.Serve(ln, serve) }() // stops only with the program
	return "http://" + ln.Addr().String() + key + "/?u=", nil
}

func (c *relay) answer(w http.ResponseWriter, r *http.Request) bool {
	switch r.URL.Path {
	case "/cache":
		c.control(w, r)
	case "/prefetch":
		c.prefetch(w, r)
	case "/network":
		_, _ = fmt.Fprintf(w, `{"metered":%t}`, c.metered())
	case "/pin":
		c.pin(w, r)
	case "/unpin":
		c.unpin(w, r)
	case "/pins":
		c.listPins(w)
	case "/auth":
		c.auth(w, r)
	default:
		return false
	}
	return true
}

func relayable(s string) *url.URL {
	u, err := url.Parse(s)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") {
		return nil
	}
	if strings.HasSuffix(u.Path, "/rest/stream") || isCover(u) {
		return u
	}
	return nil
}

// asked is the Subsonic URL in one through the relay, or nil.
func asked(s string) *url.URL {
	a, err := url.Parse(s)
	if err != nil {
		return nil
	}
	return relayable(a.Query().Get("u"))
}

// The relay, for MPRIS's cover as a file.
var relayed *relay

// coverFile is the cache's file for a cover URL through the relay, and the cover's own URL;
// "" when art is no such URL.
func coverFile(art string) (string, string) {
	u := asked(art)
	if relayed == nil || u == nil || !isCover(u) || cacheKey(u) == "" {
		return "", ""
	}
	return filepath.Join(relayed.covers.dir, cacheKey(u)), u.String()
}

// coverFileURL is the cover as the relay's cached file, a file URL (fetched first when
// not there yet): Silica's app wallpaper (background.image) reads only files. "" when art
// is no cover through the relay, or Navidrome did not send it.
func coverFileURL(art string) string {
	p, u := coverFile(art)
	if p == "" {
		return ""
	}
	if !exists(p) {
		relayed.fetch(u)
	}
	if !exists(p) {
		return ""
	}
	return fileURL(p)
}

func exists(p string) bool { _, err := os.Stat(p); return err == nil }

func fileURL(p string) string { return (&url.URL{Scheme: "file", Path: p}).String() }

// A Subsonic URL holds the token: keep it out of the log.
func noURL(err error) error {
	if e := errors.Unwrap(err); e != nil {
		return e
	}
	return err
}

// Body: a getCoverArt URL a line. One list at a time: one sent meanwhile is dropped.
func (c *relay) prefetch(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	if c.fetching.CompareAndSwap(false, true) {
		go func() {
			defer c.fetching.Store(false)
			list, n := strings.Fields(string(body)), 0
			log.Printf("covers ahead: %d albums", len(list))
			for _, s := range list {
				n += c.fetch(s)
			}
			log.Printf("covers ahead: %d fetched, the others were there", n)
		}()
	}
	w.WriteHeader(http.StatusAccepted)
}

// 1 when Navidrome answered, for the log's count.
func (c *relay) fetch(s string) int {
	u := relayable(s)
	if u == nil || !isCover(u) {
		return 0
	}
	if _, err := os.Stat(filepath.Join(c.covers.dir, cacheKey(u))); err == nil {
		return 0 // there (or no plain key: dir itself)
	}
	res, err := c.client.Get(s)
	if err != nil {
		log.Println("covers ahead:", noURL(err))
		return 0
	}
	c.covers.save(res)
	_, _ = io.Copy(io.Discard, res.Body)
	_ = res.Body.Close()
	return 1
}

// All optional: on=1|0 and limit=<GB> (songs), clear=songs|covers. Answers the bytes held,
// the pins' too (never cleared here).
func (c *relay) control(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if on := q.Get("on"); on != "" {
		c.songs.off.Store(on == "0")
	}
	if gb, err := strconv.ParseFloat(q.Get("limit"), 64); err == nil && gb > 0 && gb < 1<<20 { // no Inf, no overflow
		c.songs.limit.Store(int64(gb * (1 << 30)))
	}
	switch q.Get("clear") {
	case "songs":
		trim(c.songs.dir, 0, 0)
	case "covers":
		trim(c.covers.dir, 0, 0)
	}
	_, pins := held(c.pinned.dir)
	_, _ = fmt.Fprintf(w, `{"songs":%d,"covers":%d,"pins":%d}`, c.songs.fit(), c.covers.fit(), pins)
}

// The files in dir by name, and their bytes; not the parts being downloaded.
func held(dir string) (map[string]int64, int64) {
	entries, _ := os.ReadDir(dir)
	files, size := map[string]int64{}, int64(0)
	for _, e := range entries {
		if i, err := e.Info(); err == nil && !strings.HasPrefix(e.Name(), ".part-") {
			files[e.Name()] = i.Size()
			size += i.Size()
		}
	}
	return files, size
}

// Off (the songs' switch): only the song playing and the next stay.
func (c *store) fit() int64 {
	if c.off.Load() {
		return trim(c.dir, 0, 2)
	}
	return trim(c.dir, c.limit.Load(), 0)
}

// Not Navidrome's placeholder (a WebP vinyl, sent when it fails to get the art, at times
// for one size only): kept, it hid the art for good. Nor its errors (JSON or XML, a 200).
func (c *store) save(res *http.Response) {
	if placeholder(res) {
		return
	}
	if ct := res.Header.Get("Content-Type"); strings.Contains(ct, "json") || strings.Contains(ct, "xml") {
		return
	}
	if id, total := cacheKey(res.Request.URL), whole(res); id != "" && total != 0 {
		_ = os.MkdirAll(c.dir, 0o755) // cleared meanwhile (Settings › Apps › Ryūgin)
		if f, err := os.CreateTemp(c.dir, ".part-*"); err == nil {
			res.Body = &caching{ReadCloser: res.Body, f: f, total: total, path: filepath.Join(c.dir, id)}
		}
	}
}

// WebP: "RIFF", size, "WEBP". Peeked, so the bytes stay in the body.
func placeholder(res *http.Response) bool {
	b := bufio.NewReader(res.Body)
	res.Body = struct {
		io.Reader
		io.Closer
	}{b, res.Body}
	head, _ := b.Peek(12)
	return len(head) == 12 && string(head[:4]) == "RIFF" && string(head[8:]) == "WEBP"
}

func (c *store) serve(w http.ResponseWriter, r *http.Request, id string) bool {
	if id == "" {
		return false
	}
	p := filepath.Join(c.dir, id)
	f, err := os.Open(p)
	if err != nil {
		return false
	}
	defer func() { _ = f.Close() }()
	now := time.Now()
	_ = os.Chtimes(p, now, now) // just played: kept longest
	http.ServeContent(w, r, "", time.Time{}, f)
	return true
}

// "" when not a plain file name. A disc's cover ("dc-<album>:<disc>") keeps its ":" as "_".
func cacheKey(u *url.URL) string {
	q := u.Query()
	id, size := q.Get("id"), q.Get("size")
	cover := isCover(u)
	if cover {
		id = strings.ReplaceAll(id, ":", "_")
	}
	if id == "" || !plain(id) || !plain(size) {
		return ""
	}
	if cover {
		return "cover." + size + "." + id // a dot: no song id has one
	}
	return id
}

func plain(s string) bool {
	for _, c := range s {
		if c != '-' && c != '_' && !unicode.IsLetter(c) && !unicode.IsDigit(c) {
			return false
		}
	}
	return true
}

// -1: a 200 of unknown size (chunked).
func whole(res *http.Response) int64 {
	if res.StatusCode == http.StatusOK {
		return res.ContentLength
	}
	return 0
}

// Kept only when read whole. No fit for covers: it would read the whole folder each time.
type caching struct {
	io.ReadCloser
	f        *os.File
	n, total int64
	end, bad bool // read to the end; a write failed
	path     string
}

func (c *caching) Read(p []byte) (int, error) {
	n, err := c.ReadCloser.Read(p)
	w, _ := c.f.Write(p[:n])
	c.n += int64(w)
	c.bad = c.bad || w < n
	c.end = c.end || err == io.EOF
	return n, err
}

func (c *caching) Close() error {
	err := c.ReadCloser.Close()
	_ = c.f.Close()
	if !c.end || c.bad || (c.total > 0 && c.n != c.total) || os.Rename(c.f.Name(), c.path) != nil {
		_ = os.Remove(c.f.Name())
	}
	return err
}

// Oldest used first; the keep newest stay, and the songs being downloaded.
func trim(dir string, limit int64, keep int) int64 {
	entries, _ := os.ReadDir(dir)
	var files []os.FileInfo
	var size int64
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), ".part-") {
			continue
		}
		if i, err := e.Info(); err == nil {
			files = append(files, i)
			size += i.Size()
		}
	}
	slices.SortFunc(files, func(a, b os.FileInfo) int { return a.ModTime().Compare(b.ModTime()) })
	for _, i := range files[:max(0, len(files)-keep)] {
		if size <= limit {
			break
		}
		if os.Remove(filepath.Join(dir, i.Name())) == nil {
			size -= i.Size()
		}
	}
	return size
}

// A song downloads as fast as it can: Wi-Fi lost on the way out does not stop it.
var (
	stallAfter  = 15 * time.Second
	retryAfter  = 2 * time.Second
	giveUpAfter = 90 * time.Second
)

// No retry: Navidrome's error, or no room here.
var errBad = errors.New("not a song")

// relay.mu guards it. The player reads it as it fills; a seek further on waits.
type download struct {
	file     string // the part as it fills, then the song in the store
	to       *store // that store: the songs' or the pins'
	n, total int64  // bytes there; the size (-1: unknown)
	kind     string
	ready    bool // Navidrome answered: total and kind known
	done     bool // every byte there, or failed
	failed   bool
	pin      *url.URL      // a song's download pinned meanwhile: its URL, should it stop
	wake     chan struct{} // closed at each change
	cancel   context.CancelFunc
}

func (d *download) changed() {
	close(d.wake)
	d.wake = make(chan struct{})
}

// From the pins, the store, else as it downloads, else (no id, Navidrome's error, no room) proxied.
func (c *relay) song(w http.ResponseWriter, r *http.Request, u *url.URL, proxy http.Handler) {
	id := cacheKey(u)
	if id == "" {
		proxy.ServeHTTP(w, r)
		return
	}
	c.play(id)
	if !c.pinned.serve(w, r, id) && !c.songs.serve(w, r, id) && !c.send(w, r, c.start(u, id)) {
		proxy.ServeHTTP(w, r)
	}
}

// A new song stops the other downloads, but the one asked ahead to follow it (at times
// asked before the player asks for it).
func (c *relay) play(id string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if id == c.now {
		return
	}
	c.now = id
	if id == c.want || id != c.after {
		c.want, c.after, c.next = "", "", nil
	}
	c.keep()
}

// relay.mu held. Stops every download but now and want; not the pins' (a lane apart): a
// song pinned as it downloaded waits there.
func (c *relay) keep() {
	for id, d := range c.loads {
		if id != c.now && id != c.want {
			d.cancel()
			delete(c.loads, id) // gone now: a start or ahead of it begins anew (finish checks)
			if c.pins[id] == d {
				delete(c.pins, id)
				c.pinq = append(c.pinq, d.pin)
			}
		}
	}
	c.pinNext()
}

// nil: no room for it.
func (c *relay) start(u *url.URL, id string) *download {
	c.mu.Lock()
	defer c.mu.Unlock()
	if d := c.loads[id]; d != nil {
		return d
	}
	if d := c.pinning(id); d != nil { // played as it is pinned: one download
		return d
	}
	return c.begin(c.songs, u, id)
}

// relay.mu held. Into the store to, listed in its lane.
func (c *relay) begin(to *store, u *url.URL, id string) *download {
	_ = os.MkdirAll(to.dir, 0o755)
	f, err := os.CreateTemp(to.dir, ".part-*")
	if err != nil {
		return nil
	}
	ctx, cancel := context.WithCancel(context.Background())
	d := &download{file: f.Name(), to: to, total: -1, wake: make(chan struct{}), cancel: cancel}
	c.lane(to)[id] = d
	go c.load(ctx, d, f, u, id)
	return d
}

// relay.mu held. The downloads into the store to.
func (c *relay) lane(to *store) map[string]*download {
	if to == c.pinned {
		return c.pins
	}
	return c.loads
}

// relay.mu held. The pin of id downloading, or nil.
func (c *relay) pinning(id string) *download {
	if d := c.pins[id]; d != nil && !d.failed {
		return d
	}
	return nil
}

// relay.mu held. On the disk, or on its way.
func (c *relay) has(id string) bool {
	return exists(filepath.Join(c.songs.dir, id)) || exists(filepath.Join(c.pinned.dir, id)) ||
		c.loads[id] != nil || c.pinning(id) != nil
}

// Downloaded once the others are done, unless the store has it.
func (c *relay) ahead(u *url.URL, after string) {
	id := cacheKey(u)
	if id == "" || isCover(u) {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.want, c.after, c.next = id, after, nil
	c.keep()
	if c.has(id) {
		return
	}
	if len(c.loads) > 0 {
		c.next = u
		return
	}
	c.begin(c.songs, u, id)
}

func (c *relay) load(ctx context.Context, d *download, f *os.File, u *url.URL, id string) {
	last := time.Now()
	err := c.pull(ctx, d, f, u, &last)
	for again(ctx, err, last, c.giveUp) {
		log.Println("song: taken up again:", err)
		select {
		case <-ctx.Done():
		case <-time.After(c.retry):
		}
		err = c.pull(ctx, d, f, u, &last)
	}
	_ = f.Close()
	if err != nil && ctx.Err() == nil {
		log.Println("song: failed:", err)
	}
	c.finish(d, id, err == nil)
}

func again(ctx context.Context, err error, last time.Time, giveUp time.Duration) bool {
	return err != nil && !errors.Is(err, errBad) && ctx.Err() == nil && time.Since(last) <= giveUp
}

func (c *relay) pull(ctx context.Context, d *download, f *os.File, u *url.URL, last *time.Time) error {
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	watch := time.AfterFunc(c.stall, stop) // silent too long: dead (Wi-Fi gone)
	defer watch.Stop()
	from := d.n // only this goroutine changes it
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, u.String(), nil)
	if from > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", from))
	}
	res, err := c.loader.Do(req)
	if err != nil {
		return noURL(err)
	}
	defer func() { _ = res.Body.Close() }()
	res.Body = &alive{ReadCloser: res.Body, watch: watch, stall: c.stall, last: last}
	if err := c.answered(d, res, from); err != nil {
		return err
	}
	return c.copyIn(d, f, res.Body)
}

// Each byte read resets the stall watch, also the bytes skipped when taken up from the start.
type alive struct {
	io.ReadCloser
	watch *time.Timer
	stall time.Duration
	last  *time.Time
}

func (a *alive) Read(p []byte) (int, error) {
	n, err := a.ReadCloser.Read(p)
	if n > 0 {
		*a.last = time.Now()
		a.watch.Reset(a.stall)
	}
	return n, err
}

func (c *relay) copyIn(d *download, f *os.File, body io.Reader) error {
	buf := make([]byte, 64<<10)
	for {
		k, err := body.Read(buf)
		if k > 0 {
			if _, err := f.Write(buf[:k]); err != nil {
				return errBad // no room
			}
			c.mu.Lock()
			d.n += int64(k)
			d.changed()
			c.mu.Unlock()
		}
		if err == io.EOF && d.total >= 0 && d.n != d.total {
			return io.ErrUnexpectedEOF
		}
		if err != nil {
			return ignore(err, io.EOF)
		}
	}
}

func ignore(err, ok error) error {
	if errors.Is(err, ok) {
		return nil
	}
	return err
}

// The first answer gives size and type; a later one without Range is read up to from.
func (c *relay) answered(d *download, res *http.Response, from int64) error {
	ct := res.Header.Get("Content-Type")
	switch {
	case from == 0 && (res.StatusCode != http.StatusOK || strings.Contains(ct, "json") || strings.Contains(ct, "xml")):
		return errBad // Navidrome's error: the player gets it (proxy)
	case from == 0:
		c.mu.Lock()
		d.total, d.kind, d.ready = res.ContentLength, ct, true
		d.changed()
		c.mu.Unlock()
	case res.StatusCode == http.StatusPartialContent && strings.HasPrefix(res.Header.Get("Content-Range"), fmt.Sprintf("bytes %d-", from)):
	case res.StatusCode == http.StatusOK: // no Range: from the start again
		_, err := io.CopyN(io.Discard, res.Body, from)
		return err
	default:
		return fmt.Errorf("answer: %s", res.Status)
	}
	return nil
}

// A pin unpinned meanwhile is not kept; a song stopped by keep is. A song pinned as it
// downloaded goes to the pins (failed: its error shown).
func (c *relay) finish(d *download, id string, ok bool) {
	c.mu.Lock()
	mine, adopted := c.release(d, id)
	to := d.to
	if adopted {
		to = c.pinned
	}
	kept := ok && (mine || d.to == c.songs)
	if p := filepath.Join(to.dir, id); kept && os.Rename(d.file, p) == nil {
		d.file = p
	} else {
		_ = os.Remove(d.file)
		d.failed = true
	}
	d.done = true
	d.changed()
	c.then(d, id, mine && d.to == c.pinned || adopted)
	c.mu.Unlock()
	if ok && d.to == c.songs {
		c.songs.fit()
	}
	loud.look()
}

// relay.mu held. d out of its lane (mine: it was there), and out of the pins when a song's
// download was pinned meanwhile (adopted).
func (c *relay) release(d *download, id string) (mine, adopted bool) {
	loads := c.lane(d.to)
	if mine = loads[id] == d; mine {
		delete(loads, id)
	}
	if adopted = d.to == c.songs && c.pins[id] == d; adopted {
		delete(c.pins, id)
	}
	return mine, adopted
}

// relay.mu held. After a download (pin: still pinned): the next pin, or the song asked ahead.
func (c *relay) then(d *download, id string, pin bool) {
	if pin && d.failed {
		c.pins[id] = d // its error shown, until asked again
	}
	c.pinNext()
	if u := c.next; u != nil && d.to == c.songs && len(c.loads) == 0 {
		c.next = nil
		c.begin(c.songs, u, cacheKey(u))
	}
}

// POST, a form: url (the server), u, t and s, kept in memory only. Requests to that server
// get them; to another, nothing.
func (c *relay) auth(w http.ResponseWriter, r *http.Request) {
	if !posted(w, r) {
		return
	}
	_ = r.ParseForm()
	base, _ := url.Parse(r.PostForm.Get("url"))
	c.sign.set(base, url.Values{"u": {r.PostForm.Get("u")}, "t": {r.PostForm.Get("t")}, "s": {r.PostForm.Get("s")}})
	w.WriteHeader(http.StatusAccepted)
}

// A link (a GET) changes nothing.
func posted(w http.ResponseWriter, r *http.Request) bool {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return false
	}
	return true
}

// Body: a stream URL a line, kept in memory only. The songs not pinned yet
// wait their turn.
func (c *relay) pin(w http.ResponseWriter, r *http.Request) {
	if !posted(w, r) {
		return
	}
	body, _ := io.ReadAll(r.Body)
	c.mu.Lock()
	for _, s := range strings.Fields(string(body)) {
		if u := relayable(s); u != nil && !isCover(u) && cacheKey(u) != "" {
			c.queue(u, cacheKey(u))
		}
	}
	c.pinNext()
	c.mu.Unlock()
	w.WriteHeader(http.StatusAccepted)
}

// relay.mu held. A song in the cache moves to the pins, and one downloading (playing) goes
// there once done: nothing downloaded twice.
func (c *relay) queue(u *url.URL, id string) {
	p := filepath.Join(c.pinned.dir, id)
	if exists(p) || c.pinning(id) != nil || slices.ContainsFunc(c.pinq, same(id)) {
		return
	}
	delete(c.pins, id) // failed: once more
	if os.Rename(filepath.Join(c.songs.dir, id), p) == nil {
		return
	}
	if d := c.loads[id]; d != nil {
		d.pin = u
		c.pins[id] = d
		return
	}
	c.pinq = append(c.pinq, u)
}

func same(id string) func(*url.URL) bool {
	return func(u *url.URL) bool { return cacheKey(u) == id }
}

// relay.mu held. 2 pins download at a time.
func (c *relay) pinNext() {
	for len(c.pinq) > 0 && c.pinsLoading() < 2 {
		u := c.pinq[0]
		c.pinq = c.pinq[1:]
		if id := cacheKey(u); c.begin(c.pinned, u, id) == nil { // no room
			c.pins[id] = &download{total: -1, done: true, failed: true}
		}
	}
}

// relay.mu held.
func (c *relay) pinsLoading() int {
	n := 0
	for _, d := range c.pins {
		if !d.done {
			n++
		}
	}
	return n
}

// Body: a song id a line; all=1: every pin. Their files go, and their downloads stop.
func (c *relay) unpin(w http.ResponseWriter, r *http.Request) {
	if !posted(w, r) {
		return
	}
	body, _ := io.ReadAll(r.Body)
	c.mu.Lock()
	defer c.mu.Unlock()
	if r.URL.Query().Get("all") == "1" {
		for id := range c.pins {
			c.drop(id)
		}
		c.pinq = nil
		trim(c.pinned.dir, 0, 0)
	}
	for _, id := range strings.Fields(string(body)) {
		c.drop(id)
	}
}

// relay.mu held.
func (c *relay) drop(id string) {
	if !plain(id) { // not a file name: "..", "a/b"
		return
	}
	if d := c.pins[id]; d != nil {
		if !d.done && d.to == c.pinned { // a failed one is stopped already; a song plays on
			d.cancel()
		}
		delete(c.pins, id)
	}
	c.pinq = slices.DeleteFunc(c.pinq, same(id))
	_ = os.Remove(filepath.Join(c.pinned.dir, id))
}

type pinState struct {
	Done  int64  `json:"done"`
	Total int64  `json:"total"` // -1: not known yet
	State string `json:"state"` // queued, loading, done, error
}

// Read only, and cheap: the pins' folder and lane.
func (c *relay) listPins(w http.ResponseWriter) {
	files, size := held(c.pinned.dir)
	songs := map[string]pinState{}
	for id, n := range files {
		songs[id] = pinState{n, n, "done"}
	}
	c.mu.Lock()
	for _, u := range c.pinq {
		songs[cacheKey(u)] = pinState{0, -1, "queued"}
	}
	for id, d := range c.pins {
		st := "loading"
		if d.failed {
			st = "error"
		}
		songs[id] = pinState{d.n, d.total, st}
	}
	c.mu.Unlock()
	_ = json.NewEncoder(w).Encode(map[string]any{"songs": songs, "bytes": size})
}

// false: d is nil or failed before Navidrome answered; the proxy then asks, so Navidrome's
// error reaches the player.
func (c *relay) send(w http.ResponseWriter, r *http.Request, d *download) bool {
	if d == nil {
		return false
	}
	if _, ok := c.until(d, r, -1); !ok {
		return true // the player is gone
	}
	c.mu.Lock()
	f, err := os.Open(d.file)
	total, kind, ready := d.total, d.kind, d.ready
	c.mu.Unlock()
	if !ready || err != nil {
		return false
	}
	defer func() { _ = f.Close() }()
	w.Header().Set("Content-Type", kind)
	from, to := part(w, r, total)
	c.copyOut(w, r, d, f, from, to)
	return true
}

// [from, to), to -1: to the end.
func (c *relay) copyOut(w http.ResponseWriter, r *http.Request, d *download, f *os.File, from, to int64) {
	buf := make([]byte, 64<<10)
	for to < 0 || from < to {
		n, ok := c.until(d, r, from)
		if !ok || from >= n {
			return // the player is gone; or failed, or the end (size unknown)
		}
		if to >= 0 {
			n = min(n, to)
		}
		k, err := f.ReadAt(buf[:min(int64(len(buf)), n-from)], from)
		if _, werr := w.Write(buf[:k]); werr != nil || ignore(err, io.EOF) != nil {
			return
		}
		from += int64(k)
		_ = http.NewResponseController(w).Flush()
	}
}

// from -1: waits for Navidrome's answer. false: r is gone.
func (c *relay) until(d *download, r *http.Request, from int64) (int64, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for !d.done && (from < 0 && !d.ready || from >= 0 && d.n <= from) {
		ch := d.wake
		c.mu.Unlock()
		select {
		case <-ch:
		case <-r.Context().Done():
			c.mu.Lock()
			return 0, false
		}
		c.mu.Lock()
	}
	return d.n, true
}

// [from, to), to -1: the end of a song of unknown size.
func part(w http.ResponseWriter, r *http.Request, total int64) (from, to int64) {
	if total < 0 {
		return 0, -1
	}
	h := w.Header()
	h.Set("Accept-Ranges", "bytes")
	end := int64(-1)
	_, err := fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-%d", &from, &end)
	to = total
	if from < 0 || (from >= total && total > 0) {
		from = 0
	} else if err == nil && end >= from && end < total {
		to = end + 1
	}
	h.Set("Content-Length", strconv.FormatInt(to-from, 10))
	if r.Header.Get("Range") != "" {
		h.Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", from, to-1, total))
		w.WriteHeader(http.StatusPartialContent)
	}
	return from, to
}

var onMeter = func() bool {
	conn, err := dbus.SystemBus()
	return err == nil && metered(conn)
}

// Sailfish: connman's first connected service (the one in use) is cellular. Elsewhere:
// NetworkManager's Metered says yes or guess-yes.
func metered(conn *dbus.Conn) bool {
	var services []struct {
		Path  dbus.ObjectPath
		Props map[string]dbus.Variant
	}
	if conn.Object("net.connman", "/").Call("net.connman.Manager.GetServices", 0).Store(&services) == nil {
		for _, s := range services {
			if st, _ := s.Props["State"].Value().(string); st == "ready" || st == "online" {
				kind, _ := s.Props["Type"].Value().(string)
				return kind == "cellular"
			}
		}
		return false
	}
	v, err := conn.Object("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager").GetProperty("org.freedesktop.NetworkManager.Metered")
	m, _ := v.Value().(uint32)
	return err == nil && (m == 1 || m == 3) // NM_METERED_YES, NM_METERED_GUESS_YES
}
