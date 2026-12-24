import QtQuick
import QtTest
import "../../qml"

TestCase {
    name: "Api"

    function initTestCase() {
        Qt.application.organization = "ryugin-tests";
        Qt.application.domain = "tests";
    }
    Mock { id: mock }

    function init() { mock.connect(); }

    // Waits for an Api callback and returns its arguments.
    function result(start) {
        let got = null;
        start(function () { got = Array.prototype.slice.call(arguments); });
        tryVerify(function () { return got !== null; }, 5000);
        return got;
    }

    function test_url() {
        const u = Api.url("getAlbum", { id: "a b&c", none: undefined });
        verify(u.startsWith(mock.url + "/rest/getAlbum?"), u);
        verify(u.indexOf("u=u&t=t&s=s&v=1.16.1&c=ryugin&f=json") > 0, u);
        verify(u.indexOf("id=a%20b%26c") > 0, u);
        verify(u.indexOf("none") < 0, u);
    }

    // Through Go's relay, no URL holds the account (the log and MPRIS show them): the relay
    // is told it once, by POST /auth, and signs. Without a relay, the URL has it.
    function test_relay_urls_unsigned() {
        mock.calls(true);
        Api._told.key = ""; // told by an earlier test: tell again
        try {
            Api.streamProxy = mock.url + "/?u=";
            [Api.cover("c1"), Api.stream("s1")].forEach(function (u) {
                const inner = decodeURIComponent(u.slice(Api.streamProxy.length));
                verify(u.startsWith(Api.streamProxy) && inner.startsWith(mock.url + "/rest/"), u);
                verify(inner.indexOf("&t=") < 0 && inner.indexOf("u=u") < 0 && inner.indexOf("s=s") < 0, inner);
            });
            tryVerify(function () { return mock.called("auth", "t=t&s=s"); }, 5000, "the relay told the account");
            compare(mock.calls(false).filter(function (c) { return c.startsWith("auth?"); }).length, 1, "once");
        } finally {
            Api.streamProxy = "";
        }
        verify(Api.cover("c1").indexOf("u=u&t=t&s=s") > 0, "straight to Navidrome: signed");
    }

    function test_prefetch_covers() {
        mock.calls(true);
        try {
            Api.streamProxy = mock.url + "/?u=";
            Api.prefetchCovers();
            tryVerify(function () { return mock.called("prefetch", "getCoverArt"); }, 5000, "every album's cover, to Go");
            verify(mock.called("prefetch", "size=" + Api.albumCover), "at AlbumCard's size");
        } finally {
            Api.streamProxy = "";
        }
    }

    // An album hidden (1 star on Navidrome) leaves the lists, and its songs the song lists;
    // shown again, it is back. Offline, a hide is undone: Navidrome did not hear it.
    function test_hidden_albums() {
        const known = Api.known.albums;
        const url = Api.settings.url;
        try {
            Api.known.albums = JSON.stringify([{ id: "newest-1", title: "Music for Nine Postcards", artist: "Hiroshi Yoshimura", rating: 1 }]);
            compare(Object.keys(Api.hidden), ["newest-1"]);
            compare(result(function (cb) { Api.albumList("newest", 10, 0, cb); })[0].map(function (a) { return a.id; }), ["newest-0", "newest-2", "newest-3"]);
            mock.calls(true);
            Api.hide({ id: "a", title: "Green", artist: "Hiroshi Yoshimura" }, true);
            tryVerify(function () { return mock.called("setRating", "id=a&rating=1"); }, 5000);
            compare(result(function (cb) { Api.randomSongs(3, cb); })[0].length, 0, "Green's songs left out");
            compare(result(function (cb) { Api.search("x", cb); })[0].songs.length, 0);
            Api.hide({ id: "a" }, false);
            tryVerify(function () { return mock.called("setRating", "id=a&rating=0"); }, 5000);
            compare(result(function (cb) { Api.starredSongs(cb); })[0].length, 1, "back");
            compare(Object.keys(Api.hidden), ["newest-1"]);
            Api.settings.url = "http://127.0.0.1:9"; // offline: Navidrome does not hear it
            Api.hide({ id: "a" }, true);
            verify(Api.hidden.a !== undefined, "hidden at once");
            tryVerify(function () { return Api.hidden.a === undefined; }, 5000, "not heard: shown again");
        } finally {
            Api.settings.url = url;
            Api.known.albums = known;
        }
    }

    // Go's relay says whether the network costs; with no relay, it does not.
    function test_metered() {
        compare(result(function (cb) { Api.metered(cb); })[0], false);
        try {
            Api.streamProxy = mock.url + "/?u=";
            mock.meter(true);
            compare(result(function (cb) { Api.metered(cb); })[0], true);
            mock.meter(false);
            compare(result(function (cb) { Api.metered(cb); })[0], false);
            Api.streamProxy = "http://127.0.0.1:9/?u="; // no answer
            compare(result(function (cb) { Api.metered(cb); })[0], false);
            Api.streamProxy = mock.url + "/?u=";
            mock.calls(true);
            Api.ahead("s1", "s0");
            tryVerify(function () { return mock.called("ahead", "id=s1") && mock.called("ahead", "after=s0"); }, 5000);
        } finally {
            mock.meter(false);
            Api.streamProxy = "";
        }
    }

    function test_cover_and_stream() {
        compare(Api.cover("", 100), "");
        verify(Api.cover("c", 100).indexOf("getCoverArt?") > 0);
        verify(Api.cover("c", 100).indexOf("size=100") > 0);
        verify(Api.stream("s0").indexOf("stream?") > 0);
        // Streams and covers go through Go's relay (the cache; https on Sailfish OS).
        const url = Api.settings.url;
        try {
            Api.streamProxy = "http://127.0.0.1:9/?u=";
            compare(Api.stream("s0").indexOf("http://127.0.0.1:9/?u=http%3A%2F%2F127.0.0.1"), 0, "plain http too");
            Api.settings.url = "https://music.example";
            verify(Api.cover("c", 100).indexOf("http://127.0.0.1:9/?u=") === 0, "covers too");
            const s = Api.stream("s0");
            compare(s.indexOf("http://127.0.0.1:9/?u=https%3A%2F%2Fmusic.example%2Frest%2Fstream%3F"), 0, s);
        } finally {
            Api.streamProxy = "";
            Api.settings.url = url;
        }
    }

    function test_login_stores_token_not_password() {
        const r = result(function (cb) { Api.login("  " + mock.url + "/ ", " u ", "secret", cb); });
        compare(r[0], null);
        compare(Api.settings.url, mock.url);
        compare(Api.settings.user, "u");
        compare(Api.settings.salt.length, 16);
        compare(Api.settings.token, Qt.md5("secret" + Api.settings.salt));
        verify(Api.online);
    }

    function test_server_error() {
        const r = result(function (cb) { Api.get("fail", {}, cb); });
        compare(r[0], "Wrong username or password");
        compare(r[1], null);
    }

    function test_unreachable() {
        Api.settings.url = "http://127.0.0.1:1";
        const r = result(function (cb) { Api.get("ping", {}, cb); });
        verify(r[0] !== null);
        verify(!Api.online);
    }

    function test_album_shelves() {
        for (const type of ["recent", "frequent", "starred", "newest"]) {
            const l = result(function (cb) { Api.albumList(type, 20, 0, cb); })[0];
            compare(l.length, 4, type);
            compare(l[0].id, type + "-0");
            compare(l[0].title, "Green");
            compare(l[0].artist, "Hiroshi Yoshimura");
            compare(l[0].cover, "c");
            verify(mock.called("getAlbumList2", "type=" + type));
        }
    }

    function test_get_album() {
        const r = result(function (cb) { Api.getAlbum("a", cb); });
        compare(r[0].title, "Green");
        compare(r[1].length, 3);
        compare(r[1][1].title, "Creek");
        compare(r[1][1].starred, true);
        compare(r[1][0].starred, false);
        compare(r[1][2].number, 3);
        compare(r[1][0].duration, 245);
    }

    function test_library_lists() {
        compare(result(function (cb) { Api.artists(cb); })[0][0].name, "Hiroshi Yoshimura");
        const ar = result(function (cb) { Api.getArtist("ar1", cb); });
        compare(ar[0], "Hiroshi Yoshimura");
        compare(ar[1].length, 4);
        compare(result(function (cb) { Api.playlists(cb); })[0][0].name, "Ambient");
        compare(result(function (cb) { Api.getPlaylist("p1", cb); })[0].length, 3);
        compare(result(function (cb) { Api.randomSongs(5, cb); })[0].length, 3);
        compare(result(function (cb) { Api.starredSongs(cb); })[0][0].title, "Creek");
        const s = result(function (cb) { Api.search("yoshi", cb); })[0];
        compare(s.artists.length, 1);
        compare(s.albums.length, 4);
        compare(s.songs.length, 3);
    }

    function test_all_albums() {
        Api.known.albums = "";
        compare(result(function (cb) { Api.allAlbums(cb); })[0].length, 4);
    }
    // The list known comes at once (no wait, no jump), and stays when Navidrome is gone.
    function test_all_albums_known_first() {
        Api.known.albums = "";
        result(function (cb) { Api.allAlbums(cb); });
        let got = null;
        Api.allAlbums(function (l) { got = l; });
        verify(got !== null && got.length === 4, "at once");
        const url = Api.settings.url;
        try {
            Api.settings.url = "http://127.0.0.1:9";
            got = null;
            Api.allAlbums(function (l) { got = l; });
            compare(got.length, 4);
            wait(300);
            compare(got.length, 4, "offline: the last list stays");
        } finally {
            Api.settings.url = url;
        }
    }

    function test_lyrics_synced() {
        const r = result(function (cb) { Api.lyrics({ id: "s0", artist: "x", title: "Blink" }, cb); });
        compare(r[1], true);
        compare(r[0].length, 3);
        compare(r[0][1].time, 4000);
        compare(r[0][1].text, "the moss remembers");
        // Navidrome's word times (enhanced): the main voice's cues, each word with its space
        const w = r[0][0].words;
        compare(w.map(function (x) { return x.text; }).join("|"), "Water |over |stone");
        compare(w.map(function (x) { return x.time + "-" + x.end; }).join(), "0-800,800-1600,1600-3000");
        compare(r[0][1].words.length, 0);
    }

    // Cue byte offsets are UTF-8: Japanese words cut right; a Navidrome offset moves them.
    function test_cue_words_utf8() {
        const w = Api.cueWords({ value: "布団 夢", end: 2000, cue: [
            { value: "布団", start: 1000, byteStart: 0, byteEnd: 5 },
            { value: "夢", start: 1500, byteStart: 7, byteEnd: 9 }] }, 500);
        compare(w.map(function (x) { return x.text; }).join("|"), "布団 |夢");
        compare(w.map(function (x) { return x.time + "-" + x.end; }).join(), "500-1000,1000-1500");
        compare(Api.cueWords({ value: "布", cue: [{ value: "x", byteStart: 1, byteEnd: 1 }] }, 0)[0].text, "x"); // a cut inside a character: the cue's own text
    }

    function test_lyrics_plain_fallback() {
        const r = result(function (cb) { Api.lyrics({ id: "s1", artist: "Hiroshi Yoshimura", title: "Creek" }, cb); });
        compare(r[1], false);
        compare(r[0].length, 2);
        compare(r[0][0].time, -1);
        compare(r[0][1].text, "second line");
    }

    // Navidrome's getLyrics gives the tag as is: synced LRC is used as synced, never shown raw.
    function test_lyrics_navidrome_tag_lrc() {
        const r = result(function (cb) { Api.lyrics({ id: "s3", artist: "x", title: "Sleet" }, cb); });
        compare(r[1], true);
        compare(r[0].length, 2);
        compare(r[0][0].text, "ice falls");
        compare(r[0][0].words.length, 2);
        compare(r[0][1].time, 3000);
    }

    function test_plain_lines_drop_timers() {
        const l = Api.plainLines("[ar:x]\n[00:01.00]<00:01.00>ice <00:01.50>falls\n[00:02.00][00:09.00] quiet");
        compare(l.length, 2);
        compare(l[0].text, "ice falls");
        compare(l[1].text, "quiet");
        compare(l[0].time, -1);
        compare(Api.plainLines("[ar:x]\n\n").length, 0);
    }

    function test_lrc_repeated_stamps() {
        const l = Api.lrc("[00:12.00][01:30.00] chorus\n[00:20.00] verse");
        compare(l.map(function (x) { return x.time; }).join(), "12000,20000,90000");
        compare(l[2].text, "chorus");
    }

    function test_lyrics_none() {
        const r = result(function (cb) { Api.lyrics({ id: "s2", artist: "x", title: "Feel" }, cb); });
        compare(r[0].length, 0);
        compare(r[1], false);
    }

    function test_lyrics_lrclib_get() {
        mock.calls(true);
        const r = result(function (cb) { Api.lyrics({ id: "x1", artist: "a", title: "Snow", album: "b", duration: 200 }, cb); });
        compare(r[1], true);
        compare(r[0].length, 3);
        compare(r[0][1].time, 2500);
        compare(r[0][1].text, "rain");
        compare(r[0][2].text, "");
        verify(!mock.called("lrclibsearch"), "get found it, no search");
    }

    function test_lyrics_lrclib_search_prefers_synced() {
        const r = result(function (cb) { Api.lyrics({ id: "x2", artist: "a", title: "Rain", album: "b", duration: 200 }, cb); });
        compare(r[1], true);
        compare(r[0][0].time, 1000);
        compare(r[0][0].text, "wind");
    }

    function test_lyrics_navidrome_plain_kept_when_lrclib_has_none() {
        mock.calls(true);
        const r = result(function (cb) { Api.lyrics({ id: "s1", artist: "Hiroshi Yoshimura", title: "Creek", album: "Green", duration: 245 }, cb); });
        compare(r[0][0].text, "first line");
        verify(mock.called("lrclibget", "track_name=Creek"), "LRCLIB asked for synced lyrics");
    }

    function test_lyrics_other_version_is_not_synced() {
        // Only a 230 s recording on LRCLIB for a 200 s song: its timing would be 30 s off.
        const r = result(function (cb) { Api.lyrics({ id: "x9", artist: "a", title: "Hail", album: "", duration: 200 }, cb); });
        compare(r[1], false, "not synced");
        compare(r[0][0].text, "hail");
    }
    function test_lyrics_lrclib_title_only_same_length() {
        mock.calls(true);
        const r = result(function (cb) { Api.lyrics({ id: "x3", artist: "Fuji (with Shimon)", title: "Moss", album: "", duration: 201 }, cb); });
        compare(r[1], true);
        compare(r[0][0].text, "moss");
        verify(mock.called("lrclibget", "artist_name=Fuji&"), "artist cleaned of its brackets");
    }

    // By title alone, a hit counts only by the same artist: an orchestra's "Heroes" does not
    // get Bowie's, but the singer's own; a name in another script cannot tell, so it counts.
    function test_lyrics_title_only_same_artist() {
        let r = result(function (cb) { Api.lyrics({ id: "x4", artist: "Tokyo Philharmonic Orchestra", title: "Heroes (Concert)", album: "", duration: 200 }, cb); });
        compare(r[0].length, 0, "no one else's lyrics");
        r = result(function (cb) { Api.lyrics({ id: "x5", artist: "Susan Calloway", title: "Heroes", album: "", duration: 200 }, cb); });
        compare(r[0][0].text, "heroes of light", "a word of the name in common");
        r = result(function (cb) { Api.lyrics({ id: "x6", artist: "Hiroshi Yoshimura", title: "Kawa", album: "", duration: 180 }, cb); });
        compare(r[0][0].text, "かわ", "a romanised tag, the name in kanji");
    }

    function test_album_lyrics_by_exact_length() {
        let r = result(function (cb) { Api.albumLyrics({ title: "Blink", album: "Green" }, 245080, cb); });
        compare(r[0][0].text, "みどり", "closest song with words, the instrumental skipped");
        compare(r[1], false);
        r = result(function (cb) { Api.albumLyrics({ title: "Blink", album: "Green" }, 245600, cb); });
        compare(r[0][0].text, "other");
        compare(r[1], true);
        r = result(function (cb) { Api.albumLyrics({ title: "Blink", album: "Green" }, 250000, cb); });
        compare(r[0].length, 0, "nothing within 0.15 s");
        r = result(function (cb) { Api.albumLyrics({ title: "Blink", album: "" }, 245080, cb); });
        compare(r[0].length, 0);
    }

    function test_lyrics_by_original_title() {
        mock.calls(true);
        Api.releases = {};
        const t = { id: "x9", title: "Blink [Remaster]", artist: "Hiroshi Yoshimura", album: "Green", number: 1, disc: 1, duration: 245 };
        let r = result(function (cb) { Api.lyrics(t, cb); });
        compare(r[1], true);
        compare(r[0][0].text, "まばたき", "the original title, found on LRCLIB, about as long");
        verify(mock.called("lrclibget", "track_name=Blink&album"), "title searched without its [..]");
        verify(mock.called("mbrelease/", "ua=ryugin"), "MusicBrainz gets a user agent");
        mock.calls(true);
        r = result(function (cb) { Api.lyrics(t, cb); });
        compare(r[0][0].text, "まばたき");
        verify(!mock.called("mbrelease/", ""), "the release is asked for once per album");
        r = result(function (cb) { Api.lyrics({ id: "x8", title: "Blink", artist: "a", album: "Green", number: 1, disc: 1, duration: 200 }, cb); });
        compare(r[0].length, 0, "a track of another length is another song");
    }

    function test_lrc_parse() {
        const l = Api.lrc("[ti:x]\n[01:02.50] hello\n\n[00:00.00]\nno tag");
        compare(l.length, 2); // in time order
        compare(l[1].time, 62500);
        compare(l[1].text, "hello");
        compare(l[0].text, "");
    }

    function test_lrc_word_times() {
        const l = Api.lrc("[00:13.99]<00:13.99>布<00:14.16>団<00:14.48>\n[00:15.00]<00:15.00>a <00:15.50>b & <00:16.00>c\n[00:17.00]plain");
        compare(l[0].text, "布団");
        compare(l[0].words.length, 2);
        compare(l[0].words[0].time, 13990);
        compare(l[0].words[0].end, 14160);
        compare(l[0].words[1].end, 14480); // the empty last tag ends the word
        compare(l[1].text, "a b & c");
        compare(l[1].words[2].end, -1); // not said: the view gives it half a second
        compare(l[2].words.length, 0);
        compare(l[2].text, "plain");
        // text before the first time starts with the line; a Navidrome offset moves the words
        const n = Api.lyricLine(1000, "x<00:02.00>y", 500);
        compare(n.words[0].time, 1000);
        compare(n.words[0].end, 1500);
        compare(n.words[1].time, 1500);
    }

    function test_stream_is_raw_for_seeking() {
        verify(Api.stream("s0").indexOf("format=raw") > 0);
    }

    function test_scrobble_and_star() {
        mock.calls(true);
        Api.scrobble("s0", true);
        Api.star("s1", true);
        Api.star("s1", false);
        tryVerify(function () { return mock.called("scrobble", "submission=true") && mock.called("star", "id=s1") && mock.called("unstar", "id=s1"); }, 5000);
    }

    // A negative position fails Navidrome's whole save: sent as 0.
    function test_save_play_queue_position() {
        mock.resetQueue();
        mock.calls(true);
        const got = result(function (cb) { Api.savePlayQueue(["s0", "s1"], 1, -40.6, cb); });
        compare(got[0], "");
        const c = mock.calls(false).filter(function (x) { return x.startsWith("POST savePlayQueueByIndex?"); })[0];
        verify(c.indexOf("position=0") > 0 && c.indexOf("currentIndex=1") > 0, c);
        const q = result(Api.playQueue)[0];
        compare(q.tracks.map(function (t) { return t.id; }), ["s0", "s1"]);
        compare(q.index, 1);
        compare(q.changedBy, "ryugin");
        verify(q.changed !== "");
        mock.resetQueue();
        compare(result(Api.playQueue)[0].tracks, [], "none saved: no entry");
    }

    // Navidrome out of reach (a dead port), then back: Api.offline follows.
    function goOffline() {
        Api.settings.url = "http://127.0.0.1:9";
        result(function (cb) { Api.get("ping", {}, cb); });
        verify(Api.offline);
    }
    function goOnline() {
        Api.settings.url = mock.url;
        result(function (cb) { Api.get("ping", {}, cb); });
        verify(Api.online && !Api.offline);
    }

    // A pinned album keeps its songs' list (ids, never a URL); offline, its page shows them.
    // A pinned playlist too; the playlists' list and the artists (from the albums known) stay.
    function test_offline_browse() {
        const known = Api.known.albums;
        try {
            const a = result(function (cb) { Api.getAlbum("a", cb); });
            Api.pin("album", a[0], a[1]);
            verify(Api.isPinned("a"));
            compare(Object.keys(Api.pinnedSongs).sort(), ["s0", "s1", "s2"]);
            verify(Api.known.value("album.a", "").indexOf("stream") < 0, "no URL kept");
            verify(Api.known.value("album.a", "").indexOf("t=t") < 0, "no token kept");
            const l = result(function (cb) { Api.getPlaylist("p1", cb); });
            Api.pin("playlist", { id: "p1", name: "Ambient", owner: "u" }, l[0]);
            result(function (cb) { Api.playlists(cb); }); // the list, kept
            Api.known.albums = JSON.stringify([{ id: "x1", title: "Green", artist: "Hiroshi Yoshimura", artistId: "ar1", cover: "c" },
                                               { id: "x2", title: "Pier", artist: "Hiroshi Yoshimura", artistId: "ar1", cover: "c" },
                                               { id: "x3", title: "Other", artist: "Someone", artistId: "ar2", cover: "c" }]);
            goOffline();
            const off = result(function (cb) { Api.getAlbum("a", cb); });
            compare(off[0].title, "Green");
            compare(off[1].map(function (t) { return t.id; }), ["s0", "s1", "s2"], "the songs kept");
            const listed = result(function (cb) { Api.getAlbum("x3", cb); });
            compare(listed[0].title, "Other", "not pinned: as the list knew it");
            compare(listed[1], [], "no songs");
            compare(result(function (cb) { Api.getAlbum("nowhere", cb); })[0], null);
            const p = result(function (cb) { Api.getPlaylist("p1", cb); });
            compare(p[0].length, 3);
            compare(p[1], null, "no error: its songs show");
            compare(result(function (cb) { Api.getPlaylist("p2", cb); })[0], [], "not pinned: none");
            compare(result(function (cb) { Api.playlists(cb); })[0].map(function (x) { return x.id; }), ["p1", "p2"]);
            const artists = result(function (cb) { Api.artists(cb); })[0];
            compare(artists.map(function (x) { return x.name + ":" + x.albumCount; }), ["Hiroshi Yoshimura:2", "Someone:1"]);
            const artist = result(function (cb) { Api.getArtist("ar1", cb); });
            compare(artist[0], "Hiroshi Yoshimura");
            compare(artist[1].length, 2);
            compare(Api.keptNote("x3"), "Not on this device");
        } finally {
            goOnline();
            Api.unpinAll();
            Api.known.albums = known;
        }
        verify(!Api.isPinned("a") && !Api.isPinned("p1"));
        compare(Api.known.value("album.a", ""), "", "its songs' list gone");
    }

    // tests/silica.sh OFFLINE=1: the calls go to testServer (a dead port) and the server set
    // stays as it is; a pin's songs shown as kept say so (mirrored, the phone's log line).
    SignalSpy {
        id: mirrored

        target: Api
        signalName: "mirrored"
    }
    function test_test_server() {
        const url = Api.settings.url;
        try {
            const a = result(function (cb) { Api.getAlbum("a", cb); });
            Api.pin("album", a[0], a[1]);
            const l = result(function (cb) { Api.getPlaylist("p1", cb); });
            Api.pin("playlist", { id: "p1", name: "Ambient", owner: "u" }, l[0]);
            mirrored.clear();
            Api.testServer = "http://127.0.0.1:9";
            verify(Api.url("ping", {}).startsWith("http://127.0.0.1:9/rest/ping?"), Api.url("ping", {}));
            result(function (cb) { Api.get("ping", {}, cb); });
            verify(Api.offline, "a dead port: offline");
            verify(Api.error.indexOf("127.0.0.1:9") >= 0, Api.error);
            result(function (cb) { Api.get("ping", {}, cb, true); }); // a form post too
            verify(Api.offline);
            compare(Api.settings.url, url, "the server set kept");
            compare(result(function (cb) { Api.getAlbum("a", cb); })[1].length, 3, "the songs kept");
            compare(result(function (cb) { Api.getPlaylist("p1", cb); })[0].length, 3);
            compare(mirrored.count, 2);
            compare(Array.prototype.slice.call(mirrored.signalArguments[0]), ["album", "a", 3]);
            compare(Array.prototype.slice.call(mirrored.signalArguments[1]), ["playlist", "p1", 3]);
            Api.testServer = "";
            result(function (cb) { Api.getAlbum("a", cb); });
            verify(Api.online, "the server set again");
            compare(mirrored.count, 2, "an answer: no mirror");
        } finally {
            Api.testServer = "";
            goOnline();
            Api.unpinAll();
        }
    }

    // Go's answer (GET /pins) gives each song's state: a pinned album is on the device, partly,
    // or downloading (its fraction counts the bytes of the songs on their way).
    function test_pin_progress() {
        try {
            Api.pinsKnown = false; // asked by the tests before, through the mock's relay
            Api.pinState = {};
            const a = result(function (cb) { Api.getAlbum("a", cb); });
            Api.pin("album", a[0], a[1]);
            compare(Api.keptNote("a"), "", "Go not asked yet: no note");
            Api.pinsRead({ songs: { s0: { done: 9, total: 9, state: "done" }, s1: { done: 50, total: 100, state: "loading" },
                                    s2: { done: 0, total: -1, state: "queued" } }, bytes: 9 });
            const k = Api.kept("a");
            compare(k.count, 3);
            compare(k.missing, 2);
            verify(k.loading && Api.pinsLoading);
            compare(k.fraction, 0.5);
            verify(Api.onDevice("s0") && !Api.onDevice("s1"));
            compare(Api.keptNote("a"), "2 songs not on this device");
            compare(Api.kept("b"), null, "not pinned");
            Api.pinsRead({ songs: { s0: { state: "done" }, s1: { state: "done" }, s2: { state: "done" } }, bytes: 27 });
            verify(!Api.kept("a").loading && !Api.pinsLoading);
            compare(Api.kept("a").missing, 0);
            compare(Api.keptNote("a"), "");
            compare(Api.pinBytes, 27);
            // The progress is asked only while a page showing pins is in sight.
            Api.pinsLoading = true;
            verify(!Api.pinWatch.running, "no page");
            Api.watchers++;
            verify(Api.pinWatch.running);
            Api.watchers--;
            verify(!Api.pinWatch.running);
        } finally {
            Api.unpinAll();
            Api.pinsRead({ songs: {}, bytes: 0 });
            Api.pinsKnown = false;
        }
    }

    // What Go's relay hears: POST /pin, a stream URL a line (they live only there: Known keeps
    // ids); GET /pins, then only the songs it lacks; POST /unpin, the ids; none on mobile data.
    function test_pin_requests() {
        const pins = function () { return mock.calls(false).filter(function (c) { return /^(un)?pin\?/.test(c); }); };
        try {
            Api.streamProxy = mock.url + "/?u=";
            tryVerify(function () { return Api.pinsKnown; }, 5000, "Go asked at once");
            const a = result(function (cb) { Api.getAlbum("a", cb); });
            mock.calls(true);
            Api.pin("album", a[0], a[1]);
            tryVerify(function () { return pins().length === 1; }, 5000, "pinned");
            const lines = pins()[0].slice(4).split("\n");
            compare(lines.length, 3);
            lines.forEach(function (l, i) {
                verify(l.startsWith(mock.url + "/rest/stream?") && l.indexOf("&t=") < 0 && l.indexOf("u=u") < 0 && l.endsWith("&id=s" + i + "&format=raw&estimateContentLength=true"), l);
            });
            const kept = Api.known.pinned + Api.known.value("album.a", "");
            verify(kept.indexOf("stream") < 0 && kept.indexOf("t=t") < 0 && kept.indexOf("http") < 0, "ids only: " + kept);
            mock.calls(true);
            Api.resumePins();
            tryVerify(function () { return pins().length === 1; }, 5000, "the songs Go lacks, asked again");
            verify(Api.onDevice("s0") && !Api.onDevice("s1"));
            compare(Api.pinBytes, 9);
            const again = pins()[0];
            verify(again.indexOf("id=s0&") < 0 && again.indexOf("id=s1&") > 0 && again.indexOf("id=s2&") > 0, again);
            mock.calls(true);
            mock.meter(true);
            Api.sendPins(["s1"]);
            wait(300);
            compare(pins(), [], "not on mobile data");
            Api.mobileData = true;
            Api.sendPins(["s1"]);
            tryVerify(function () { return pins().length === 1; }, 5000, "allowed on mobile data");
            mock.calls(true);
            Api.unpin("a");
            tryVerify(function () { return pins().length === 1; }, 5000);
            compare(pins()[0], "unpin?&s0\ns1\ns2");
            Api.unpinAll();
            tryVerify(function () { return pins().length === 2; }, 5000);
            compare(pins()[1], "unpin?all=1&");
        } finally {
            mock.meter(false);
            Api.mobileData = false;
            Api.unpinAll();
            Api.streamProxy = "";
            Api.pinsRead({ songs: {}, bytes: 0 });
            Api.pinsKnown = false;
        }
    }

    // A play offline waits, kept, and goes when Navidrome answers again, with its own time;
    // a send that fails says nothing (no error shown) and keeps it.
    function test_scrobble_outbox() {
        try {
            Api.known.scrobbles = "[]";
            goOffline();
            Api.scrobble("s2", false); // now playing: not kept
            Api.scrobble("s2", true);
            tryVerify(function () { return JSON.parse(Api.known.scrobbles).length === 1; }, 5000);
            const s = JSON.parse(Api.known.scrobbles)[0];
            compare(s.id, "s2");
            Api.keepScrobble(s); // the same play twice: once
            compare(JSON.parse(Api.known.scrobbles).length, 1);
            Api.online = true; // as if it answered: the plays go, but it does not answer
            tryVerify(function () { return !Api.sending && !Api.online; }, 5000);
            compare(JSON.parse(Api.known.scrobbles).length, 1, "kept");
            Api.error = "x";
            result(function (cb) { Api.get("scrobble", { id: "s2", submission: true }, cb, false, false, true); });
            compare(Api.error, "x", "quiet: a send that fails shows no error");
            Api.error = "";
            mock.calls(true);
            goOnline();
            tryVerify(function () { return JSON.parse(Api.known.scrobbles).length === 0; }, 5000);
            verify(mock.called("scrobble", "id=s2&submission=true&time=" + s.time), JSON.stringify(mock.calls(false)));
        } finally {
            Api.settings.url = mock.url;
            Api.known.scrobbles = "[]";
        }
    }
}
