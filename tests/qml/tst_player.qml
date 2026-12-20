import QtQuick
import QtTest
import QtMultimedia
import "../../qml"

TestCase {
    name: "Player"

    function initTestCase() {
        Qt.application.organization = "ryugin-tests";
        Qt.application.domain = "tests";
    }
    Mock { id: mock }
    QtObject {
        id: fakeBridge
        objectName: ""
        property string last: "" // the last message for Go, not for the engine
        property var cmds: [] // every engine command, in order
        onObjectNameChanged: {
            const m = fakeBridge.objectName;
            if (m !== "") {
                const j = JSON.parse(m);
                if (j.cmd !== "player")
                    last = m;
                else
                    cmds.push(j);
            }
        }
    }
    QtObject { id: heart; property bool liked: Player.current !== null && Player.current.starred }

    function tracks(n) {
        const l = [];
        for (let i = 0; i < n; i++)
            l.push({ id: "s" + i, title: "T" + i, artist: "A", album: "Green", albumId: "a", artistId: "ar1", cover: "c", duration: 200, starred: false, number: i + 1 });
        return l;
    }
    function init() {
        mock.connect();
        Player.repeat = "off";
        Player.settings.karaoke = false;
        Player.settings.replayGain = false;
        Player.settings.rgPreamp = 0;
        Player.bridge = null;
        fakeBridge.cmds = [];
        Player.media.seekTarget = -1; // a seek in flight must not leak into the next test
        Player.media.playbackState = MediaPlayer.StoppedState; // nor the engine's last state (no Go here)
        Player.media.mediaStatus = MediaPlayer.NoMedia;
        Player.systemVolume = true; // the desktop with pactl (Go)
        Player.play(tracks(3), 0);
    }

    // ---- History: each song played goes first, once, at most 20, kept in the settings.
    function test_history() {
        Player.settings.history = "[]";
        Player.history = [];
        const l = tracks(25);
        Player.play(l, 0);
        Player.jump(1);
        Player.jump(0);
        compare(Player.history.map(function (s) { return s.id; }), ["s0", "s1"]);
        compare(JSON.parse(Player.settings.history).length, 2);
        for (let i = 0; i < 25; i++)
            Player.jump(i);
        compare(Player.history.length, 20);
        compare(Player.history[0].id, "s24");
    }

    // ---- Output: the one we played on gone (headset off) pauses; a new one is followed.
    function test_output_lost() {
        compare(Player.outputLost("Q.1513", ["Speaker"]), true);
        compare(Player.outputLost("Speaker", ["Speaker", "Q.1513"]), false);
        compare(Player.outputLost("", ["Speaker"]), false);
        const d = Player.devices.defaultAudioOutput;
        Player.outputName = "Q.1513";
        Player.followOutput(d, [d.description]);
        compare(Player.outputName, d.description);
        verify(!Player.playing);
    }

    function test_play_copies_the_list() {
        const l = tracks(3);
        Player.play(l, 1);
        compare(Player.index, 1);
        compare(Player.current.id, "s1");
        l.push({ id: "x" });
        compare(Player.queue.length, 3);
    }

    function test_remove_from_queue() {
        Player.play(tracks(4), 2);
        Player.removeAt(0); // before the playing one
        compare(Player.queue.length, 3);
        compare(Player.current.id, "s2");
        Player.removeAt(1); // the playing one: the next plays
        compare(Player.current.id, "s3");
        Player.removeAt(1); // the last, playing: it stops
        compare(Player.queue.length, 1);
        compare(Player.index, -1);
        Player.removeAt(5); // out of range: nothing
        compare(Player.queue.length, 1);
    }

    function test_clear_queue() {
        Player.clear();
        compare(Player.queue.length, 0);
        compare(Player.index, -1);
        compare(Player.current, null);
    }

    function test_next_and_end() {
        Player.next();
        compare(Player.index, 1);
        Player.next();
        compare(Player.index, 2);
        Player.next(); // end, repeat off: stays
        compare(Player.index, 2);
    }

    function test_repeat_all_wraps() {
        Player.repeat = "all";
        Player.jump(2);
        Player.next();
        compare(Player.index, 0);
    }

    function test_repeat_one_replays_on_end() {
        Player.bridge = fakeBridge;
        Player.repeat = "one";
        Player.jump(1);
        fakeBridge.cmds = [];
        Player.ended();
        compare(Player.index, 1);
        const u = fakeBridge.cmds.filter(function (c) { return c.action === "setUri"; });
        compare(u.length, 1, "repeat one reloads the stream so its tags arrive again");
        compare(u[0].uri, Player.media.source);
        verify(!fakeBridge.cmds.some(function (c) { return c.action === "seek"; }),
            "no seek after EOS: rgvolume resets there and a seek never re-sends the tags");
    }

    function test_cycle_repeat() {
        compare(Player.repeat, "off");
        Player.cycleRepeat();
        compare(Player.repeat, "all");
        Player.cycleRepeat();
        compare(Player.repeat, "one");
        Player.cycleRepeat();
        compare(Player.repeat, "off");
    }

    function test_previous() {
        Player.jump(2);
        Player.previous(); // at the start of a song: the one before
        compare(Player.index, 1);
        Player.jump(0);
        Player.previous(); // first song: stays
        compare(Player.index, 0);
    }

    function ids() { return Player.queue.map(function (t) { return t.id; }).join(); }

    // ---- Shuffle, as SPlayer-Next: a mode, off by default.
    function test_shuffle_off_by_default() {
        compare(Player.settings.shuffle, false);
        Player.play(tracks(5), 2);
        compare(ids(), "s0,s1,s2,s3,s4", "off: the list's order");
        compare(Player.index, 2);
    }
    function test_shuffle_on_then_off() {
        Player.play(tracks(20), 4);
        Player.toggleShuffle();
        verify(Player.settings.shuffle);
        compare(Player.index, 0, "the playing song first");
        compare(Player.current.id, "s4");
        compare(Player.queue.map(function (t) { return t.id; }).sort().join(), tracks(20).map(function (t) { return t.id; }).sort().join(), "every song kept");
        Player.next();
        const id = Player.current.id;
        Player.toggleShuffle();
        verify(!Player.settings.shuffle);
        compare(ids(), tracks(20).map(function (t) { return t.id; }).join(), "off: the order back");
        compare(Player.current.id, id, "at the playing song");
    }
    function test_shuffle_on_mixes_a_list() {
        try {
            Player.settings.shuffle = true;
            Player.play(tracks(20));
            compare(Player.queue.length, 20);
            Player.play(tracks(20), 7); // a song picked in a list: it plays first, the rest mixed
            compare(Player.current.id, "s7");
            compare(Player.index, 0);
        } finally {
            Player.toggleShuffle();
        }
    }
    function test_shuffle_new_order_on_repeat() {
        Player.repeat = "all";
        Player.play(tracks(3), 0);
        Player.toggleShuffle();
        try {
            Player.jump(2);
            const last = Player.current.id;
            Player.next(); // the end: again, in a new order
            compare(Player.index, 1);
            compare(Player.queue[0].id, last, "the last song not again at once");
        } finally {
            Player.toggleShuffle();
        }
    }

    function test_enqueue() {
        Player.enqueue(tracks(2));
        compare(Player.queue.length, 5);
        compare(Player.index, 0);
        Player.play([], 0);
        Player.index = -1;
        Player.enqueue(tracks(2));
        compare(Player.index, 0);
    }

    function test_volume_is_clamped() {
        Player.setVolume(1.5);
        compare(Player.settings.volume, 1);
        Player.setVolume(-1);
        compare(Player.settings.volume, 0);
        Player.setVolume(0.8);
    }

    function test_mpris_commands() {
        Player.command({ cmd: "next" });
        compare(Player.index, 1);
        Player.command({ cmd: "previous" });
        compare(Player.index, 0);
        Player.command({ cmd: "volume", value: 0.3 });
        compare(Player.settings.volume, 0.3);
        Player.setVolume(0.8);
        Player.command({ cmd: "unknown" }); // ignored
    }

    function test_star_toggles_and_tells_the_server() {
        mock.calls(true);
        Player.toggleStar();
        verify(Player.current.starred);
        tryVerify(function () { return mock.called("star", "id=s0"); }, 5000);
        Player.toggleStar();
        verify(!Player.current.starred);
        tryVerify(function () { return mock.called("unstar", "id=s0"); }, 5000);
    }

    // The queue edited: a song moved (the playing one plays on), the queue saved as a playlist.
    function test_queue_move_and_save() {
        const ids = function () { return Player.queue.map(function (t) { return t.id; }).join(" "); };
        const before = ids(), playing = Player.current.id;
        Player.move(0, 2);
        compare(Player.current.id, playing, "the playing song plays on");
        Player.move(2, 0);
        compare(ids(), before);
        Player.move(Player.queue.length - 1, 0);
        compare(Player.current.id, playing);
        Player.move(0, Player.queue.length - 1);
        compare(ids(), before);
        Player.move(0, 0); // no move
        compare(ids(), before);
        mock.calls(true);
        const spy = Qt.createQmlObject("import QtTest; SignalSpy { signalName: 'playlistsChanged' }", this);
        spy.target = Api;
        Api.createPlaylist("Night", ["s0", "s1"]);
        tryVerify(function () { return mock.called("createPlaylist", "name=Night&songId=s0&songId=s1"); }, 5000);
        tryCompare(spy, "count", 1);
        Api.deletePlaylist("p1");
        tryVerify(function () { return mock.called("deletePlaylist", "id=p1"); }, 5000);
        tryCompare(spy, "count", 2);
        // Added at the end, renamed: by updatePlaylist, the signal once Navidrome said yes.
        Api.addToPlaylist("p1", ["s2"]);
        tryVerify(function () { return mock.called("updatePlaylist", "playlistId=p1&songIdToAdd=s2"); }, 5000);
        tryCompare(spy, "count", 3);
        Api.renamePlaylist("p1", " Night ");
        tryVerify(function () { return mock.called("updatePlaylist", "playlistId=p1&name=Night"); }, 5000);
        tryCompare(spy, "count", 4);
        // Taken out by its place, only when the playlist is still the one shown.
        let err = null;
        Api.removeFromPlaylist("p1", 1, ["s0", "s1", "s2"], function (e) { err = e; });
        tryVerify(function () { return err !== null; }, 5000);
        compare(err, "");
        verify(mock.called("updatePlaylist", "playlistId=p1&songIndexToRemove=1"));
        mock.calls(true);
        err = null;
        Api.removeFromPlaylist("p1", 0, ["s1", "s0", "s2"], function (e) { err = e; });
        tryVerify(function () { return err !== null; }, 5000);
        verify(err !== "", "changed elsewhere: not taken out");
        verify(!mock.called("updatePlaylist"));
        // A failed load is an error, not an empty playlist; no signal for a failure.
        const signals = spy.count;
        let got = null;
        Api.getPlaylist("gone", function (l, e) { got = { songs: l.length, e: e }; });
        tryVerify(function () { return got !== null; }, 5000);
        verify(got.e !== null && got.e !== "", "an error");
        err = null;
        Api.removeFromPlaylist("gone", 0, [], function (e) { err = e; });
        tryVerify(function () { return err !== null; }, 5000);
        verify(err !== "");
        verify(!mock.called("updatePlaylist", "playlistId=gone"));
        wait(100);
        compare(spy.count, signals, "no signal for a failure");
        spy.destroy();
    }

    function test_now_playing_is_scrobbled() {
        mock.calls(true);
        Player.jump(1);
        tryVerify(function () { return mock.called("scrobble", "id=s1&submission=false"); }, 5000);
    }

    function test_ended_scrobbles_the_play() {
        mock.calls(true);
        Player.ended();
        tryVerify(function () { return mock.called("scrobble", "id=s0&submission=true"); }, 5000);
        compare(Player.index, 1);
    }

    function test_lyrics_load_with_the_track() {
        Player.jump(0); // s0 has synced lyrics on the mock
        tryCompare(Player, "lyricsSynced", true, 5000);
        compare(Player.lyrics.length, 3);
        Player.jump(2); // s2 has none
        tryVerify(function () { return Player.lyrics.length === 0; }, 5000);
        compare(Player.lyricsSynced, false);
    }

    // ---- Karaoke: songs without synced lyrics are learnt and passed over; those looked up
    // ahead play at once with theirs.
    function forget() {
        Player.settings.sung = "{}";
        Player.sung = {};
        Player.early = null;
    }
    function test_karaoke_learns_and_skips() {
        forget();
        Player.play(tracks(3), 0);
        Player.settings.karaoke = true;
        Player.scout();
        tryVerify(function () { return Player.sung.s0 === "synced" && Player.sung.s1 === "none" && Player.sung.s2 === "none"; }, 5000);
        compare(JSON.parse(Player.settings.sung).s1, "none");
        Player.next(); // nothing after s0 with lyrics
        compare(Player.index, 0);
        Player.playKaraoke(tracks(3));
        compare(Player.queue.map(function (t) { return t.id; }), ["s0"]);
        Player.play(tracks(3), 1);
        verify(!Player.karaoke, "a song chosen plays, lyrics or not");
        Player.command({ cmd: "karaoke" }); // the menu's: the library's songs to sing
        tryVerify(function () { return Player.karaoke && Player.queue.length > 0; }, 5000);
    }
    function test_sweep_finds_the_songs_with_lyrics() {
        forget();
        Player.swept = false;
        Player.sweep();
        Player.sweep(); // once a run
        tryVerify(function () { return Player.sweepLeft === 0 && Player.sung.s0 === "synced" && Player.sung.s1 === "none" && Player.sung.s2 === "none"; }, 5000);
        compare(JSON.parse(Player.settings.sung).s0, "synced");
    }
    // A scan done: the songs it added are looked at, only them; during a sweep, after it.
    function test_sweep_after_a_scan() {
        forget();
        Player.swept = false;
        Player.sweep();
        tryVerify(function () { return Player.sweepLeft === 0 && Player.sung.s2 === "none"; }, 5000);
        const known = Object.assign({}, Player.sung);
        delete known.s2; // added by the scan
        Player.sung = known;
        mock.calls(true);
        Api.scanned();
        tryVerify(function () { return Player.sung.s2 === "none"; }, 5000, "the song added is looked at");
        compare(mock.calls(true).filter(function (c) { return c.startsWith("getLyricsBySongId?"); }).length, 1, "only it");
        Player.sweepLeft = 3; // a sweep running: the scan waits for its end
        Api.scanned();
        verify(Player.sweepAgain);
        Player.sweepAgain = false;
        Player.sweepLeft = 0;
    }
    // On mobile data, no sweep: tried again later, on Wi-Fi.
    function test_sweep_waits_for_wifi() {
        // init()'s song loads its lyrics (getLyricsBySongId): wait for them before the call
        // log is reset, or that late call reads as the sweep's.
        tryCompare(Player, "lyricsSynced", true, 5000);
        forget();
        mock.calls(true);
        try {
            Api.streamProxy = mock.url + "/?u=";
            mock.meter(true);
            Player.swept = false;
            Player.sweep();
            tryVerify(function () { return Player.sweepWait.running; }, 5000);
            verify(!Player.swept);
            verify(Player.sweepPaused);
            verify(!mock.called("getLyricsBySongId"), "nothing asked on mobile data");
            Player.settings.mobileData = true; // allowed: on at once
            tryVerify(function () { return Player.sung.s0 === "synced"; }, 5000);
            verify(!Player.sweepPaused);
        } finally {
            Player.sweepWait.stop();
            Player.settings.mobileData = false;
            mock.meter(false);
            Api.streamProxy = "";
        }
    }
    // Each song played: the next one is downloaded ahead by Go.
    function test_next_downloaded_ahead() {
        try {
            Api.streamProxy = mock.url + "/?u=";
            mock.calls(true);
            mock.meter(true); // mobile data: not ahead
            Player.play(tracks(3), 0);
            wait(300);
            verify(!mock.called("ahead"));
            mock.meter(false);
            Player.play(tracks(3), 0);
            tryVerify(function () { return mock.called("ahead", "id=s1") && mock.called("ahead", "after=s0"); }, 5000);
        } finally {
            mock.meter(false);
            Api.streamProxy = "";
        }
    }
    function test_karaoke_passes_a_song_without() {
        forget();
        const l = tracks(3);
        l[1].title = "Creek"; // plain lyrics only (no lyrics at all waits for the stream's length)
        Player.play(l, 0);
        Player.settings.karaoke = true;
        Player.jump(1);
        tryVerify(function () { return Player.index === 2 && Player.sung.s1 === "plain"; }, 5000);
    }
    // A song chosen (an album's, a search's) plays, lyrics or not: karaoke ends.
    function test_play_ends_karaoke() {
        Player.settings.karaoke = true;
        Player.play(tracks(3), 1);
        verify(!Player.karaoke);
        compare(Player.index, 1);
    }
    function test_karaoke_looks_ahead() {
        forget();
        const l = tracks(2);
        l[1].title = "Creek";
        Player.play([l[1], l[0]], 0);
        tryVerify(function () { return Player.sung.s1 === "plain"; }, 5000);
        Player.settings.karaoke = true;
        Player.scout();
        tryVerify(function () { return Player.early !== null && Player.early.id === "s0"; }, 5000);
        Player.next();
        compare(Player.lyrics.length, 3);
        verify(Player.lyricsSynced);
        compare(Player.early, null);
    }

    function test_line_at() {
        Player.lyrics = [{ time: 0, text: "a" }, { time: 4000, text: "b" }, { time: 8000, text: "c" }];
        Player.lyricsSynced = true;
        compare(Player.lineAt(0), 0);
        compare(Player.lineAt(3700), 0);
        compare(Player.lineAt(3800), 1); // 200 ms early
        compare(Player.lineAt(100000), 2);
        Player.lyrics = [{ time: 1000, text: "a" }];
        compare(Player.lineAt(0), -1);
        Player.lyricsSynced = false;
        compare(Player.lineAt(5000), -1);
    }

    function test_recent_art() {
        const history = Player.history;
        Player.history = [{ id: "1", cover: "a" }, { id: "2", cover: "a" }, { id: "3", cover: "b" }, { id: "4" }, { id: "5", cover: "c" }, { id: "6", cover: "d" }];
        const art = Player.recentArt();
        compare(art.length, 3, "3 albums, each once");
        verify(art[0].indexOf("id=a") > 0 && art[1].indexOf("id=b") > 0 && art[2].indexOf("id=c") > 0, art);
        // First songs: the server's newest albums fill in.
        Player.history = [{ id: "1", cover: "a" }];
        Player.serverCovers = ["a", "n1", "n2", "n3"];
        const filled = Player.recentArt();
        compare(filled.length, 3);
        verify(filled[0].indexOf("id=a") > 0 && filled[1].indexOf("id=n1") > 0 && filled[2].indexOf("id=n2") > 0, filled);
        Player.serverCovers = [];
        Player.history = history;
    }

    function test_reports_state_and_asks_for_the_cover_colour() {
        Player.bridge = fakeBridge;
        Player.going = false; // stopped for good
        Player.report(true, true);
        const s = JSON.parse(fakeBridge.objectName);
        compare(s.status, "Stopped");
        compare(s.seeked, true);
        Player.going = true; // between two songs: still playing for MPRIS
        Player.report(false, false);
        compare(JSON.parse(fakeBridge.objectName).status, "Playing");
        Player.going = false;
        compare(s.track.id, "s0");
        compare(s.track.length, 200000000);
        verify(s.track.art.indexOf("getCoverArt") > 0);
        Player.jump(1); // a new track: the last message asks Go for its colour
        const c = JSON.parse(fakeBridge.last);
        verify(c.coverUrl.indexOf("getCoverArt") > 0);
        verify(c.coverUrl.indexOf("size=128") > 0);
        compare(c.side, Player.backdropSide, "the backdrop is made for the window size");
    }

    function test_heart_follows_the_star() {
        Player.play(tracks(2), 0);
        verify(!heart.liked);
        Player.toggleStar();
        verify(heart.liked, "the heart fills");
        Player.toggleStar();
        verify(!heart.liked);
    }
    function test_set_starred_updates_every_copy() {
        const l = tracks(3).concat(tracks(1)); // s0 twice
        Player.play(l, 0);
        Player.setStarred("s0", true);
        verify(Player.queue[0].starred);
        verify(Player.queue[3].starred);
        verify(!Player.queue[1].starred);
        verify(Player.current.starred);
    }
    function test_like_from_a_list_fills_the_heart() {
        // A track list changes the shared object first, then calls setStarred.
        const l = tracks(2);
        Player.play(l, 0);
        let told = null;
        const f = function (id, on) { told = [id, on]; };
        Player.liked.connect(f);
        Player.queue[0].starred = true;
        Player.setStarred("s0", true);
        Player.liked.disconnect(f);
        verify(heart.liked, "the heart fills");
        compare(told, ["s0", true], "the lists are told");
    }

    // ---- The last run's queue: back at start, paused, not told to MPRIS until played.
    function lastRun(at) {
        Player.clear();
        Player.settings.queue = JSON.stringify(tracks(4));
        Player.settings.original = "";
        Player.settings.index = 2;
        Player.settings.position = at;
        Player.settings.server = Api.settings.url;
        Player.restore();
    }
    function test_restore_the_last_run() {
        Player.play(tracks(3), 1);
        compare(JSON.parse(Player.settings.queue).length, 3, "the queue is kept");
        compare(Player.settings.index, 1);
        lastRun(42000);
        verify(Player.restored);
        compare(Player.current.id, "s2");
        compare(Player.position, 42000, "where it stopped");
        verify(!Player.playing);
        compare(Player.media.source.toString(), "", "nothing loaded");
    }
    function test_restored_is_no_song_for_mpris() {
        lastRun(5000);
        Player.bridge = fakeBridge;
        Player.report(true, false);
        const s = JSON.parse(fakeBridge.objectName);
        verify(s.track === undefined, "not played in this run: the home screen's card shows the albums");
        verify(Array.isArray(Player.recentArt()));
        Player.bridge = null;
    }
    function test_play_resumes_the_restored_song() {
        mock.calls(true);
        lastRun(30000);
        Player.command({ cmd: "play" }); // the cover's play button
        verify(!Player.restored);
        compare(Player.current.id, "s2");
        compare(Player.resumeAt, 30000, "from where it stopped");
        verify(Player.media.source.toString().indexOf("id=s2") > 0);
        wait(200);
        verify(!mock.called("getRandomSongs"), "not random songs");
    }
    function test_seek_while_restored() {
        lastRun(30000);
        Player.seek(10000);
        compare(Player.position, 10000);
        verify(Player.restored, "still not loaded");
    }
    function test_no_restore_from_another_server() {
        Player.clear();
        Player.settings.queue = JSON.stringify(tracks(4));
        Player.settings.index = 1;
        Player.settings.server = "https://other.example";
        Player.restore();
        verify(!Player.restored);
        compare(Player.current, null);
    }
    function test_repeat_is_kept() {
        Player.repeat = "one";
        compare(Player.settings.repeat, "one");
        Player.repeat = "off";
    }

    // ---- MPRIS: shuffle and repeat as shell widgets and playerctl see and set them.
    function test_mpris_shuffle_and_loop() {
        Player.bridge = fakeBridge;
        try {
            Player.repeat = "one";
            compare(JSON.parse(fakeBridge.last).loop, "Track");
            Player.toggleShuffle();
            compare(JSON.parse(fakeBridge.last).shuffle, true);
            Player.command({ cmd: "setShuffle", value: false });
            verify(!Player.settings.shuffle);
            Player.command({ cmd: "setShuffle", value: false }); // already off: no change
            verify(!Player.settings.shuffle);
            Player.command({ cmd: "setLoop", value: "Playlist" });
            compare(Player.repeat, "all");
            Player.command({ cmd: "setLoop", value: "Bogus" });
            compare(Player.repeat, "all", "unknown: left as it was");
            Player.command({ cmd: "setLoop", value: "None" });
            compare(Player.repeat, "off");
            compare(JSON.parse(fakeBridge.last).loop, "None");
        } finally {
            Player.bridge = null;
            Player.repeat = "off";
        }
    }

    // ---- The engine mirror: commands go to Go as JSON on the bridge, state comes back
    // through command(); the gapless splice advances the queue at the song's true end. No
    // Go here: the mirror is driven directly, with the same calls and signals Go sends.
    function phoneCmd() {
        return JSON.parse(fakeBridge.objectName);
    }
    function test_phone_mirror_commands() {
        Player.bridge = fakeBridge;
        try {
            Player.media.play();
            compare(phoneCmd().cmd, "player");
            compare(phoneCmd().action, "play");
            Player.media.pause();
            compare(phoneCmd().action, "pause");
            Player.media.stop();
            compare(phoneCmd().action, "stop");
            Player.media.setPosition(42000);
            compare(phoneCmd().action, "seek");
            compare(phoneCmd().ms, 42000);
            compare(Player.media.position, 42000, "the seek shows at once");
            Player.media.source = "file:///cache/s9";
            compare(phoneCmd().action, "setUri");
            compare(phoneCmd().uri, "file:///cache/s9");
            Player.media.source = "";
            compare(phoneCmd().action, "stop", "an empty source stops the engine");
        } finally {
            Player.bridge = null;
            Player.media.source = "";
        }
    }
    function test_phone_seek_rounds_fractional_ms() {
        // The Silica slider's value is a real; the bridge's ms is an int64, so a fractional ms
        // fails its JSON parse and the seek is silently dropped. The seam sends whole ms.
        Player.bridge = fakeBridge;
        try {
            Player.media.setPosition(42000.7);
            compare(phoneCmd().action, "seek");
            compare(phoneCmd().ms, 42001, "a fractional seek is rounded to whole ms");
            compare(Player.media.position, 42001);
            verify(Number.isInteger(phoneCmd().ms), "the bridge ms is an integer");
        } finally {
            Player.bridge = null;
            Player.media.source = "";
        }
    }
    function test_phone_seek_holds_against_stale_push() {
        // The engine's push right after a seek may still carry the pre-seek position; it must
        // not snap the bar back. Hold until a push lands near the target.
        Player.bridge = fakeBridge;
        try {
            Player.media.setPosition(135000);
            compare(Player.media.position, 135000);
            Player.command({ cmd: "playerState", position: 79000, duration: 165000, playbackState: MediaPlayer.PlayingState, mediaStatus: MediaPlayer.BufferedMedia });
            compare(Player.media.position, 135000, "a stale push does not undo the seek");
            Player.command({ cmd: "playerState", position: 135100, duration: 165000, playbackState: MediaPlayer.PlayingState, mediaStatus: MediaPlayer.BufferedMedia });
            compare(Player.media.position, 135100, "the confirmed position is followed");
        } finally {
            Player.bridge = null;
            Player.media.source = "";
        }
    }
    function test_phone_mirror_state() {
        Player.bridge = fakeBridge;
        try {
            // The ints are QMediaPlayer's (miqt qt6/multimedia), so both engines read the same.
            Player.command({ cmd: "playerState", position: 90000, duration: 200000, playbackState: MediaPlayer.PlayingState, mediaStatus: MediaPlayer.BufferedMedia });
            compare(Player.media.position, 90000);
            compare(Player.media.duration, 200000);
            compare(Player.media.playbackState, MediaPlayer.PlayingState);
            compare(Player.media.mediaStatus, MediaPlayer.BufferedMedia);
            Player.command({ cmd: "playerState", position: 90000, duration: 200000, playbackState: MediaPlayer.PausedState, mediaStatus: MediaPlayer.BufferedMedia });
            compare(Player.media.playbackState, MediaPlayer.PausedState);
            compare(Player.settings.position, 90000, "a pause saves where it stopped");
        } finally {
            Player.bridge = null;
        }
    }
    function test_phone_error_fails_the_song() {
        Player.bridge = fakeBridge;
        Player.going = true;
        const spy = Qt.createQmlObject("import QtTest; SignalSpy { signalName: 'failed' }", this);
        spy.target = Player;
        try {
            Player.command({ cmd: "playerError", code: 1, errorString: "gone" });
            compare(spy.count, 1);
            verify(!Player.going);
        } finally {
            spy.destroy();
            Player.bridge = null;
        }
    }
    function test_phone_gapless_advance() {
        mock.calls(true);
        Player.play(tracks(3), 0);
        Player.bridge = fakeBridge;
        try {
            Player.media.trackChanged(Api.stream("s1"));
            compare(Player.index, 1, "the splice advances the queue");
            compare(Player.current.id, "s1");
            compare(Player.media.source, Api.stream("s1"), "the mirror's source follows");
            compare(Player.media.nextUri, Api.stream("s2"), "the next is armed at once");
            compare(Player.history[0].id, "s1");
            tryVerify(function () { return mock.called("scrobble", "id=s0&submission=true"); }, 5000);
            tryVerify(function () { return mock.called("scrobble", "id=s1&submission=false"); }, 5000);
            verify(phoneCmd().coverUrl.indexOf("getCoverArt") > 0, "the cover asked for the new song");
        } finally {
            Player.bridge = null;
        }
    }
    function test_phone_splice_sends_no_reload() {
        Player.play(tracks(3), 0);
        Player.bridge = fakeBridge;
        const seen = [];
        const rec = function () { seen.push(JSON.parse(fakeBridge.objectName)); };
        fakeBridge.objectNameChanged.connect(rec);
        try {
            Player.media.trackChanged(Api.stream("s1"));
            verify(!seen.some(function (c) { return c.cmd === "player" && c.action !== "setNextUri"; }), "the engine plays already: no load sent, only the next one armed");
        } finally {
            fakeBridge.objectNameChanged.disconnect(rec);
            Player.bridge = null;
        }
    }
    function test_phone_next_uri_rules() {
        Player.play(tracks(3), 0);
        compare(Player.media.nextUri, Api.stream("s1"));
        Player.jump(2);
        compare(Player.media.nextUri, "", "the end, repeat off: the engine stops");
        Player.repeat = "all";
        compare(Player.media.nextUri, Api.stream("s0"), "repeat all wraps");
        Player.repeat = "one";
        compare(Player.media.nextUri, "", "repeat one replays itself, no splice");
        Player.repeat = "all";
        Player.toggleShuffle();
        try {
            Player.jump(Player.queue.length - 1);
            compare(Player.media.nextUri, "", "shuffled wrap: next() draws a new order, not known yet");
        } finally {
            Player.toggleShuffle();
            Player.repeat = "off";
        }
        Player.play(tracks(1), 0);
        Player.repeat = "all";
        compare(Player.media.nextUri, "", "one song: no splice to itself");
        Player.repeat = "off";
    }
    function test_phone_next_uri_karaoke() {
        forget();
        Player.play(tracks(3), 0);
        Player.settings.karaoke = true;
        Player.learn("s1", "none"); // known without synced lyrics: passed over
        compare(Player.media.nextUri, Api.stream("s2"));
        Player.settings.karaoke = false;
    }
    function test_phone_next_uri_fresh_after_queue_edits() {
        Player.play(tracks(4), 0);
        compare(Player.media.nextUri, Api.stream("s1"));
        Player.removeAt(1); // s1 gone: the next is s2 now
        compare(Player.media.nextUri, Api.stream("s2"));
        Player.move(2, 1); // queue [s0, s3, s2]
        compare(Player.media.nextUri, Api.stream("s3"));
        Player.enqueue([{ id: "x", title: "X", artist: "A", album: "Green", albumId: "a", artistId: "ar1", cover: "c", duration: 200, starred: false, number: 9 }]);
        compare(Player.media.nextUri, Api.stream("s3"), "appended at the end: the next unchanged");
        Player.jump(2); // s2, now the last of the original: the next is the appended x
        compare(Player.media.nextUri, Api.stream("x"));
    }
    function test_phone_end_of_media() {
        Player.play(tracks(3), 2); // the last song, repeat off: no next armed
        compare(Player.media.nextUri, "");
        Player.command({ cmd: "playerState", position: 200000, duration: 200000, playbackState: MediaPlayer.StoppedState, mediaStatus: MediaPlayer.EndOfMedia });
        compare(Player.index, 2, "the queue's end: stopped, as today");
        verify(!Player.going);
        Player.repeat = "one";
        Player.jump(1);
        Player.command({ cmd: "playerState", position: 200000, duration: 200000, playbackState: MediaPlayer.StoppedState, mediaStatus: MediaPlayer.EndOfMedia });
        compare(Player.index, 1, "repeat one replays itself");
        Player.repeat = "off";
    }
    function test_phone_repeat_one_mid_queue() {
        Player.play(tracks(3), 0);
        Player.repeat = "one";
        compare(Player.media.nextUri, "", "repeat one mid-queue: replays itself, no splice forward");
        Player.repeat = "off";
        compare(Player.media.nextUri, Api.stream("s1"), "repeat off: the next is armed again");
    }
    function test_phone_splice_duplicate_id() {
        mock.calls(true);
        const t = tracks(2);
        Player.play([t[0], t[1], t[0]], 0); // queue [s0, s1, s0]
        Player.bridge = fakeBridge;
        try {
            Player.media.trackChanged(Api.stream("s1"));
            compare(Player.index, 1);
            Player.media.trackChanged(Api.stream("s0"));
            compare(Player.index, 2, "the later duplicate, not the first: the queue reaches its end");
            compare(Player.media.nextUri, "", "the end, repeat off: no splice");
        } finally {
            Player.bridge = null;
        }
    }

    // ---- The queue shared with the other devices (Navidrome's play queue).
    function syncFresh(off) {
        mock.resetQueue(off);
        Player.settings.syncQueue = true;
        Player.settings.queueStamp = "";
        Player.clear();
        // The engine says it stopped (a test before may have left it playing).
        Player.command({ cmd: "playerState", position: 0, duration: 0, playbackState: MediaPlayer.StoppedState, mediaStatus: MediaPlayer.NoMedia });
        mock.calls(true);
    }
    function saves() {
        return mock.calls(false).filter(function (c) { return /savePlayQueue/.test(c); });
    }
    function test_sync_saves_by_index_over_post() {
        syncFresh();
        try {
            Player.play(tracks(3), 1);
            Player.pushQueue(false);
            tryVerify(function () { return mock.called("POST savePlayQueueByIndex"); }, 5000, "by index, in a form body");
            const c = saves()[0];
            verify(c.indexOf("&id=s0&id=s1&id=s2") > 0, c);
            verify(c.indexOf("currentIndex=1") > 0, c);
            verify(/position=\d+(&|$)/.test(c), "whole ms: " + c);
            verify(c.indexOf("c=ryugin&") > 0, "this device's name: " + c);
            verify(!mock.called("savePlayQueueByIndex"), "not in a URL");
            Player.pushQueue(false);
            wait(300);
            compare(saves().length, 1, "nothing changed: not saved again");
        } finally {
            mock.resetQueue();
        }
    }
    function test_sync_saves_the_play_order_shuffled() {
        syncFresh();
        try {
            Player.settings.shuffle = true;
            Player.play(tracks(5), 3);
            Player.pushQueue(false);
            tryVerify(function () { return saves().length === 1; }, 5000);
            const c = saves()[0];
            verify(c.indexOf("&id=s3&") > 0 && c.indexOf("currentIndex=0") > 0, "the shuffled order, the song first: " + c);
            verify(c.indexOf("&id=" + Player.queue.map(function (t) { return t.id; }).join("&id=")) > 0, c);
        } finally {
            Player.settings.shuffle = false;
            mock.resetQueue();
        }
    }
    function test_sync_never_saves_an_empty_queue() {
        syncFresh();
        Player.pushQueue(false);
        let err = null;
        Api.savePlayQueue([], 0, 0, function (e) { err = e; });
        wait(300);
        compare(saves().length, 0, "an empty save deletes Navidrome's queue");
        compare(err, "empty");
    }
    function test_sync_off() {
        syncFresh();
        Player.settings.syncQueue = false;
        try {
            Player.play(tracks(3), 1);
            Player.pushQueue(false);
            mock.saveQueueAs("other", ["s5", "s6"], 1, 1000);
            Player.clear();
            Player.pullQueue();
            wait(300);
            compare(saves().length, 1, "only the other device's");
            compare(Player.current, null, "not taken");
        } finally {
            Player.settings.syncQueue = true;
            mock.resetQueue();
        }
    }
    function test_sync_adopts_another_device_queue() {
        syncFresh();
        try {
            mock.saveQueueAs("ryugin-sailfish", ["s5", "s6", "s7"], 2, 61500);
            Player.pullQueue();
            tryVerify(function () { return Player.current !== null; }, 5000);
            compare(Player.queue.map(function (t) { return t.id; }), ["s5", "s6", "s7"]);
            compare(Player.current.id, "s7");
            compare(Player.current.title, "Song s7");
            verify(Player.restored, "shown paused, as the last run's queue");
            compare(Player.position, 61500);
            verify(!Player.playing);
            compare(Player.media.source.toString(), "", "nothing loaded");
            compare(Player.original, null);
            wait(300);
            verify(!mock.called("POST savePlayQueueByIndex", "c=ryugin&"), "not saved right back");
            Player.toggle();
            compare(Player.resumeAt, 61500, "plays on from the other device's second");
            verify(Player.media.source.toString().indexOf("id=s7") > 0);
            // The same queue again (no new save): not taken twice.
            Player.clear();
            Player.pullQueue();
            wait(500);
            compare(Player.current, null, "the same changed: already taken");
        } finally {
            mock.resetQueue();
        }
    }
    function test_sync_ignores_its_own_queue() {
        syncFresh();
        try {
            mock.saveQueueAs("ryugin", ["s5", "s6"], 1, 1000); // this device saved it
            Player.pullQueue();
            tryVerify(function () { return Player.settings.queueStamp !== ""; }, 5000, "its changed is kept");
            compare(Player.current, null, "not taken back");
        } finally {
            mock.resetQueue();
        }
    }
    function test_sync_never_while_playing() {
        syncFresh();
        try {
            mock.saveQueueAs("other", ["s5", "s6"], 1, 1000);
            Player.play(tracks(3), 1);
            Player.going = true; // plays (the mock's songs do not)
            Player.pullQueue();
            wait(500);
            compare(Player.current.id, "s1", "the song playing stays");
            compare(Player.settings.queueStamp, "");
        } finally {
            Player.going = false;
            mock.resetQueue();
        }
    }
    function test_sync_empty_server_queue() {
        syncFresh();
        Player.play(tracks(3), 1);
        Player.going = false;
        Player.pullQueue();
        wait(500);
        compare(Player.current.id, "s1", "no queue on the server: nothing changes");
    }
    function test_sync_same_song_twice() {
        syncFresh();
        try {
            mock.saveQueueAs("other", ["s1", "s2", "s1", "s3"], 2, 5000);
            Player.pullQueue();
            tryVerify(function () { return Player.current !== null; }, 5000);
            compare(Player.index, 2, "the second s1, by its place");
            Player.seek(9000);
            Player.pushQueue(false);
            tryVerify(function () { return mock.called("POST savePlayQueueByIndex", "c=ryugin&"); }, 5000);
            const c = saves().filter(function (x) { return x.indexOf("c=ryugin&") > 0; })[0];
            verify(c.indexOf("currentIndex=2") > 0 && c.indexOf("position=9000") > 0, c);
        } finally {
            mock.resetQueue();
        }
    }
    function test_sync_plain_subsonic_fallback() {
        syncFresh("formPost,indexBasedQueue");
        try {
            Player.play(tracks(3), 2);
            Player.pushQueue(false);
            tryVerify(function () { return mock.called("savePlayQueue", "current=s2"); }, 5000, "by id, in the URL");
            verify(!mock.called("POST savePlayQueue"));
            mock.saveQueueAs("other", ["s5", "s6"], 0, 0); // stored by index; read back by id
            Player.clear();
            Player.pullQueue();
            tryVerify(function () { return Player.current !== null; }, 5000);
            compare(Player.current.id, "s5");
            verify(mock.called("getPlayQueue"));
        } finally {
            mock.resetQueue();
        }
    }

    // ---- ReplayGain: album gain beside the same album, track gain alone, off by default.
    function test_rg_mode_follows_the_album_neighbours() {
        Player.settings.replayGain = true;
        const l = tracks(4);
        l[1].albumId = "b";
        l[2].albumId = "b"; // s1 and s2 share an album; s0 and s3 stand alone
        Player.play(l, 0);
        compare(Player.rgModeFor(0), 1);
        compare(Player.rgModeFor(1), 2);
        compare(Player.rgModeFor(2), 2);
        compare(Player.rgModeFor(3), 1);
        compare(Player.rgModeFor(-1), 0);
        compare(Player.rgModeFor(4), 0);
        Player.settings.replayGain = false;
        compare(Player.rgModeFor(1), 0, "off: no mode at all");
    }
    function test_rg_no_album_never_matches() {
        Player.settings.replayGain = true;
        const l = tracks(2);
        l[0].albumId = "";
        l[1].albumId = "";
        Player.play(l, 0);
        compare(Player.rgModeFor(0), 1);
        compare(Player.rgModeFor(1), 1);
    }
    function test_rg_play_sends_the_mode() {
        Player.bridge = fakeBridge;
        Player.settings.replayGain = true;
        fakeBridge.cmds = [];
        Player.play(tracks(2), 1); // a new source, so setUri goes out
        const u = fakeBridge.cmds.filter(function (c) { return c.action === "setUri"; });
        compare(u.length, 1);
        compare(u[0].rg, 2, "the neighbour is the same album");
        Player.settings.replayGain = false;
        fakeBridge.cmds = [];
        Player.play(tracks(2), 0);
        const v = fakeBridge.cmds.filter(function (c) { return c.action === "setUri"; });
        compare(v[0].rg, 0, "off: the engine gets no filter");
    }
    function test_rg_setting_applies_live() {
        Player.bridge = fakeBridge;
        Player.play(tracks(2), 0);
        fakeBridge.cmds = [];
        Player.settings.replayGain = true;
        const set = fakeBridge.cmds.filter(function (c) { return c.action === "setRg"; });
        compare(set.length, 1);
        compare(set[0].rg, 2);
        compare(set[0].preamp, 0);
        const nxt = fakeBridge.cmds.filter(function (c) { return c.action === "setNextUri"; });
        compare(nxt[nxt.length - 1].rg, 2, "the next song is re-armed with its own mode");
        Player.settings.rgPreamp = 3;
        const all = fakeBridge.cmds.filter(function (c) { return c.action === "setRg"; });
        compare(all[all.length - 1].preamp, 3);
    }
    function test_repeat_one_reload_keeps_replaygain() {
        Player.bridge = fakeBridge;
        Player.settings.replayGain = true;
        Player.repeat = "one";
        Player.play(tracks(2), 0); // same-album neighbours: album mode
        fakeBridge.cmds = [];
        Player.ended();
        const u = fakeBridge.cmds.filter(function (c) { return c.action === "setUri"; });
        compare(u.length, 1, "the loop reloads, so the gain tags reach rgvolume again");
        compare(u[0].rg, 2, "the reload re-arms the same ReplayGain mode");
    }
}
