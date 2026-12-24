pragma Singleton
import QtQuick
import QtCore

// Only the token and salt are stored, never the password.
QtObject {
    id: api

    // Typed (an inline component), so qmllint knows its properties.
    component Prefs: Settings {
        category: "server"
        property string url: ""
        property string user: ""
        property string token: ""
        property string salt: ""
        property bool share: true // share links, if the server allows them too
    }
    readonly property Prefs settings: Prefs {}
    // allAlbums' last list, shown at once next time (and offline).
    component Known: Settings {
        category: "library"
        property string albums: "" // JSON; "" not known yet
        property string nextPick: "" // JSON: Rediscover's next album, picked ahead
        // Offline, ids only (never a URL: it carries the token). The albums and playlists
        // pinned (id -> "album" or "playlist"), their songs in the keys album.<id> and
        // playlist.<id> ({ item, tracks }); the playlists' list; the plays Navidrome did
        // not hear ([{ id, time }]).
        property string pinned: "{}"
        property string playlists: "" // JSON; "" not known yet
        property string scrobbles: "[]"
    }
    readonly property Known known: Known {}
    // Rated 1 star on Navidrome, so the phone and the desktop agree. Their songs are left
    // out of every list but their album's and the playlists.
    readonly property var hidden: {
        const h = {};
        try {
            for (const a of JSON.parse(known.albums || "[]"))
                if (a.rating === 1)
                    h[a.id] = a;
        } catch (e) {}
        return h;
    }
    function shown(albums) {
        return albums.filter(function (a) { return a.rating !== 1 && !hidden[a.id]; });
    }
    function heard(tracks) {
        return tracks.filter(function (t) { return !hidden[t.albumId]; });
    }
    // Not heard by Navidrome (offline): left as it was, or the other device would not agree.
    function hide(a, on) {
        rate(a, on ? 1 : 0);
        get("setRating", { id: a.id, rating: on ? 1 : 0 }, function (e) {
            if (e)
                rate(a, on ? 0 : 1);
        });
    }
    function rate(a, rating) {
        const all = JSON.parse(known.albums || "[]");
        if (!all.some(function (b) { return b.id === a.id; }))
            all.push(a);
        known.albums = JSON.stringify(all.map(function (b) { return b.id === a.id ? Object.assign({}, b, { rating: rating }) : b; }));
        libraryChanged();
    }
    readonly property bool configured: settings.url !== "" && settings.user !== "" && settings.token !== ""
    property bool online: false
    property bool asked: false // a call came back (an answer or none): online tells
    // Navidrome out of reach: the pages show what is kept (one faint line says so).
    readonly property bool offline: configured && asked && !online
    property string error: ""
    // Navidrome's sharing (its EnableSharing): asked each time the server answers again.
    property bool serverShares: false
    readonly property bool canShare: settings.share && serverShares
    onOnlineChanged: {
        if (!online)
            return;
        askShares();
        resumePins();
        sendScrobbles();
    }
    function askShares() {
        get("getUser", { username: settings.user }, function (e, r) { api.serverShares = !!(r && r.user && r.user.shareRole); });
    }
    // A public link to a song, an album or a playlist (item: { id, name, ids: its songs' ids }),
    // for friends without an account; it ends as Navidrome says (DefaultShareExpiration, a
    // year). The same songs keep their link while it has a week left: one link to revoke, not
    // one per tap (Navidrome does not say what a link is for: its songs tell). A tap while the
    // link is asked for waits for it. The name is the link's description, shown to the friend.
    // cb(url, home): "" when refused (Api.error says why); home: it opens on a home network
    // only (Navidrome's ShareURL is not set).
    property var sharing: ({}) // item id -> the callbacks waiting for its link (set whole: a var gives a copy)
    function share(item, cb) {
        const m = Object.assign({}, sharing);
        const asked = !!m[item.id];
        m[item.id] = (m[item.id] || []).concat([cb]);
        sharing = m;
        if (asked)
            return;
        const done = function (u) {
            const l = sharing[item.id] || [];
            const rest = Object.assign({}, sharing);
            delete rest[item.id];
            sharing = rest;
            const home = /^[a-z]+:\/\/((127|10|192\.168|172\.(1[6-9]|2\d|3[01]))\.\d|(localhost|\[::1\]|[^\/:]*\.local)([:\/]|$))/i.test(u);
            l.forEach(function (f) { f(u, home); });
        };
        get("getShares", {}, function (e, r) {
            if (e) // the links not known: no new one, made on top of one that may exist
                return done("");
            const ids = item.ids.slice().sort().join();
            const week = Date.now() + 7 * 86400000;
            const same = ((r.shares && r.shares.share) || []).find(function (s) {
                return (!s.expires || Date.parse(s.expires) > week)
                    && (s.entry || []).map(function (t) { return t.id; }).sort().join() === ids;
            });
            if (same)
                return done(same.url);
            get("createShare", { id: item.id, description: item.name }, function (e, r) {
                const l = r && r.shares && r.shares.share;
                done(l && l.length ? l[0].url : "");
            });
        });
    }

    function login(url, user, password, cb) {
        let salt = "";
        for (let i = 0; i < 16; i++)
            salt += Math.floor(Math.random() * 16).toString(16);
        settings.url = url.trim().replace(/\/+$/, "");
        settings.user = user.trim();
        settings.salt = salt;
        settings.token = Qt.md5(password + salt);
        known.albums = ""; // maybe another server
        known.nextPick = "";
        known.playlists = "";
        extensions = null;
        get("ping", {}, function (e, r) {
            if (!e)
                askShares(); // maybe another server
            cb(e, r);
        });
    }

    // Navidrome's name for this device (its players, the play queue's changedBy): the
    // phone's UI sets its own, so each device knows the queues the other saved.
    property string client: "ryugin"
    // unsigned: without the account (u, t, s), for Go's relay, which adds it.
    function query(params, unsigned) {
        let q = (unsigned ? "" : "u=" + encodeURIComponent(settings.user) + "&t=" + settings.token + "&s=" + settings.salt + "&")
            + "v=1.16.1&c=" + encodeURIComponent(client) + "&f=json";
        for (const k in params)
            if (params[k] !== undefined)
                q += [].concat(params[k]).map(function (v) { return "&" + k + "=" + encodeURIComponent(v); }).join("");
        return q;
    }
    // tests/silica.sh OFFLINE=1: the calls go there instead (a dead port: Navidrome out of
    // reach), the server set left as it is; "" the server set.
    property string testServer: ""
    function base() {
        return testServer || settings.url;
    }
    function url(method, params, unsigned) {
        return base() + "/rest/" + method + "?" + query(params, unsigned);
    }
    // A URL for Go's relay: no token in it, so none in the log or on D-Bus (MPRIS's cover).
    // The relay signs it for this server only (signer, stream.go); told the account first.
    function relayUrl(method, params) {
        tellRelay();
        return url(method, params, true);
    }
    // What the relay was told last; changed in place, so no binding hears it.
    readonly property var _told: ({ key: "" })
    function tellRelay() {
        const key = [streamProxy, base(), settings.user, settings.token, settings.salt].join(" ");
        if (streamProxy === "" || _told.key === key)
            return;
        _told.key = key;
        const xhr = new XMLHttpRequest();
        xhr.open("POST", streamProxy.replace("?u=", "auth"), false); // before the URL it signs
        xhr.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");
        xhr.send("url=" + encodeURIComponent(base()) + "&u=" + encodeURIComponent(settings.user)
                 + "&t=" + settings.token + "&s=" + settings.salt);
    }
    // Through the relay when there is one, else straight to Navidrome.
    function relayed(method, params) {
        return streamProxy !== "" ? streamProxy + encodeURIComponent(relayUrl(method, params)) : url(method, params);
    }

    // post: the parameters go in a form body (OpenSubsonic formPost), for long lists a
    // proxy would refuse in a URL.
    // wait: a sync request.
    // quiet: its failure leaves Api.error as it is (the plays sent later).
    function get(method, params, cb, post, wait, quiet) {
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            let r = null;
            try {
                r = JSON.parse(xhr.responseText)["subsonic-response"];
            } catch (e) {}
            let error = "";
            if (!r) {
                api.online = false;
                error = xhr.status ? "HTTP " + xhr.status : /*% "No answer from %1" */ qsTrId("ryugin-la-no_answer").arg(base());
            } else if (r.status !== "ok") {
                error = r.error ? r.error.message : /*% "Server error" */ qsTrId("ryugin-la-server_error");
                r = null;
            } else {
                api.online = true;
            }
            api.asked = true;
            if (!quiet)
                api.error = error;
            if (cb)
                cb(r ? null : error, r);
        };
        if (post) {
            xhr.open("POST", base() + "/rest/" + method, !wait);
            xhr.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");
            xhr.send(query(params || {}));
        } else {
            xhr.open("GET", url(method, params || {}), !wait);
            xhr.send();
        }
    }

    // The server's OpenSubsonic extensions, by name (e.g. indexBasedQueue, formPost): asked
    // once per server. cb(map); null: no answer.
    property var extensions: null
    function features(cb) {
        if (extensions)
            return cb(extensions);
        get("getOpenSubsonicExtensions", {}, function (e, r) {
            if (e && !api.online)
                return cb(null);
            const m = {}; // a refusal: a plain Subsonic server, none
            for (const x of ((r && r.openSubsonicExtensions) || []))
                if (x && typeof x.name === "string")
                    m[x.name] = true;
            api.extensions = m;
            cb(m);
        });
    }

    // Navidrome's play queue, one per user, shared by all their devices: by index when the
    // server can (the same song twice in a queue), by the current song's id otherwise.
    // cb(q): { tracks, index, position (ms), changed, changedBy }, tracks [] when none;
    // null: no answer.
    function playQueue(cb) {
        features(function (f) {
            if (!f)
                return cb(null);
            const byIndex = !!f.indexBasedQueue;
            get(byIndex ? "getPlayQueueByIndex" : "getPlayQueue", {}, function (e, r) {
                if (e)
                    return cb(null);
                const q = (byIndex ? r.playQueueByIndex : r.playQueue) || {};
                const tracks = (Array.isArray(q.entry) ? q.entry : []).filter(function (s) { return s && s.id; }).map(track);
                const index = byIndex ? Number(q.currentIndex)
                                      : tracks.findIndex(function (t) { return t.id === q.current; });
                cb({
                    tracks: tracks, index: Number.isInteger(index) ? index : -1,
                    position: Math.max(0, Math.round(Number(q.position) || 0)),
                    changed: String(q.changed || ""), changedBy: String(q.changedBy || "")
                });
            });
        });
    }
    // ids in the play order, index the song in it, position in ms. Never an empty queue:
    // Navidrome would delete the one saved. cb(error): "" saved. now: at quit, sent before
    // this returns (the event loop stops after, an async request never leaves), and only
    // when the server answered last time, so a dead one does not hold the quit.
    function savePlayQueue(ids, index, position, cb, now) {
        if (!ids.length || index < 0 || index >= ids.length)
            return cb && cb("empty");
        const send = function (f) {
            if (!f)
                return cb && cb(api.error || "no answer");
            const params = { id: ids, position: Math.max(0, Math.round(position)) }; // < 0 fails the save
            if (f.indexBasedQueue)
                params.currentIndex = index;
            else
                params.current = ids[index];
            get(f.indexBasedQueue ? "savePlayQueueByIndex" : "savePlayQueue", params, function (e) {
                if (cb)
                    cb(e || "");
            }, !!f.formPost, now);
        };
        if (!now)
            features(send);
        else if (online && extensions)
            send(extensions);
    }

    function cover(id, size) {
        // size 0: the original picture.
        return id ? relayed("getCoverArt", { id: id, size: size === 0 ? undefined : size || 300 }) : "";
    }
    // The covers fetched ahead are this size.
    readonly property int albumCover: 360
    // Grids and shelves show at once, also offline.
    // Rediscover's album, at random: the one picked ahead last time, at once (no wait, also
    // offline; its cover is on disk), then the next one picked ahead for the next time.
    // Hidden meanwhile: skipped.
    function randomAlbum(cb) {
        let ahead = null;
        try {
            ahead = JSON.parse(known.nextPick || "null");
        } catch (e) {}
        if (ahead && (ahead.rating === 1 || hidden[ahead.id]))
            ahead = null;
        if (ahead)
            cb(ahead);
        albumList("random", 2, 0, function (l) {
            l = l.filter(function (a) { return !ahead || a.id !== ahead.id; });
            if (!ahead)
                cb(l.shift() || null);
            if (l.length)
                known.nextPick = JSON.stringify(l[0]);
        });
    }
    function prefetchCovers() {
        if (streamProxy === "")
            return;
        allAlbums(function (list) {
            const urls = list.filter(function (a) { return a.cover; }).map(function (a) {
                return relayUrl("getCoverArt", { id: a.cover, size: albumCover });
            });
            const xhr = new XMLHttpRequest();
            xhr.open("POST", streamProxy.replace("?u=", "prefetch"));
            xhr.send(urls.join("\n"));
        });
    }
    property string streamProxy: ""
    // params: see stream.go's control.
    function cache(params, cb) {
        if (streamProxy === "")
            return;
        let q = "";
        for (const k in params)
            q += "&" + k + "=" + encodeURIComponent(params[k]);
        fetchJson(streamProxy.replace("?u=", "cache?") + q.slice(1), function (r) {
            if (r && cb)
                cb(r);
        });
    }
    function stream(id) {
        return relayed("stream", streamParams(id));
    }
    function streamParams(id) {
        return { id: id, format: "raw", estimateContentLength: true }; // raw: seekable
    }
    function metered(cb) {
        if (streamProxy === "")
            return cb(false);
        fetchJson(streamProxy.replace("?u=", "network"), function (r) { cb(!!r && r.metered === true); });
    }
    // Downloaded once after is there: it plays at once, also with the network gone meanwhile.
    function ahead(id, after) {
        if (streamProxy === "")
            return;
        const xhr = new XMLHttpRequest();
        xhr.open("GET", stream(id).replace("/?u=", "/ahead?after=" + encodeURIComponent(after) + "&u="));
        xhr.send();
    }

    // ---- Pins: albums and playlists kept on this device (Go's relay keeps their songs in
    // a store of their own, never trimmed). QML holds the ids (Known), Go the bytes.
    readonly property var pinned: {
        try {
            return JSON.parse(known.pinned || "{}");
        } catch (e) {
            return {};
        }
    }
    property int mirrors: 0 // a mirror written: the bindings that read them follow
    property var mirrorCache: ({}) // parsed, by key
    // A pinned item's songs as last seen: { item, tracks }; null: none kept.
    function mirror(kind, id) {
        void mirrors;
        const key = kind + "." + id;
        if (!(key in mirrorCache)) {
            let m = null;
            try {
                m = JSON.parse(known.value(key, "") || "null");
            } catch (e) {}
            mirrorCache[key] = m;
        }
        return mirrorCache[key];
    }
    signal mirrored(string kind, string id, int count) // a pin's songs shown as kept (no answer)
    function setMirror(kind, id, m) {
        known.setValue(kind + "." + id, m ? JSON.stringify(m) : "");
        mirrorCache[kind + "." + id] = m;
        mirrors++;
    }
    // Every pinned song's id -> true.
    readonly property var pinnedSongs: {
        const s = {};
        for (const id in pinned) {
            const m = mirror(pinned[id], id);
            for (const t of m ? m.tracks : [])
                s[t.id] = true;
        }
        return s;
    }
    // Go's answer (GET /pins): song id -> { done, total (bytes, -1 unknown), state: queued,
    // loading, done or error }; the songs on disk are done.
    property var pinState: ({})
    property real pinBytes: 0
    property bool pinsKnown: false // Go answered once
    property bool pinsLoading: false
    property bool mobileData: false // pins download on mobile data too (Player sets it)
    // The pages showing pins, in sight (PinWatch): while one is and songs download, Go is
    // asked how far they got, each second.
    property int watchers: 0
    readonly property Timer pinWatch: Timer {
        interval: 1000
        repeat: true
        running: api.pinsLoading && api.watchers > 0 && Qt.application.state === Qt.ApplicationActive
        onTriggered: api.readPins()
    }
    onStreamProxyChanged: resumePins()

    function isPinned(id) {
        return pinned[id] !== undefined;
    }
    function onDevice(songId) {
        const s = pinState[songId];
        return !!s && s.state === "done";
    }
    // A pinned item on the device: { count, missing (songs not here yet), loading, fraction
    // (0..1, the bytes of songs on their way counted) }; null: not pinned.
    function kept(id) {
        if (!isPinned(id))
            return null;
        const m = mirror(pinned[id], id);
        const tracks = m ? m.tracks : [];
        let have = 0, part = 0, missing = 0, loading = false;
        for (const t of tracks) {
            const s = pinState[t.id];
            if (s && s.state === "done") {
                have++;
                continue;
            }
            missing++;
            if (s && (s.state === "queued" || s.state === "loading")) {
                loading = true;
                if (s.total > 0)
                    part += Math.min(1, s.done / s.total);
            }
        }
        return { count: tracks.length, missing: missing, loading: loading, fraction: tracks.length ? (have + part) / tracks.length : 1 };
    }
    // The faint note under a pinned item's name ("" none): its songs not here, or offline
    // and not kept at all.
    function keptNote(id) {
        const k = kept(id);
        if (k && pinsKnown && k.missing > 0)
            return /*% "%n songs not on this device" */ qsTrId("ryugin-la-n_not_here", k.missing);
        return !k && offline ? /*% "Not on this device" */ qsTrId("ryugin-la-not_here") : "";
    }

    // Pins an album or a playlist (kind) with its songs: their list kept, the songs to Go.
    function pin(kind, item, tracks) {
        if (!item || !tracks.length)
            return;
        setMirror(kind, item.id, { item: item, tracks: tracks });
        const p = Object.assign({}, pinned);
        p[item.id] = kind;
        known.pinned = JSON.stringify(p);
        sendPins(tracks.map(function (t) { return t.id; }));
    }
    // From a tile or a list (no songs at hand): asked first.
    function pinById(kind, id, name) {
        if (kind === "album")
            return getAlbum(id, function (a, t) { pin(kind, a, t); });
        getPlaylist(id, function (l, e) {
            if (!e)
                pin(kind, { id: id, name: name }, l);
        });
    }
    // Its songs leave the device, but those another pin keeps.
    function unpin(id) {
        const kind = pinned[id];
        if (!kind)
            return;
        const m = mirror(kind, id);
        const p = Object.assign({}, pinned);
        delete p[id];
        known.pinned = JSON.stringify(p);
        setMirror(kind, id, null);
        relayPost("unpin", (m ? m.tracks : []).map(function (t) { return t.id; }).filter(function (s) { return !pinnedSongs[s]; }));
    }
    function unpinAll() {
        for (const id in pinned)
            setMirror(pinned[id], id, null);
        known.pinned = "{}";
        relayPost("unpin?all=1", []);
        pinState = {};
        pinsLoading = false;
    }
    // A pinned item's songs as Navidrome has them now: the list kept, songs added pinned too.
    function repin(kind, item, tracks) {
        const m = mirror(kind, item.id);
        if (m && JSON.stringify(m.tracks) === JSON.stringify(tracks) && JSON.stringify(m.item) === JSON.stringify(item))
            return;
        setMirror(kind, item.id, { item: item, tracks: tracks });
        sendPins(tracks.filter(function (t) { return !onDevice(t.id); }).map(function (t) { return t.id; }));
    }
    // To Go, as stream URLs (one a line; in memory only there): only on Wi-Fi, unless the
    // settings allow mobile data. Go skips those pinned or on their way.
    function sendPins(ids) {
        if (streamProxy === "" || !ids.length)
            return;
        metered(function (paid) {
            if (paid && !mobileData)
                return;
            relayPost("pin", ids.map(function (id) { return relayUrl("stream", streamParams(id)); }));
            pinsLoading = true;
        });
    }
    function relayPost(path, lines) {
        if (streamProxy === "")
            return;
        const xhr = new XMLHttpRequest();
        xhr.open("POST", streamProxy.replace("?u=", path));
        xhr.send(lines.join("\n"));
    }
    function readPins(cb) {
        if (streamProxy === "")
            return;
        fetchJson(streamProxy.replace("?u=", "pins"), function (r) {
            if (r)
                pinsRead(r);
            else
                pinsLoading = false; // no answer: not asked each second
            if (cb)
                cb(!!r);
        });
    }
    function pinsRead(r) {
        const songs = r.songs || {};
        pinState = songs;
        pinBytes = r.bytes || 0;
        pinsKnown = true;
        pinsLoading = Object.keys(songs).some(function (id) { return songs[id].state === "queued" || songs[id].state === "loading"; });
    }
    // At start, back in front and back online: what Go has; the pinned songs it has not
    // (a restart dropped its queue, a download failed) are asked again.
    function resumePins() {
        readPins(function (ok) {
            if (ok && online)
                sendPins(Object.keys(pinnedSongs).filter(function (id) { return !onDevice(id); }));
        });
    }

    function track(s) {
        return {
            id: s.id, title: s.title || "", artist: s.artist || "", album: s.album || "",
            albumId: s.albumId || "", artistId: s.artistId || "", cover: s.coverArt || "",
            duration: s.duration || 0, starred: !!s.starred, number: s.track || 0, disc: s.discNumber || 1
        };
    }
    function album(a) {
        return {
            id: a.id, title: a.name || a.title || "", artist: a.artist || "", artistId: a.artistId || "",
            cover: a.coverArt || "", year: a.year || 0, songCount: a.songCount || 0,
            duration: a.duration || 0, starred: !!a.starred, rating: a.userRating || 0,
            // Navidrome's disc titles ("Live", "Bonus"...), by disc number.
            discTitles: (a.discTitles || []).reduce(function (m, d) { m[d.disc] = d.title || ""; return m; }, {})
        };
    }
    function discStart(tracks, i) {
        return tracks[tracks.length - 1].disc !== tracks[0].disc // sorted by disc
            && (i === 0 || tracks[i - 1].disc !== tracks[i].disc);
    }
    function discName(album, disc) {
        const title = album && album.discTitles ? album.discTitles[disc] || "" : "";
        return /*% "Disc %1" */ qsTrId("ryugin-la-disc_n").arg(disc) + (title ? "  ·  " + title : "");
    }

    // recent, frequent, starred, newest, random, alphabeticalByName...
    function albumList(type, size, offset, cb) {
        get("getAlbumList2", { type: type, size: size, offset: offset || 0 }, function (e, r) {
            cb(shown(((r && r.albumList2 && r.albumList2.album) || []).map(album)));
        });
    }

    // The last list known first, at once (no wait, also offline), then Navidrome's if it differs.
    function allAlbums(cb) {
        if (known.albums !== "")
            cb(shown(JSON.parse(known.albums)));
        const all = [];
        const page = function (offset) {
            get("getAlbumList2", { type: "alphabeticalByName", size: 500, offset: offset }, function (e, r) {
                if (e) { // no answer: the last list stays
                    if (known.albums === "")
                        cb([]);
                    return;
                }
                const list = ((r.albumList2 && r.albumList2.album) || []).map(album);
                for (const a of list)
                    all.push(a);
                if (list.length === 500)
                    return page(offset + 500);
                const json = JSON.stringify(all);
                if (json !== known.albums) {
                    known.albums = json;
                    cb(shown(all));
                }
            });
        };
        page(0);
    }

    // No answer: a pinned album's songs as kept, else the album as the list knew it (no
    // songs), else null.
    function getAlbum(id, cb) {
        get("getAlbum", { id: id }, function (e, r) {
            if (r) {
                const a = album(r.album), t = (r.album.song || []).map(track);
                if (isPinned(id))
                    repin("album", a, t);
                return cb(a, t);
            }
            const m = mirror("album", id);
            if (m) {
                mirrored("album", id, m.tracks.length);
                return cb(m.item, m.tracks);
            }
            cb(knownAlbums().find(function (a) { return a.id === id; }) || null, []);
        });
    }
    function knownAlbums() {
        try {
            return JSON.parse(known.albums || "[]");
        } catch (e) {
            return [];
        }
    }

    // No answer: the artists of the albums known.
    function artists(cb) {
        get("getArtists", {}, function (e, r) {
            if (!r && e && !api.online)
                return cb(knownArtists());
            const out = [];
            for (const index of (r && r.artists && r.artists.index) || [])
                for (const a of index.artist || [])
                    out.push({ id: a.id, name: a.name, albumCount: a.albumCount || 0, cover: a.coverArt || "" });
            cb(out);
        });
    }
    function knownArtists() {
        const m = {};
        for (const a of shown(knownAlbums())) {
            if (!a.artistId)
                continue;
            if (!m[a.artistId])
                m[a.artistId] = { id: a.artistId, name: a.artist, albumCount: 0, cover: a.cover };
            m[a.artistId].albumCount++;
        }
        return Object.keys(m).map(function (k) { return m[k]; }).sort(function (a, b) { return a.name.localeCompare(b.name); });
    }

    function getArtist(id, cb) {
        get("getArtist", { id: id }, function (e, r) {
            if (!r && !api.online) { // the albums known
                const l = shown(knownAlbums()).filter(function (a) { return a.artistId === id; });
                return cb(l.length ? l[0].artist : "", l);
            }
            cb(r ? r.artist.name : "", shown(((r && r.artist.album) || []).map(album)));
        });
    }

    // The library's counts, a part at a time as Navidrome answers: { artists, albums }, { playlists }.
    function counts(add) {
        artists(function (l) { add({ artists: l.length, albums: l.reduce(function (n, a) { return n + a.albumCount; }, 0) }); });
        playlists(function (l) { add({ playlists: l.length }); });
    }

    // No answer: the last list.
    function playlists(cb) {
        get("getPlaylists", {}, function (e, r) {
            if (!r && !api.online) {
                try {
                    return cb(JSON.parse(known.playlists || "[]"));
                } catch (x) {
                    return cb([]);
                }
            }
            const l = ((r && r.playlists && r.playlists.playlist) || []).map(function (p) {
                return { id: p.id, name: p.name, songCount: p.songCount || 0, cover: p.coverArt || "", owner: p.owner || "" };
            });
            if (r)
                known.playlists = JSON.stringify(l);
            cb(l);
        });
    }

    // cb(songs, error, owner): on an error, no songs (not an empty playlist: never written back).
    // No answer: a pinned playlist's songs as kept (no error).
    function getPlaylist(id, cb) {
        get("getPlaylist", { id: id }, function (e, r) {
            const m = !r && !api.online ? mirror("playlist", id) : null;
            if (m) {
                mirrored("playlist", id, m.tracks.length);
                return cb(m.tracks, null, m.item.owner || "");
            }
            const l = ((r && r.playlist && r.playlist.entry) || []).map(track);
            const was = r && isPinned(id) ? mirror("playlist", id) : null;
            if (r && isPinned(id))
                repin("playlist", Object.assign({ id: id }, was ? was.item : {}, { name: r.playlist.name || "", owner: r.playlist.owner || "" }), l);
            cb(l, e, (r && r.playlist && r.playlist.owner) || "");
        });
    }
    // Navidrome lets its owner change a playlist (not a smart one, not another user's).
    function mine(owner) {
        return owner === "" || owner === settings.user;
    }

    function search(query, cb) {
        get("search3", { query: query, artistCount: 12, albumCount: 24, songCount: 40 }, function (e, r) {
            const s = (r && r.searchResult3) || {};
            cb({
                artists: (s.artist || []).map(function (a) { return { id: a.id, name: a.name }; }),
                albums: shown((s.album || []).map(album)),
                songs: heard((s.song || []).map(track))
            });
        });
    }

    // Lyrics: Navidrome first (OpenSubsonic getLyricsBySongId, then plain getLyrics), then
    // LRCLIB (lrclib.net, free and open). Synced beats plain.
    // cb(lines, synced): lines are { time (ms, -1 when not synced), text }.
    function lyrics(t, cb) {
        // enhanced: word times come as cueLine/cue (OpenSubsonic songLyrics v2), not in the text.
        get("getLyricsBySongId", { id: t.id, enhanced: true }, function (e, r) {
            const list = ((r && r.lyricsList && r.lyricsList.structuredLyrics) || [])
                .filter(function (l) { return l.line && l.line.length; });
            const pick = list.find(function (l) { return l.synced; }) || list[0];
            if (pick && pick.synced) {
                const cues = {}; // line index -> its first cueLine (the main voice comes first)
                (pick.cueLine || []).forEach(function (c) { if (!cues[c.index]) cues[c.index] = c; });
                return cb(pick.line.map(function (l, i) {
                    const line = lyricLine(Math.max(0, (l.start || 0) - (pick.offset || 0)), l.value || "", pick.offset || 0);
                    if (!line.words.length && cues[i])
                        line.words = cueWords(cues[i], pick.offset || 0);
                    return line;
                }), true);
            }
            const plain = pick ? pick.line.map(function (l) { return l.value || ""; }).join("\n") : "";
            get("getLyrics", { artist: t.artist, title: t.title }, function (e2, r2) {
                // The tag as is: LRC when the song's lyrics are synced.
                const text = plain || (r2 && r2.lyrics && r2.lyrics.value) || "";
                const synced = lrc(text);
                if (synced.length)
                    return cb(synced, true);
                lrclib(t, plainLines(text), cb);
            });
        });
    }

    property string lrclibUrl: "https://lrclib.net/api/"

    // Synced lyrics from LRCLIB, or else the plain ones we already have (or LRCLIB's).
    // Exact match first, then a search by artist and title, then by title alone (only a
    // hit of about the same length, by the same artist, counts), then by the song's
    // original title from MusicBrainz (an English tag, Japanese lyrics).
    function lrclib(t, plain, cb) {
        const artist = clean(t.artist); // "A (feat. B)" -> "A"
        const q = "track_name=" + encodeURIComponent(clean(t.title)); // "Song [Show]" -> "Song"
        const done = function (hit) {
            if (hit && hit.syncedLyrics)
                return cb(lrc(hit.syncedLyrics), true);
            cb(plain.length ? plain : plainLines((hit && hit.plainLyrics) || ""), false);
        };
        fetchJson(lrclibUrl + "get?artist_name=" + encodeURIComponent(artist) + "&" + q + "&album_name="
                  + encodeURIComponent(t.album || "") + "&duration=" + (t.duration || 0), function (hit) {
            if (hit && hit.syncedLyrics)
                return done(hit);
            fetchJson(lrclibUrl + "search?artist_name=" + encodeURIComponent(artist) + "&" + q, function (list) {
                // Synced lyrics only from a recording of the same length (± 2 s): another
                // version (a longer intro) puts every line seconds early or late.
                const best = pickHit(list, t.duration, 2) || hit || plainOnly(pickHit(list, 0));
                if (best && best.syncedLyrics)
                    return done(best);
                fetchJson(lrclibUrl + "search?" + q, function (list2) {
                    const near = pickHit(byArtist(list2, t.artist), t.duration, 2) || best;
                    if (near || plain.length)
                        return done(near);
                    original(t, function (o) {
                        if (!o)
                            return done(null);
                        fetchJson(lrclibUrl + "search?track_name=" + encodeURIComponent(o.title), function (list3) {
                            done(pickHit(byArtist(list3, o.artist || t.artist), t.duration, 5));
                        });
                    });
                });
            });
        });
    }

    // Its timing belongs to another recording.
    function plainOnly(h) {
        return h ? { plainLyrics: h.plainLyrics || h.syncedLyrics || "" } : null;
    }
    // The hit with words (synced first); with a length, only hits that long (± slack s).
    function pickHit(list, length, slack) {
        list = (Array.isArray(list) ? list : []).filter(function (h) {
            return !length || Math.abs(h.duration - length) <= slack;
        });
        return list.find(function (h) { return h.syncedLyrics; }) || list.find(function (h) { return h.plainLyrics; });
    }

    // The hits found by title alone that are by this artist: a word of the name in common
    // ("Heroes" by an orchestra is not Bowie's, whatever its length). Names written in
    // other scripts (a romanised tag, the name in kana) cannot tell: kept, as a hit with
    // no artist.
    function byArtist(list, artist) {
        const cjk = /[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]/;
        const words = function (s) {
            return (s || "").normalize("NFKC").toLowerCase().split(/[\s\-\u2010-\u2015_.,;:!?'\u2019"()\[\]&\/+\u00d7\u30fb]+/).filter(function (w) { return w.length > 1 || cjk.test(w); });
        };
        const mine = words(artist);
        return (Array.isArray(list) ? list : []).filter(function (h) {
            const theirs = words(h.artistName);
            return !mine.length || !theirs.length || cjk.test(artist) !== cjk.test(h.artistName)
                || theirs.some(function (w) { return mine.indexOf(w) >= 0; });
        });
    }

    // "Let's Go!! Rider Kick [Masked Rider]" -> "Let's Go!! Rider Kick"
    function clean(s) {
        return (s || "").replace(/\s*[(\[].*$/, "").trim() || (s || "");
    }

    // The song's original title and artist on MusicBrainz: the album's release, then the
    // track at the same disc and position, if its length agrees (± 5 s). A release is
    // asked for once per album.
    property string mbUrl: "https://musicbrainz.org/ws/2/"
    property var releases: ({})
    function original(t, cb) {
        const pick = function (rel) {
            const disc = rel && (rel.media || [])[(t.disc || 1) - 1];
            const tr = disc && (disc.tracks || [])[(t.number || 0) - 1];
            if (!tr || (tr.length && t.duration && Math.abs(tr.length / 1000 - t.duration) > 5))
                return cb(null);
            cb({ title: tr.title.normalize("NFKC"), artist: ((tr["artist-credit"] || [])[0] || {}).name || "" });
        };
        if (!t.album || !t.number)
            return cb(null);
        if (t.album in releases)
            return pick(releases[t.album]);
        mbJson("release/?fmt=json&limit=1&query=" + encodeURIComponent('release:"' + t.album.replace(/"/g, "") + '"'), function (found) {
            const id = found && found.releases && found.releases[0] && found.releases[0].id;
            if (!id) {
                if (found)
                    releases[t.album] = null; // not on MusicBrainz; a busy server is asked again later
                return cb(null);
            }
            mbJson("release/" + id + "?fmt=json&inc=recordings+artist-credits", function (rel) {
                if (rel)
                    releases[t.album] = rel;
                pick(rel);
            });
        });
    }
    function mbJson(path, cb) {
        // MusicBrainz asks for a User-Agent.
        fetchJson(mbUrl + path, cb, { "User-Agent": "ryugin/1.0 ( https://codeberg.org )", "Accept": "application/json" });
    }

    // Last try, for songs tagged in another language than LRCLIB has them (an English
    // tag, Japanese lyrics): the album's songs on LRCLIB, matched by exact length (ms, from
    // the player). Rips of the same CD agree to a few hundredths of a second.
    function albumLyrics(t, ms, cb) {
        if (!t.album || ms <= 0)
            return cb([], false);
        const off = /instrumental|インストゥルメンタル|karaoke|カラオケ|off vocal/i;
        fetchJson(lrclibUrl + "search?q=" + encodeURIComponent(t.album), function (list) {
            const gap = function (h) { return Math.abs(h.duration * 1000 - ms); };
            const hit = (Array.isArray(list) ? list : []).filter(function (h) {
                return gap(h) <= 150 && (h.syncedLyrics || h.plainLyrics) && (off.test(t.title) || !off.test(h.trackName || ""));
            }).sort(function (a, b) { return gap(a) - gap(b); })[0];
            if (!hit)
                cb([], false);
            else if (hit.syncedLyrics)
                cb(lrc(hit.syncedLyrics), true);
            else
                cb(plainLines(hit.plainLyrics), false);
        });
    }

    function fetchJson(u, cb, headers) {
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            let r = null;
            try {
                r = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
            } catch (e) {}
            cb(r);
        };
        xhr.open("GET", u);
        for (const h in headers || {})
            xhr.setRequestHeader(h, headers[h]);
        xhr.send();
    }

    // Lines without times: LRC tags ("[00:01.00]", "[ar: x]", "<00:01.20>") dropped.
    function plainLines(text) {
        const lines = text.split("\n").filter(function (s) { return !/^\s*\[[a-z]+:.*\]\s*$/i.test(s); }).map(function (s) {
            return s.replace(/\[\d+:\d+(?:\.\d+)?\]|<\d+:\d+(?:\.\d+)?>/g, "").trim();
        });
        return lines.join("\n").trim() ? lines.map(function (s) { return { time: -1, text: s }; }) : [];
    }

    // "[01:02.50] text" -> { time: 62500, text, words }; a line sung again has a stamp for
    // each time ("[00:12.00][01:30.00] chorus").
    function lrc(text) {
        const out = [];
        for (const line of text.split("\n")) {
            const m = /^((?:\[\d+:\d+(?:\.\d+)?\])+)(.*)$/.exec(line.trim());
            if (!m)
                continue;
            for (const st of m[1].match(/\d+:\d+(?:\.\d+)?/g)) {
                const [min, sec] = st.split(":");
                out.push(lyricLine(Math.round((parseInt(min) * 60 + parseFloat(sec)) * 1000), m[2], 0));
            }
        }
        return out.sort(function (a, b) { return a.time - b.time; });
    }

    // A line with word times (enhanced LRC), "<00:13.99>布<00:14.16>団<00:14.48>":
    // { time, text: "布団", words: [{ time: 13990, end: 14160, text: "布" }, ...] }. Each word
    // ends where the next starts (an empty last word only ends the one before); end is -1
    // when the line does not say. A line without them has no words.
    function lyricLine(time, raw, offset) {
        const parts = raw.split(/<(\d+):(\d+(?:\.\d+)?)>/); // text, m, s, text, m, s, text...
        const words = [];
        if (parts.length > 1 && parts[0].trim())
            words.push({ time: time, end: -1, text: parts[0] });
        for (let i = 1; i + 2 < parts.length; i += 3) {
            const t = Math.max(0, Math.round((parseInt(parts[i]) * 60 + parseFloat(parts[i + 1])) * 1000) - offset);
            if (words.length && words[words.length - 1].end < 0)
                words[words.length - 1].end = t;
            if (parts[i + 2] !== "")
                words.push({ time: t, end: -1, text: parts[i + 2] });
        }
        return { time: time, text: words.length ? words.map(function (w) { return w.text; }).join("").trim() : raw.trim(), words: words };
    }

    // The words of a cueLine, as lyricLine makes them. A cue's byteStart/byteEnd are UTF-8
    // offsets in the cueLine value; a word's text runs to the next cue, so it keeps its space.
    function cueWords(c, offset) {
        const bytes = unescape(encodeURIComponent(c.value || ""));
        const ms = function (v) { return v === undefined ? -1 : Math.max(0, v - offset); };
        return (c.cue || []).map(function (w, k, all) {
            const next = all[k + 1];
            let text = w.value || "";
            try {
                text = decodeURIComponent(escape(bytes.slice(w.byteStart, next ? next.byteStart : w.byteEnd + 1)));
            } catch (e) {}
            return { time: ms(w.start), end: w.end !== undefined ? ms(w.end) : next ? ms(next.start) : ms(c.end), text: text };
        });
    }

    function randomSongs(size, cb) {
        get("getRandomSongs", { size: size }, function (e, r) {
            cb(heard(((r && r.randomSongs && r.randomSongs.song) || []).map(track)));
        });
    }

    function allSongs(cb, from, got) {
        from = from || 0;
        get("search3", { query: "", artistCount: 0, albumCount: 0, songCount: 500, songOffset: from }, function (e, r) {
            const l = ((r && r.searchResult3 && r.searchResult3.song) || []).map(track);
            const all = (got || []).concat(l);
            if (l.length === 500)
                allSongs(cb, from + 500, all);
            else
                cb(heard(all));
        });
    }
    // cb(kind): the song's lyrics on Navidrome, "synced", "plain" (no times) or "none"; null: no answer.
    function lyricsOnServer(id, cb) {
        get("getLyricsBySongId", { id: id }, function (e, r) {
            if (e)
                return cb(null);
            const l = ((r.lyricsList && r.lyricsList.structuredLyrics) || []).filter(function (l) { return l.line && l.line.length > 0; });
            cb(l.some(function (x) { return x.synced; }) ? "synced" : l.length ? "plain" : "none");
        });
    }

    function starredSongs(cb) {
        get("getStarred2", {}, function (e, r) {
            cb(heard(((r && r.starred2 && r.starred2.song) || []).map(track)));
        });
    }

    // Navidrome's last scan: a new one (songs added, tags changed) tells the pages to
    // reload. The first answer only sets the mark; a scan still running is asked again
    // every 30 s, so the pages follow its end.
    property string lastScan: ""
    property bool scanning: false
    property int songTotal: 0
    signal libraryChanged()
    signal scanned() // a scan done: songs added (or gone)
    onConfiguredChanged: {
        lastScan = "";
        extensions = null;
    }
    readonly property Timer scanWait: Timer { interval: 30000; onTriggered: api.checkLibrary() }
    // Both UIs: back to the app, and every 10 minutes while it is in front.
    // And the pins Go lacks (resumePins).
    readonly property Timer libraryWatch: Timer {
        running: Qt.application.state === Qt.ApplicationActive
        interval: 600000
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            api.checkLibrary();
            api.resumePins();
        }
    }
    function checkLibrary() {
        if (!configured)
            return;
        get("getScanStatus", {}, function (e, r) {
            const s = r && r.scanStatus;
            scanning = !!(s && s.scanning);
            if (s && s.count)
                songTotal = s.count;
            if (scanning)
                scanWait.restart();
            if (!s || s.scanning || !s.lastScan)
                return;
            const changed = lastScan !== "" && s.lastScan !== lastScan;
            if (lastScan === "" || changed)
                allAlbums(function () {}); // the albums hidden elsewhere (the other device)
            lastScan = s.lastScan;
            if (changed) {
                scanned();
                libraryChanged();
            }
        });
    }

    // An admin's right. checkLibrary then follows it to its end and the pages reload.
    function startScan(cb) {
        get("startScan", {}, function (e, r) {
            if (!e) {
                scanning = true;
                checkLibrary();
            }
            if (cb)
                cb(e);
        });
    }

    // A play Navidrome does not hear (offline) waits, kept, and goes once it answers again,
    // with its own time; quietly: no error shown.
    function scrobble(id, submission) {
        const time = Date.now();
        get("scrobble", { id: id, submission: submission, time: time }, function (e) {
            if (e && submission && !api.online)
                keepScrobble({ id: id, time: time });
        });
    }
    function scrobbles() {
        try {
            return JSON.parse(known.scrobbles || "[]");
        } catch (e) {
            return [];
        }
    }
    function keepScrobble(s) {
        const l = scrobbles().filter(function (x) { return x.id !== s.id || x.time !== s.time; });
        l.push(s);
        known.scrobbles = JSON.stringify(l.slice(-500)); // the last 500 plays
    }
    property bool sending: false
    // One at a time, oldest first; out once Navidrome answered (a refusal too: it would be
    // refused again), kept when it does not.
    function sendScrobbles() {
        if (sending)
            return;
        const next = function () {
            const s = scrobbles()[0];
            if (!s || !api.online)
                return api.sending = false;
            get("scrobble", { id: s.id, submission: true, time: s.time }, function (e) {
                if (e && !api.online)
                    return api.sending = false;
                known.scrobbles = JSON.stringify(scrobbles().filter(function (x) { return x.id !== s.id || x.time !== s.time; }));
                next();
            }, false, false, true);
        };
        sending = true;
        next();
    }

    // Playlists made and changed: the sidebar and the playlist pages load them again, only
    // once Navidrome said yes. cb(error): "" done.
    signal playlistsChanged()
    function changePlaylists(method, params, cb) {
        get(method, params, function (e) {
            if (!e)
                api.playlistsChanged();
            if (cb)
                cb(e || "");
        });
    }
    function createPlaylist(name, ids, cb) {
        changePlaylists("createPlaylist", { name: name, songId: ids }, cb);
    }
    function deletePlaylist(id, cb) {
        changePlaylists("deletePlaylist", { id: id }, cb);
    }
    function addToPlaylist(id, ids, cb) {
        changePlaylists("updatePlaylist", { playlistId: id, songIdToAdd: ids }, cb);
    }
    function renamePlaylist(id, name, cb) {
        changePlaylists("updatePlaylist", { playlistId: id, name: name.trim() }, cb);
    }
    // The song at index of a playlist shown as songs (ids): Navidrome takes it out by its place,
    // so the playlist is asked again first and must be the same, else nothing is taken out (it
    // changed elsewhere: the pages load it again).
    function removeFromPlaylist(id, index, ids, cb) {
        getPlaylist(id, function (l, e) {
            if (e)
                return cb(e);
            if (l.map(function (t) { return t.id; }).join() !== ids.join()) {
                api.playlistsChanged();
                return cb(/*% "The playlist changed meanwhile: try again" */ qsTrId("ryugin-la-playlist_changed"));
            }
            changePlaylists("updatePlaylist", { playlistId: id, songIndexToRemove: index }, cb);
        });
    }
    function star(id, on) {
        get(on ? "star" : "unstar", { id: id });
    }
}
