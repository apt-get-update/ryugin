pragma Singleton
import QtQuick
import QtCore
import QtMultimedia

// Scrobbles to Navidrome, so "recently played" and "most played" fill up.
QtObject {
    id: p

    signal liked(string songId, bool on)

    property var bridge: null
    property var queue: []
    property int index: -1
    readonly property var current: index >= 0 && index < queue.length ? queue[index] : null
    readonly property bool playing: media.playbackState === MediaPlayer.PlayingState
    readonly property bool paused: media.playbackState === MediaPlayer.PausedState
    readonly property int position: restored ? settings.position : media.position
    // Qt moves position every ~100 ms, and each change redrew the whole window on a phone.
    readonly property int seconds: Math.floor(position / 1000) * 1000
    readonly property int shownPosition: Nav.phone ? seconds : position
    readonly property int duration: media.duration > 0 ? media.duration : (current ? current.duration * 1000 : 0)

    property var lyrics: []
    property bool lyricsSynced: false
    readonly property int lyricIndex: lineAt(position)

    // A line lights up 200 ms early.
    function lineAt(ms) {
        if (!lyricsSynced)
            return -1;
        let i = -1;
        for (let k = 0; k < lyrics.length && lyrics[k].time <= ms + 200; k++)
            i = k;
        return i;
    }

    property string repeat: settings.repeat // off, all, one
    onRepeatChanged: {
        settings.repeat = repeat;
        report(false, false);
        refreshNext();
    }
    // The last run's queue is back and its song shows, paused, but is not loaded (nothing
    // downloads) nor told to MPRIS: Sailfish OS's cover keeps its album split, and play
    // resumes that song where it stopped (SPlayer-Next restores the same).
    property bool restored: false
    property int resumeAt: 0 // ms: where the restored song starts once loaded
    // Shuffle on: the order to put back when it goes off.
    property var original: null
    property bool scrobbled: false
    // A song is meant to play: between two songs the player is stopped for a moment, which
    // is no stop for MPRIS (Sailfish OS's cover then flashed its idle album grid).
    property bool going: false
    property int lastReport: 0
    // Always played at full: no volume of its own (a hidden one, set to the top by a car over
    // MPRIS, once blasted when the muted phone came back up).
    // Sailfish OS: the phone's volume only, as Jolla's media player.
    // The desktop (Go, volume.go): the volume is PipeWire's stream's, the mixer's
    // (systemVolume): settings.volume keeps it, the slider sets it. No pactl: none here.
    property bool systemVolume: false

    // Typed (an inline component), so qmllint knows its properties.
    component Prefs: Settings {
        category: "player"
        property real volume: 0.8
        property string layout: "classic" // fullscreen: classic, fullCover, fullLyric, controls
        property string backdrop: "blur" // blur (static) or flow (moving)
        property string history: "[]"
        property bool shuffle: false
        property bool cache: true
        property real cacheLimit: 2 // GB of songs; covers have no limit
        // The queue, for the next run (JSON), its order before shuffle ("": none), the
        // song in it, where it was (ms, saved every 10 s and on pause), and its server.
        property string queue: "[]"
        property string original: ""
        property int index: -1
        property int position: 0
        property string server: ""
        property string repeat: "off"
        property bool karaoke: false
        property string sung: "{}" // song id -> its lyrics: "synced", "plain" (no times) or "none"
        property bool mobileData: false // the lyrics sweep and the next song's download on mobile data too
        property bool syncQueue: true // the queue shared with the other devices (Navidrome's play queue)
        property string queueStamp: "" // the server's "changed" of the last play queue seen there
        property bool replayGain: false // even volume between songs: the engine's rgvolume reads the tags
        property real rgPreamp: 0 // dB added to the tag's gain (-12..12)
    }
    readonly property Prefs settings: Prefs {}
    // Navidrome only keeps recent albums.
    property var history: {
        try { return JSON.parse(settings.history); } catch (e) { return []; }
    }
    function remember(song) {
        const l = [song].concat(history.filter(function (s) { return s.id !== song.id; })).slice(0, 20);
        settings.history = JSON.stringify(l);
        history = l;
    }

    // What each song has is learnt as it plays, and the next ones are looked up meanwhile, so
    // a song without is passed over at once.
    readonly property bool karaoke: settings.karaoke
    onKaraokeChanged: refreshNext()
    property var sung: {
        try {
            const m = JSON.parse(settings.sung);
            // Saved by 2.0: true was synced; false not synced, plain or none not known: asked again.
            for (const k in m)
                if (m[k] === true)
                    m[k] = "synced";
                else if (m[k] === false)
                    delete m[k];
            return m;
        } catch (e) { return {}; }
    }
    onSungChanged: refreshNext()
    property string scouting: "" // the song being looked up
    property var early: null // its synced lyrics { id, lines }, for when it plays
    function learn(id, kind) {
        if (sung[id] === kind)
            return;
        const m = Object.assign({}, sung);
        m[id] = kind;
        settings.sung = JSON.stringify(m);
        sung = m;
    }
    function kindOf(lines, synced) {
        return synced ? "synced" : lines.length ? "plain" : "none";
    }
    // Known to have no synced lyrics: karaoke passes it over.
    function unsung(id) {
        return sung[id] === "plain" || sung[id] === "none";
    }
    // A song row's lyrics icon: the mic synced (karaoke: by line or by word), the quote the
    // text only; "": none, or not known yet.
    function lyricsMark(id) {
        return sung[id] === "synced" ? "karaoke-mic" : sung[id] === "plain" ? "text-quote" : "";
    }
    function findLyrics(t, cb) {
        Api.lyrics(t, function (lines, synced) {
            if (lines.length)
                return cb(lines, synced);
            Api.albumLyrics(t, (t.duration || 0) * 1000, cb);
        });
    }
    function ahead(i) {
        while (karaoke && i < queue.length && unsung(queue[i].id))
            i++;
        return i;
    }
    // The song after this one (karaoke passes over those without synced lyrics); at the
    // end, repeat all wraps — but not shuffled: next() draws a new order at the wrap, so
    // the next song is not known yet (the prefetch has always held the same rule).
    function nextSong() {
        const i = ahead(index + 1);
        if (i < queue.length)
            return queue[i];
        return repeat === "all" && !settings.shuffle && queue.length > 0 ? queue[0] : null;
    }
    function scout() {
        const i = ahead(index + 1);
        if (!karaoke || i >= queue.length || sung[queue[i].id] === "synced" || scouting === queue[i].id)
            return;
        const t = queue[i];
        scouting = t.id;
        findLyrics(t, function (lines, synced) {
            scouting = "";
            learn(t.id, kindOf(lines, synced));
            if (synced)
                early = { id: t.id, lines: lines };
            scout();
        });
    }
    // Songs known to have synced lyrics first; those known without left out.
    function playKaraoke(list) {
        const l = mixed(list.filter(function (t) { return !unsung(t.id); }));
        play(l.filter(function (t) { return sung[t.id] === "synced"; }).concat(l.filter(function (t) { return sung[t.id] !== "synced"; })).slice(0, 500), 0);
        settings.karaoke = true; // after play, which ends it
    }
    // The library looked at once a run for songs with synced lyrics on Navidrome (only the
    // songs not known yet: all of them the first time), so karaoke plays them from the start;
    // again after each scan, for the songs it added (sweepAgain: once the sweep running is
    // done). Only on Wi-Fi (thousands of requests), unless the settings allow mobile data.
    // On it, the sweep stops and is tried again every 10 minutes (sweepPaused).
    property bool swept: false
    property int sweepLeft: 0
    property bool sweepPaused: false
    property bool sweepAgain: false
    readonly property Connections scans: Connections {
        target: Api
        function onScanned() {
            if (p.sweepLeft > 0)
                p.sweepAgain = true;
            else if (!p.sweepPaused) {
                p.swept = false;
                p.sweep();
            }
        }
    }
    readonly property Timer sweepWait: Timer { interval: 600000; onTriggered: p.sweep() }
    function sweep() {
        if (swept || !Api.configured)
            return;
        swept = true;
        sweepPaused = false;
        sweepAgain = false; // the list it asks for has the songs added
        cheap(function (ok) {
            if (!ok)
                return later();
            Api.allSongs(sweepThrough);
        });
    }
    function cheap(cb) {
        Api.metered(function (paid) { cb(!paid || settings.mobileData); });
    }
    function later() {
        swept = false;
        sweepLeft = 0;
        sweepPaused = true;
        sweepWait.restart();
    }
    readonly property Connections mobileAllowed: Connections {
        target: p.settings
        function onMobileDataChanged() {
            if (p.settings.mobileData && p.sweepPaused)
                p.sweep();
            if (p.settings.mobileData)
                Api.resumePins(); // the pins that waited for Wi-Fi
        }
    }
    // Pins download on mobile data only when this allows it too.
    readonly property Binding pinsOnMobile: Binding { target: Api; property: "mobileData"; value: p.settings.mobileData }
    function sweepThrough(all) {
        const todo = all.filter(function (t) { return sung[t.id] === undefined; });
        const found = {};
        // Saved now and then (not at each song): what the songs played taught wins. Then
        // the network is asked again: on mobile data now, the rest waits.
        const save = function () {
            const m = Object.assign({}, found, sung);
            settings.sung = JSON.stringify(m);
            sung = m;
            cheap(function (ok) {
                if (!ok && todo.length) {
                    todo.length = 0;
                    later();
                }
            });
        };
        const step = function () {
            const t = todo.shift();
            if (t)
                Api.lyricsOnServer(t.id, function (kind) {
                    if (kind !== null)
                        found[t.id] = kind;
                    sweepLeft = Math.max(0, sweepLeft - 1); // 0 at once when put off
                    if (sweepLeft % 100 === 0)
                        save();
                    if (sweepLeft === 0 && sweepAgain && !sweepPaused) {
                        swept = false;
                        sweep();
                    }
                    step();
                });
        };
        sweepLeft = todo.length;
        for (let k = 0; k < 4; k++) // 4 at a time
            step();
    }
    function settle(id, kind) {
        learn(id, kind);
        if (karaoke && kind !== "synced")
            next();
        else
            scout();
    }

    // Follow the default output: the engine's sink names no device, so the
    // sound server moves the stream to each new default (speaker -> Bluetooth
    // car). A MediaDevices object (a type to create, not a singleton) tells
    // each change, for the name and the pause below.
    property string outputName: ""
    readonly property MediaDevices devices: MediaDevices {
        onDefaultAudioOutputChanged: p.followOutput(defaultAudioOutput,
            audioOutputs.map(function (d) { return d.description; }))
    }
    // The output we played on is gone (headset off, car out of reach): pause,
    // as a phone does, rather than go on through the speaker. A new output
    // that takes over (a headset connects) is followed, still playing.
    function outputLost(was, outputs) {
        return was !== "" && outputs.indexOf(was) < 0;
    }
    function followOutput(device, outputs) {
        const was = outputName;
        outputName = device.description;
        if (outputLost(was, outputs) && playing)
            media.pause(); // first, so no note goes out of the speaker
    }
    // The player: Go's C engine (player_engine.c, GStreamer), mirrored. Commands go to Go
    // as JSON (playerCmd), state comes back through command() (playerState/playerTrack/
    // playerError). The enum ints are QMediaPlayer's (miqt qt6/multimedia: Stopped0/
    // Playing1/Paused2; NoMedia0/Loading1/Loaded2/Stalled3/Buffering4/Buffered5/
    // EndOfMedia6/Invalid7), so MediaPlayer's names read them.
    readonly property QtObject media: QtObject {
        property string source: ""
        property string nextUri: ""
        property int position: 0
        property int duration: 0
        property int playbackState: MediaPlayer.StoppedState
        property int mediaStatus: MediaPlayer.NoMedia
        // The engine took the next song on its own: its uri becomes ours without asking
        // the engine to load it again (onTrackChanged).
        property bool adopting: false
        // A seek in flight: the engine's next push may still carry the pre-seek position (sent
        // before the seek took). Hold the seeked position until a push lands near it.
        property int seekTarget: -1
        property real seekAt: 0
        signal errorOccurred(int error, string errorString)
        signal trackChanged(string uri) // the gapless splice happened

        function play() { p.playerCmd({ action: "play" }); }
        function pause() { p.playerCmd({ action: "pause" }); }
        function stop() { p.playerCmd({ action: "stop" }); }
        function setPosition(ms) {
            const to = Math.round(ms); // the bridge's ms is an integer; the slider's value is a real
            position = to; // shows at once; the engine confirms
            seekTarget = to;
            seekAt = Date.now();
            p.playerCmd({ action: "seek", ms: to });
        }
        onSourceChanged: {
            seekTarget = -1; // a new song: any seek in flight is gone
            position = 0; // and the last one's place and length, until the engine tells
            duration = 0;
            if (adopting)
                return;
            p.playerCmd(source === "" ? { action: "stop" } : { action: "setUri", uri: source, rg: p.rgModeFor(index) });
        }
        onPositionChanged: p.tick()
        onDurationChanged: p.albumLyrics()
        onPlaybackStateChanged: {
            if (playbackState === MediaPlayer.PausedState)
                p.settings.position = position;
            p.report(false, false);
        }
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.EndOfMedia)
                p.ended();
            else if (p.resumeAt > 0 && (mediaStatus === MediaPlayer.LoadedMedia || mediaStatus === MediaPlayer.BufferedMedia)) {
                setPosition(p.resumeAt);
                p.resumeAt = 0;
            }
        }
        onErrorOccurred: { p.going = false; p.report(false, false); p.failed(); }
        onTrackChanged: function (uri) {
            adopting = true;
            source = uri;
            adopting = false;
            p.spliced(uri);
        }
    }

    onQueueChanged: {
        settings.queue = JSON.stringify(queue);
        refreshNext();
        syncSoon();
    }
    onOriginalChanged: settings.original = original ? JSON.stringify(original) : ""
    onIndexChanged: {
        settings.index = index;
        refreshNext();
        syncSoon();
    }
    Component.onCompleted: {
        outputName = devices.defaultAudioOutput.description;
        restore();
        Qt.callLater(pullQueue); // once the UI named this device (Api.client)
    }
    function restore() {
        let q = [];
        try {
            q = JSON.parse(settings.queue);
        } catch (e) {}
        if (!Array.isArray(q) || settings.index < 0 || settings.index >= q.length || settings.server !== Api.settings.url)
            return;
        let o = null;
        try {
            o = settings.original ? JSON.parse(settings.original) : null;
        } catch (e) {}
        const at = settings.position;
        queue = q;
        original = o;
        index = settings.index;
        settings.position = at;
        restored = true;
        pushed = queueKey(); // saved last run: not sent again over a newer one from another device
    }

    // Play list from song i. Shuffle on: from i (a random one when none is given) and the
    // rest in a random order, as SPlayer-Next.
    function play(list, i) {
        settings.karaoke = false; // a song chosen plays, lyrics or not (karaoke: playKaraoke)
        original = null;
        queue = list.slice();
        index = i === undefined ? (settings.shuffle ? Math.floor(Math.random() * list.length) : 0) : i;
        if (settings.shuffle)
            mix(index);
        load();
    }
    function mixed(list) {
        const l = list.slice();
        for (let k = l.length - 1; k > 0; k--) {
            const j = Math.floor(Math.random() * (k + 1));
            [l[k], l[j]] = [l[j], l[k]];
        }
        return l;
    }
    // The shuffle button left as it is.
    function playMixed(list) {
        play(mixed(list), 0);
    }
    function mix(i) {
        if (queue.length === 0)
            return;
        if (!original)
            original = queue.slice();
        queue = [queue[i]].concat(mixed(queue.filter(function (t, k) { return k !== i; })));
        index = 0;
    }
    function toggleShuffle() {
        settings.shuffle = !settings.shuffle;
        report(false, false);
        if (settings.shuffle) {
            mix(Math.max(index, 0));
        } else if (original) {
            const id = current ? current.id : "";
            queue = original;
            original = null;
            index = Math.max(0, queue.findIndex(function (t) { return t.id === id; }));
        }
    }
    function enqueue(list) {
        queue = queue.concat(list);
        if (original)
            original = original.concat(list);
        if (index < 0)
            play(queue, 0);
    }
    function removeAt(i) {
        if (i < 0 || i >= queue.length)
            return;
        const playing = i === index;
        const q = queue.slice();
        const gone = q.splice(i, 1)[0];
        queue = q;
        if (original)
            original = original.filter(function (t) { return t !== gone; });
        if (i < index)
            index--;
        else if (playing) {
            if (index < queue.length)
                load();
            else { // it was the last: stop
                going = false;
                media.stop();
                media.source = "";
                index = -1;
            }
        }
    }
    function move(from, to) {
        to = Math.max(0, Math.min(queue.length - 1, to));
        if (from === to || from < 0 || from >= queue.length)
            return;
        const q = queue.slice();
        q.splice(to, 0, q.splice(from, 1)[0]);
        let i = index;
        if (i === from)
            i = to;
        else if (from < i && to >= i)
            i--;
        else if (from > i && to <= i)
            i++;
        queue = q;
        index = i;
    }
    function playAlbum(item) {
        Api.getAlbum(item.albumId || item.id, function (a, tracks) {
            if (tracks.length > 0)
                play(tracks, Math.max(0, tracks.findIndex(function (t) { return t.id === item.id; })));
        });
    }
    function playArtist(albums) {
        const songs = new Array(albums.length);
        let left = albums.length;
        albums.forEach(function (a, i) {
            Api.getAlbum(a.id, function (x, tracks) {
                songs[i] = tracks;
                if (--left === 0)
                    play([].concat.apply([], songs), 0);
            });
        });
    }
    function saveQueue(name, cb) {
        Api.createPlaylist(name.trim(), queue.map(function (t) { return t.id; }), cb);
    }

    // ---- The queue shared with the other devices, through Navidrome's play queue: saved
    // on pause, on a new song (2 s after the last skip or seek), every 30 s while playing,
    // and when the app goes to the background or quits. The other device's is taken at
    // start and when the app comes back while nothing plays. The play order is shared
    // (shuffled if so), with the song's place in it; the order before shuffle stays here.
    property string pushed: "" // the queue last saved or taken: the same is not saved again
    function queueKey() {
        return queue.map(function (t) { return t.id; }).join() + "|" + index + "|" + Math.floor(Math.max(0, position) / 1000);
    }
    readonly property Timer syncWait: Timer { interval: 2000; onTriggered: p.pushQueue(false) }
    readonly property Timer syncTick: Timer {
        interval: 30000
        repeat: true
        running: p.playing && p.settings.syncQueue
        onTriggered: p.pushQueue(false)
    }
    function syncSoon() {
        if (settings.syncQueue)
            syncWait.restart();
    }
    onPausedChanged: if (paused) pushQueue(false)
    readonly property Connections appState: Connections {
        target: Qt.application
        function onStateChanged() {
            if (Qt.application.state === Qt.ApplicationActive)
                p.pullQueue();
            else
                p.pushQueue(false);
        }
        function onAboutToQuit() { p.pushQueue(true); }
    }
    // now: at quit, sent before it returns.
    function pushQueue(now) {
        syncWait.stop();
        if (!settings.syncQueue || !Api.configured || !current)
            return; // never an empty queue: Navidrome would delete the saved one
        const key = queueKey();
        if (key === pushed)
            return;
        pushed = key;
        Api.savePlayQueue(queue.map(function (t) { return t.id; }), index, position, function (e) {
            if (e && p.pushed === key)
                p.pushed = ""; // tried again next time
        }, now);
    }
    // Navidrome's queue, taken when another device saved it since the last one seen here
    // (its "changed" is the server's clock, only compared with itself), and only while
    // nothing plays: it shows paused, as the last run's queue (restore).
    function pullQueue() {
        if (!settings.syncQueue || !Api.configured || playing || going)
            return;
        Api.playQueue(function (q) {
            if (!q || !q.tracks.length || q.changed === "" || q.changed === settings.queueStamp || playing || going)
                return;
            settings.queueStamp = q.changed;
            const same = q.tracks.map(function (t) { return t.id; }).join() + "|" + q.index + "|" + Math.floor(q.position / 1000) === pushed;
            if (q.changedBy !== Api.client && !same && q.index >= 0 && q.index < q.tracks.length)
                adopt(q);
        });
    }
    function adopt(q) {
        if (media.source.toString() !== "") { // paused on a song: let it go
            going = false;
            media.stop();
            media.source = "";
        }
        lyrics = [];
        lyricsSynced = false;
        resumeAt = 0;
        original = null;
        settings.server = Api.settings.url;
        queue = q.tracks;
        index = q.index;
        settings.position = q.position;
        restored = true;
        pushed = queueKey();
        report(false, false);
    }
    function clear() {
        going = false;
        media.stop();
        media.source = "";
        restored = false;
        queue = [];
        original = null;
        index = -1;
        lyrics = [];
    }
    function jump(i) {
        index = i;
        load();
    }

    function load() {
        if (!current)
            return;
        restored = false;
        settings.server = Api.settings.url;
        settings.position = resumeAt;
        going = true;
        media.source = Api.stream(current.id);
        media.play();
        welcome();
        refreshNext();
    }
    // What each song gets once it plays: history, scrobble, lyrics, MPRIS, cover, and the
    // next song downloaded (load: asked for; spliced: the engine already plays it).
    function welcome() {
        remember(current);
        scrobbled = false;
        Api.scrobble(current.id, false); // now playing
        lyrics = [];
        lyricsSynced = false;
        const id = current.id;
        albumLookup = false;
        if (early && early.id === id) { // looked up while the last one played
            lyricsSynced = true;
            lyrics = early.lines;
            early = null;
            settle(id, "synced");
        } else
            Api.lyrics(current, function (lines, synced) {
                if (current && current.id === id) {
                    lyricsSynced = synced;
                    lyrics = lines;
                    albumLookup = lines.length === 0;
                    if (!albumLookup)
                        settle(id, kindOf(lines, synced));
                    albumLyrics();
                }
            });
        report(true, false);
        lookCover();
        const next = nextSong(); // the next song, downloaded once this one is there
        if (next && next.id !== id)
            cheap(function (ok) {
                if (ok)
                    Api.ahead(next.id, id);
            });
    }
    // The engine spliced to the next song at this one's true end (about-to-finish): the
    // queue advances here, not at EndOfMedia — that comes only at the queue's end now.
    function spliced(uri) {
        if (!current)
            return;
        if (!scrobbled)
            Api.scrobble(current.id, true);
        // The uri may repeat an earlier id (queue [A,B,A]): take the first occurrence
        // AFTER the current index, then wrap to the start — not the first ever, which
        // would loop the queue and never reach its end.
        let i = -1;
        for (let k = index + 1; k < queue.length && i < 0; k++)
            if (Api.stream(queue[k].id) === uri)
                i = k;
        for (let k = 0; k <= index && i < 0; k++)
            if (Api.stream(queue[k].id) === uri)
                i = k;
        if (i < 0)
            i = ahead(index + 1);
        if (i < 0 || i >= queue.length)
            return;
        index = i;
        settings.position = 0; // the new song starts at its beginning
        welcome();
    }
    // The song to splice to when this one ends ("" = none: the engine stops, or repeat
    // one replays). Always sent: a new load re-arms it even when the uri is unchanged.
    function refreshNext() {
        // Repeat one replays this song at its end (a fresh load); it does not splice forward.
        const next = repeat === "one" ? null : nextSong();
        const uri = next && current && next.id !== current.id ? Api.stream(next.id) : "";
        media.nextUri = uri; // the mirror keeps it, so the host tests read it
        playerCmd({ action: "setNextUri", uri: uri, rg: uri === "" ? 0 : rgModeFor(queue.indexOf(next)) });
    }
    // ReplayGain mode for the song at queue index i: off, or album gain when a
    // neighbour in the queue is the same album (auto mode), else track gain.
    // Songs without an album never match each other.
    function rgModeFor(i) {
        if (!settings.replayGain || i < 0 || i >= queue.length)
            return 0;
        const s = queue[i];
        const album = s.albumId !== "" &&
            ((i > 0 && queue[i - 1].albumId === s.albumId) ||
             (i + 1 < queue.length && queue[i + 1].albumId === s.albumId));
        return album ? 2 : 1;
    }
    // The setting applies live to the song playing; the next one is re-armed
    // with its own mode. At start the saved pre-amp reaches the engine too.
    readonly property bool replayGain: settings.replayGain
    onReplayGainChanged: applyRg()
    readonly property real rgPreamp: settings.rgPreamp
    onRgPreampChanged: applyRg()
    function applyRg() {
        playerCmd({ action: "setRg", rg: rgModeFor(index), preamp: settings.rgPreamp });
        refreshNext();
    }
    // A command to the engine (Go routes cmd "player"); nonce: a new value each
    // time, so the bridge always sees a change (as report and the volume commands).
    function playerCmd(a) {
        if (bridge)
            bridge.objectName = JSON.stringify(Object.assign({ cmd: "player", nonce: Math.random() }, a));
    }

    property real backdropSide: 1000
    onBackdropSideChanged: lookCover()
    function lookCover() {
        if (current && !current.cover)
            Theme.coverFile = ""; // no cover: Go is not asked, the last song's goes
        if (bridge && current)
            bridge.objectName = JSON.stringify({ coverUrl: Api.cover(current.cover, 128), side: backdropSide, nonce: Math.random() });
    }

    // No lyrics found by name: try the album on LRCLIB by exact length, once the player
    // knows it.
    property bool albumLookup: false
    function albumLyrics() {
        if (!albumLookup || media.duration <= 0 || !current)
            return;
        albumLookup = false;
        const id = current.id;
        Api.albumLyrics(current, media.duration, function (lines, synced) {
            if (!current || current.id !== id)
                return;
            if (lines.length) {
                lyricsSynced = synced;
                lyrics = lines;
            }
            settle(id, kindOf(lines, synced));
        });
    }

    function ended() {
        if (!scrobbled && current)
            Api.scrobble(current.id, true);
        if (repeat === "one") { // reload from the start: rgvolume clears its gain at EOS,
            // and a seek back into the same stream never re-sends the tags — the second
            // play would run at full volume. A fresh load brings the tags (and gain) again.
            scrobbled = false;
            playerCmd({ action: "setUri", uri: media.source, rg: rgModeFor(index) });
        } else {
            next();
        }
    }
    function next() {
        const i = ahead(index + 1);
        if (i < queue.length) {
            index = i;
            load();
        } else if (repeat === "all" && queue.length > 0) {
            index = 0;
            if (settings.shuffle && queue.length > 1) { // a new order; the last song not again at once
                mix(queue.length - 1);
                index = 1;
            }
            load();
        } else {
            going = false;
            media.stop();
        }
    }
    function cycleRepeat() {
        repeat = repeat === "off" ? "all" : repeat === "all" ? "one" : "off";
    }
    function previous() {
        if (position > 3000 || index <= 0)
            seek(0);
        else {
            index--;
            load();
        }
    }
    function toggle() {
        if (playing)
            media.pause();
        else if (media.source.toString() === "") {
            if (restored) // where it stopped last time
                resumeAt = settings.position;
            load();
        }
        else
            media.play();
    }
    function seek(ms) {
        syncSoon();
        if (restored) { // not loaded: where it will start
            settings.position = Math.max(0, Math.min(ms, duration));
            return;
        }
        const to = Math.max(0, Math.min(ms, duration));
        media.setPosition(to);
        report(false, true);
    }
    // The speaker button: the stream's own mute (Go), which keeps the level.
    function toggleMute() {
        if (systemVolume && bridge)
            bridge.objectName = JSON.stringify({ toggleMute: true, nonce: Math.random() });
    }
    function setVolume(v) {
        if (!systemVolume)
            return report(false, false); // MPRIS keeps showing full
        settings.volume = Math.max(0, Math.min(1, v));
        if (systemVolume && bridge)
            bridge.objectName = JSON.stringify({ setVolume: settings.volume, nonce: Math.random() });
        report(false, false);
    }
    // 5 % a notch; a touchpad by its smaller steps.
    function wheelVolume(e) {
        setVolume(settings.volume + e.angleDelta.y / 120 * 0.05);
    }
    function toggleStar() {
        if (current)
            setStarred(current.id, !current.starred);
    }
    function setStarred(id, on) {
        // New objects: a binding on current (the heart) sees the change.
        // A track list may have changed the shared object already: check the id only.
        const mark = function (t) { return t.id === id ? Object.assign({}, t, { starred: on }) : t; };
        if (queue.some(function (t) { return t.id === id; }))
            queue = queue.map(mark);
        if (original)
            original = original.map(mark);
        Api.star(id, on);
        liked(id, on);
    }

    function tick() {
        if (current && !scrobbled && duration > 0 && (position > duration / 2 || position > 240000)) {
            Api.scrobble(current.id, true);
            scrobbled = true;
        }
        if (Math.abs(position - lastReport) >= 1000)
            report(false, false);
        if (playing && Math.abs(position - settings.position) >= 10000)
            settings.position = position;
    }

    function report(withTrack, seeked) {
        lastReport = position;
        if (!bridge)
            return;
        const state = {
            // From the player itself: in onPlaybackStateChanged, playing is not updated yet
            // (a pause said "Playing", and MPRIS, the lock screen, kept showing ||).
            status: media.playbackState === MediaPlayer.StoppedState && going ? "Playing" : ["Stopped", "Playing", "Paused"][media.playbackState],
            canPlay: Api.configured, // not connected yet: nothing to play
            shuffle: settings.shuffle,
            loop: ({ off: "None", all: "Playlist", one: "Track" })[repeat],
            position: position * 1000,
            volume: systemVolume ? settings.volume : 1,
            seeked: seeked,
            nonce: Math.random()
        };
        if (withTrack && current && !restored) // restored: not played yet in this run
            state.track = {
                id: current.id, title: current.title, artist: current.artist, album: current.album,
                art: Api.cover(current.cover, 512), length: current.duration * 1000000
            };
        bridge.objectName = JSON.stringify(state);
    }

    // The covers of the last 3 albums played, for the Sailfish home screen's card while
    // nothing plays (as the media player's); the server's newest albums fill in until 3
    // were played.
    property var serverCovers: []
    function recentArt() {
        // One per album: its songs can each have their own cover id.
        const keys = [], art = [];
        const all = history.map(function (s) { return [s.albumId || s.cover, s.cover]; })
            .concat(serverCovers.map(function (c) { return [c, c]; }));
        for (let i = 0; i < all.length && art.length < 3; i++)
            if (all[i][1] && keys.indexOf(all[i][0]) < 0) {
                keys.push(all[i][0]);
                art.push(Api.cover(all[i][1], 512));
            }
        return art;
    }
    function lookServerCovers() {
        if (Api.configured)
            Api.albumList("newest", 3, 0, function (l) {
                serverCovers = l.map(function (a) { return a.cover; });
            });
    }
    onBridgeChanged: {
        lookServerCovers();
        sweep();
        applyRg(); // the saved ReplayGain setting reaches the engine
    }
    readonly property Connections apiConfigured: Connections {
        target: Api
        function onConfiguredChanged() {
            p.lookServerCovers();
            p.sweep();
            p.pullQueue();
        }
    }

    // Home's plays, a tap each: starting names the one asked for until its songs come (a big
    // library takes seconds for karaoke), so Home shows it at work; nothing(what): none came.
    property string starting: ""
    signal nothing(string what)
    // A song that could not play (Navidrome gone, a broken file): said, so silence does not
    // look like a dead server (the player bar; on the phone a notification, as Jolla's).
    signal failed()
    function begin(what, ask, go) {
        starting = what;
        ask(function (l) {
            if (p.starting === what)
                p.starting = "";
            if (l.length)
                go(l);
            else
                p.nothing(what);
        });
    }
    function lucky() {
        begin("lucky", function (cb) { Api.randomSongs(50, cb); }, function (l) { p.play(l, 0); });
    }
    function radio() {
        begin("radio", function (cb) { Api.randomSongs(500, cb); }, function (l) { p.play(l, 0); });
    }
    function favorites() {
        begin("favorites", Api.starredSongs, playMixed);
    }
    // then: once it plays (the lyrics shown, on each UI its way).
    function sing(then) {
        begin("karaoke", Api.allSongs, function (l) {
            p.playKaraoke(l);
            if (then)
                then();
        });
    }
    function command(c) {
        switch (c.cmd) {
        case "play": // nothing queued nor restored (a headset, the lock screen): 50 random songs
        case "playPause":
            if (!current)
                lucky();
            else if (c.cmd === "playPause" || !playing)
                toggle();
            break;
        case "coverColor": // the song's colours (color.go): only for the song still playing
            if (current && c.url === Api.cover(current.cover, 128)) {
                Theme.seed = c.color;
                Theme.wash = c.wash || "";
                Theme.flow = c.flow || "";
                Theme.coverFile = c.file || "";
            }
            break;
        case "pause": media.pause(); break;
        case "stop": going = false; media.stop(); break;
        case "next": next(); break;
        case "previous": previous(); break;
        case "seek": seek(position + c.offset / 1000); break;
        case "setPosition": seek(c.position / 1000); break;
        case "volume": setVolume(c.value); break;
        case "like": toggleStar(); break;
        case "repeat": cycleRepeat(); break;
        case "shuffle": toggleShuffle(); break;
        // From MPRIS: shell widgets, playerctl.
        case "setShuffle": if (c.value !== settings.shuffle) toggleShuffle(); break;
        case "setLoop": repeat = ({ None: "off", Playlist: "all", Track: "one" })[c.value] || repeat; break;
        case "lucky": lucky(); break;
        case "systemVolume": // Go: the volume is the stream's (available, then each change), or the system's alone
            systemVolume = c.available !== false;
            if (c.value !== undefined) {
                settings.volume = c.value;
                report(false, false);
            }
            break;
        case "karaoke": sing(); break;
        // The engine's state (Go): the mirror shows it; its signals do the rest.
        case "playerState":
            media.duration = c.duration;
            // A stale push (the pre-seek position, still in flight) must not snap the bar back:
            // keep the seeked position until a push lands near it, or a moment passes.
            if (media.seekTarget < 0
                    || Math.abs(c.position - media.seekTarget) <= 1000
                    || Date.now() - media.seekAt > 1000) {
                media.seekTarget = -1;
                media.position = c.position;
            }
            media.mediaStatus = c.mediaStatus;
            media.playbackState = c.playbackState;
            break;
        case "playerTrack": // the gapless splice: the engine plays the next song already
            media.trackChanged(c.uri);
            break;
        case "playerError":
            media.errorOccurred(c.code, c.errorString);
            break;
        }
    }
}
