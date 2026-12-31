import QtQuick
import QtQuick.Controls.Basic as C
import QtTest
import "../../qml"

// Clicks through the real components against the mock Navidrome. TestCase itself is not
// drawn, so the components go into a visible item beside it.
Item {
    id: root
    width: 1280
    height: 820

TestCase {
    id: testCase
    name: "UI"
    when: windowShown

    Mock { id: mock }
    SignalSpy { id: openSpy; target: Nav; signalName: "openAlbum" }
    SignalSpy { id: searchSpy; target: Nav; signalName: "search" }

    function initTestCase() {
        Qt.application.organization = "ryugin-tests";
        Qt.application.domain = "tests";
        mock.connect();
    }
    function init() {
        Player.repeat = "off";
        Player.bridge = null;
        Player.systemVolume = true; // the desktop with pactl (Go)
        Nav.lyrics = false;
        Nav.queue = false;
        openSpy.clear();
        searchSpy.clear();
    }

    function findChildren(item, name) {
        let out = item.objectName === name ? [item] : [];
        for (const c of item.children)
            out = out.concat(findChildren(c, name));
        return out;
    }
    function create(file, props) {
        const c = Qt.createComponent(Qt.resolvedUrl("../../qml/" + file));
        verify(c.status === Component.Ready, file + ": " + c.errorString());
        const o = createTemporaryObject(c, root, props || {});
        verify(o !== null, file);
        return o;
    }
    function album() {
        return { id: "a", title: "Green", artist: "Hiroshi Yoshimura", artistId: "ar1", cover: "c", year: 1986, songCount: 3, duration: 735 };
    }
    function albumTracks() {
        let got = null;
        Api.getAlbum("a", function (a, t) { got = t; });
        tryVerify(function () { return got !== null; }, 5000);
        return got;
    }

    // ---- Every component builds without errors.
    function test_component_loads_data() {
        return ["HomePage.qml", "AlbumsPage.qml", "AlbumPage.qml", "ArtistsPage.qml", "ArtistPage.qml",
                "PlaylistsPage.qml", "PlaylistPage.qml", "SearchPage.qml", "SettingsPage.qml", "PlayerBar.qml",
                "NowPlaying.qml", "QueuePanel.qml", "Sidebar.qml", "Header.qml", "TrackList.qml", "AlbumCard.qml",
                "Shelf.qml", "Scroller.qml", "AlbumGrid.qml", "Cover.qml", "Card.qml", "Field.qml", "Toggle.qml", "TextButton.qml",
                "IconButton.qml", "Glyph.qml", "GoldSlider.qml", "SectionTitle.qml", "Icon.qml", "TitleSearch.qml"]
            .map(function (f) { return { tag: f, file: f }; });
    }
    function test_component_loads(d) {
        const o = create(d.file, { width: 1000, height: 700 });
        wait(50);
        verify(o.visible !== undefined);
    }

    // ---- A button Tab reached: Enter presses it (Space is play/pause, Main.qml).
    function test_enter_presses_button_data() {
        return [{ tag: "icon", file: "IconButton.qml" }, { tag: "text", file: "TextButton.qml" }];
    }
    function test_enter_presses_button(d) {
        const b = create(d.file, { width: 40, height: 40 });
        let pressed = 0;
        b.clicked.connect(function () { pressed++; });
        b.children[0].forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Enter);
        compare(pressed, 2);
    }

    // ---- Every icon name in the QML has an SVG in Icons.qml.
    function test_icon_is_drawn_at_its_size() {
        // Qt ignores sourceSize for data: URLs: the SVG must carry its pixel size.
        const icon = create("Icon.qml", { name: "heart-fill", size: 40 }) // Lucide (not in Icons.theme);
        tryCompare(icon.image, "status", Image.Ready);
        compare(icon.image.implicitWidth, 40 * (Screen.devicePixelRatio || 1));
        // A new colour (a new song) tints the same picture: no reload, no blink.
        const src = icon.image.source;
        icon.color = "#ff0000";
        compare(icon.image.source, src);
        compare(icon.image.status, Image.Ready);
    }
    function test_icons_exist() {
        const files = ["AlbumCard", "AlbumPage", "ArtistPage", "ArtistsPage", "Cover", "Header", "HomePage", "Main",
                       "NowPlaying", "PlayerBar", "PlaylistPage", "SearchPage", "SettingsPage", "Sidebar", "TrackList"];
        const missing = [];
        let seen = 0;
        for (const f of files) {
            const xhr = new XMLHttpRequest();
            xhr.open("GET", Qt.resolvedUrl("../../qml/" + f + ".qml"), false);
            xhr.send();
            for (const line of xhr.responseText.split("\n")) {
                const m = line.match(/\b(icon|name)\s*:\s*(.*)$/);
                if (!m)
                    continue;
                for (const lit of m[2].match(/"[a-z0-9-]+"/g) || []) {
                    const n = lit.slice(1, -1);
                    if (/^[a-z]+(-[a-z0-9]+)*$/.test(n) && n.indexOf("ryugin-") !== 0 && ["home", "albums", "favorites", "starred", "artists", "playlists", "settings", "search", "lyrics", "queue", "navidrome", "look", "cache", "shortcuts", "about"].indexOf(n) < 0) {
                        seen++;
                        if (!Icons.svg[n])
                            missing.push(f + ": " + n);
                    }
                }
            }
        }
        verify(seen > 20, "found only " + seen + " icon names");
        compare(missing, []);
    }

    function test_icon_colour_and_alpha() {
        // The SVG is white; the colour (alpha too) goes to the tint shader.
        const icon = create("Icon.qml", { name: "dices", color: Qt.rgba(1, 0, 0, 0.5) }) // Lucide;
        const svg = decodeURIComponent(icon.image.source.toString());
        verify(svg.indexOf("#ffffff") > 0, svg);
        verify(!/#[0-9a-f]{8}/.test(svg), "8-digit colours break the SVG renderer");
        tryCompare(icon.image, "status", Image.Ready);
        compare(create("Icon.qml", { name: "no-such-icon" }).image.source.toString(), "");
    }

    // ---- Album cards: a click opens at once (no wait for a double-click), ▶ plays the album.
    function test_album_card_click_opens_album() {
        const card = create("AlbumCard.qml", { album: album() });
        mouseClick(card, 60, 60);
        compare(openSpy.count, 1, "at once");
        compare(openSpy.signalArguments[0][0], "a");
    }
    function test_album_card_play_button() {
        Player.play([], 0);
        const card = create("AlbumCard.qml", { album: album() });
        mouseMove(card, 60, 60);
        mouseClick(card, card.width - 31, card.width - 31);
        tryVerify(function () { return Player.queue.length === 3; }, 5000);
        wait(400);
        compare(openSpy.count, 0);
    }

    // ---- Song cards (recently played): as every cover, a click opens the album; ▶ plays the
    // songs from it.
    function test_song_card() {
        const tracks = albumTracks();
        const songs = [tracks[2], tracks[0]];
        const card = create("AlbumCard.qml", { song: songs[1], songs: songs });
        compare(card.children[1].text, tracks[0].title);
        const opened = openSpy.count;
        mouseClick(card, 60, 60);
        compare(openSpy.count, opened + 1, "the cover opens the album");
        mouseMove(card, 60, 60);
        mouseClick(card, card.width - 28, card.width - 28);
        compare(Player.queue.length, 2);
        compare(Player.current.id, tracks[0].id, "▶ plays the songs from it");
    }
    function test_home_recent_songs() {
        Player.play(albumTracks(), 1);
        const home = create("HomePage.qml", { width: 1200, height: 800 });
        tryVerify(function () { return home.recent.length > 0; }, 5000);
        const ids = home.rows.resume.map(function (a) { return a.id; });
        verify(ids.indexOf(Player.current.albumId) < 0, "never the album playing");
        verify(ids.length <= 5, "5 at most");
        const all = ids.concat(home.rows.news.map(function (a) { return a.id; }), home.pick ? [home.pick.id] : []);
        verify(all.every(function (id, i) { return all.indexOf(id) === i; }), "nothing twice: " + all);
    }
    // ---- Always played at full. Sailfish OS: the phone's volume only; a car's MPRIS volume
    // changes nothing.
    function test_no_own_volume() {
        const was = Player.settings.volume;
        try {
            Player.setVolume(0.3);
            Player.systemVolume = false;
            Player.command({ cmd: "volume", value: 0.9 });
            compare(Player.settings.volume, 0.3, "MPRIS: ignored");
        } finally {
            Player.systemVolume = true;
            Player.setVolume(was);
        }
    }
    // ---- The speaker button: PipeWire's mute (Go keeps the level), not a level of 0.
    function test_mute_is_the_streams() {
        const b = create("PlayerBar.qml", { width: 1200 });
        const mute = findChildren(b, "").filter(function (c) { return c.level !== undefined; })[0];
        Player.bridge = fakeBridge;
        fakeBridge.objectName = "";
        const was = Player.settings.volume;
        mute.clicked();
        verify(JSON.parse(fakeBridge.objectName).toggleMute, "asks Go to toggle the mute");
        compare(Player.settings.volume, was, "the level is kept");
        Player.bridge = null;
    }
    // ---- A song that could not play: said in the player bar, then the time again.
    function test_failed_song_is_said() {
        const b = create("PlayerBar.qml", { width: 1200 });
        const t = findChild(b, "playTime");
        Player.failed();
        compare(t.text, qsTrId("ryugin-la-song_failed"));
        tryVerify(function () { return t.text !== qsTrId("ryugin-la-song_failed"); }, 6000, "the time comes back");
    }
    // ---- Rediscover: the album picked ahead last time at once, the next one saved.
    function test_random_album_ahead() {
        const was = Api.known.nextPick;
        try {
            Api.known.nextPick = JSON.stringify({ id: "ahead", title: "Ahead", artist: "A", cover: "" });
            let got = null;
            Api.randomAlbum(function (a) { got = a; });
            compare(got.id, "ahead", "at once, no wait for the server");
            tryVerify(function () { return JSON.parse(Api.known.nextPick).id !== "ahead"; }, 5000);
            const next = JSON.parse(Api.known.nextPick).id;
            got = null;
            Api.randomAlbum(function (a) { got = a; });
            compare(got.id, next, "the next start: the one saved");
            Api.known.nextPick = "";
            got = null;
            Api.randomAlbum(function (a) { got = a; });
            tryVerify(function () { return got !== null; }, 5000);
            verify(JSON.parse(Api.known.nextPick).id !== got.id, "none saved: one shown, another saved");
        } finally {
            Api.known.nextPick = was;
        }
    }
    // ---- A song row's lyrics icon: the mic synced, the quote the text only, none unknown.
    function test_lyrics_mark() {
        const saved = Player.settings.sung, known = Player.sung;
        try {
            Player.learn("m1", "synced");
            Player.learn("m2", "plain");
            compare(Player.lyricsMark("m1"), "karaoke-mic");
            compare(Player.lyricsMark("m2"), "text-quote");
            compare(Player.lyricsMark("m3"), "", "not known yet: nothing");
            const list = create("TrackList.qml", { width: 900, tracks: [{ id: "m1", title: "Sung", artist: "A", album: "B", cover: "", starred: false, duration: 60 }, { id: "m3", title: "Unknown", artist: "A", album: "B", cover: "", starred: false, duration: 60 }] });
            const marks = findChildren(list, "").filter(function (c) { return c.kind !== undefined && c.sourceComponent !== undefined; });
            compare(marks.map(function (m) { return m.active; }).join(), "true,false");
        } finally {
            Player.settings.sung = saved;
            Player.sung = known;
        }
    }
    function test_home_more_new() {
        const home = create("HomePage.qml", { width: 1200, height: 400 });
        tryVerify(function () { return home.recent.length > 0; }, 5000);
        wait(200);
        home.newest = [1, 2, 3, 4, 5, 6, 7].map(function (i) { return { id: "new" + i, title: "New " + i, artist: "A", cover: "" }; });
        const more = findChild(home, "moreNew");
        tryCompare(more, "visible", true);
        home.contentY = more.mapToItem(home.contentItem, 0, 0).y - 100; // in sight
        tryVerify(function () { mouseClick(more); return home.allNew; }, 2000, "and n more: the whole list"); // once the page is still
        verify(!more.visible);
    }

    // ---- Covers: one the server cannot resize comes at its original size; none, the ♪.
    function test_cover_falls_back_to_the_original() {
        const c = create("Cover.qml", { width: 100, height: 100, coverId: "unresizable" });
        tryCompare(c, "ready", true, 5000);
        verify(c.original);
        c.coverId = "c";
        verify(!c.original);
        tryCompare(c, "ready", true, 5000);
        const none = create("Cover.qml", { width: 100, height: 100 });
        wait(100);
        verify(!none.ready);
        // A wide picture fills the square, cropped: its middle half shows (cover.frag).
        const wide = create("Cover.qml", { width: 100, height: 100, coverId: "wide" });
        tryCompare(wide, "ready", true, 5000);
        const art = findChildren(wide, "").filter(function (o) { return o.crop !== undefined; })[0];
        compare(art.crop, Qt.size(0.5, 1));
    }

    // One that failed, the resized and the original, comes later: tried again.
    function test_cover_tries_again() {
        const c = create("Cover.qml", { width: 100, height: 100, coverId: "late" });
        tryCompare(c, "tries", 1, 5000);
        verify(!c.ready);
        tryCompare(c, "ready", true, 10000);
    }

    // ---- Scrollbars: shown on the desktop when there is more, never when there is not.
    function test_scrollbars() {
        const page = create("AlbumsPage.qml", { width: 400, height: 200 });
        const bar = findChild(page, "scrollbar");
        tryVerify(function () { return page.albums.length > 2; }, 5000);
        tryCompare(bar, "policy", C.ScrollBar.AlwaysOn);
        Nav.phone = true;
        compare(bar.policy, C.ScrollBar.AsNeeded, "a phone shows it only while scrolling");
        Nav.phone = false;
        const empty = create("Page.qml", { width: 400, height: 600 });
        compare(findChild(empty, "scrollbar").policy, C.ScrollBar.AlwaysOff);
    }

    // ---- Track list: a click plays from that track; the star tells the server.
    function test_track_click_plays_from_there() {
        const list = create("TrackList.qml", { width: 800, tracks: albumTracks() });
        waitForRendering(list);
        mouseClick(list, 300, 56 + 2 + 28); // second row
        compare(Player.index, 1);
        compare(Player.current.title, "Creek");
        compare(Player.queue.length, 3);
    }
    function test_track_star() {
        mock.calls(true);
        const tracks = albumTracks();
        const list = create("TrackList.qml", { width: 800, tracks: tracks });
        waitForRendering(list);
        mouseClick(list, 800 - 25, 38);
        tryVerify(function () { return mock.called("star", "id=s0"); }, 5000);
        verify(list.tracks[0].starred, "the list keeps the new state");
        mouseClick(list, 800 - 25, 38);
        verify(!list.tracks[0].starred);
        tryVerify(function () { return mock.called("unstar", "id=s0"); }, 5000);
    }

    // ---- Player bar
    function test_repeat_button_cycles() {
        const bar = create("PlayerBar.qml", { width: 1280 });
        const repeat = findChild(bar, "repeat");
        verify(repeat);
        mouseClick(repeat);
        compare(Player.repeat, "all");
        mouseClick(repeat);
        compare(Player.repeat, "one");
        mouseClick(repeat);
        compare(Player.repeat, "off");
    }

    // ---- Layout: the song left, the controls in the middle, the progress under all;
    // the wheel anywhere over the song opens Now Playing and closes it.
    function test_bar_song_left_wheel() {
        Player.play(albumTracks(), 0);
        const bar = create("PlayerBar.qml", { width: 1280 });
        const song = findChild(bar, "song"), controls = findChild(bar, "controls"), progress = findChild(bar, "progress");
        compare(song.x, 18);
        fuzzyCompare(controls.x + controls.width / 2, 640, 1);
        verify(song.x + song.width < controls.x, "the title stops before the controls");
        verify(progress.width > 1200, "the progress runs the bar's width");
        Nav.lyrics = false;
        mouseWheel(song, song.width - 10, song.height / 2, 0, 120);
        verify(Nav.lyrics, "wheel up over the title opens");
        mouseWheel(song, 10, song.height / 2, 0, -120);
        verify(!Nav.lyrics, "wheel down over the cover closes");
    }

    // ---- Fullscreen: lyrics only when there are some; the queue takes their place.
    function test_now_playing_states() {
        Player.play(albumTracks(), 2); // s2: no lyrics
        const np = create("NowPlaying.qml", { width: 1280, height: 820 });
        tryVerify(function () { return Player.lyrics.length === 0; }, 5000);
        verify(!np.hasLyrics);
        verify(!np.lyricVisible);
        verify(np.centered, "without lyrics the cover sits in the middle");
        Player.lyrics = [{ time: 0, text: "a" }, { time: 1000, text: "b" }];
        Player.lyricsSynced = true;
        verify(np.lyricVisible);
        verify(!np.centered);
        np.showQueue = true;
        verify(!np.lyricVisible);
        verify(!np.centered);
        np.showQueue = false;
        np.showLyrics = false;
        verify(np.centered);
    }

    // ---- Word-timed lyrics: the line being sung lights up word by word, the others stay plain.
    function test_lyrics_word_highlight() {
        const np = create("NowPlaying.qml", { width: 1280, height: 820 });
        Player.lyrics = Api.lrc("[00:00.00]<00:00.00>布<00:01.00>団 & <00:02.00>\n[00:05.00]<00:05.00>next<00:06.00>");
        Player.lyricsSynced = true;
        compare(Player.lyricIndex, 0);
        const lines = findChild(np, "lyricLines");
        const clock = findChild(np, "lyricClock");
        clock.ms = 500; // half way through the first word, before the second
        const line = lines.itemAtIndex(0);
        compare(line.textFormat, Text.StyledText);
        const alpha = function (html) {
            return html.match(/color="#(..)/g).map(function (c) { return parseInt(c.slice(-2), 16); });
        };
        const a = alpha(line.text);
        compare(a.length, 2);
        verify(a[0] > a[1], "the word being sung is brighter than the next: " + a);
        verify(line.text.indexOf("&amp;") > 0, "text is escaped");
        clock.ms = 2500;
        const b = alpha(lines.itemAtIndex(0).text);
        compare(b[0], b[1]);
        compare(b[0], Math.round(np.ink.a * 255), "sung words are full ink");
        tryVerify(function () { return lines.itemAtIndex(1); });
        compare(lines.itemAtIndex(1).textFormat, Text.PlainText);
        compare(lines.itemAtIndex(1).text, "next");
    }

    // ---- Progress: dragging does not fight the song; the seek happens on release.
    QtObject { id: fakeBridge; objectName: "" }
    function test_progress_seeks_on_release() {
        Player.play(albumTracks(), 0);
        const bar = create("PlayerBar.qml", { width: 1280 });
        const s = findChild(bar, "progress");
        verify(s);
        Player.bridge = fakeBridge;
        fakeBridge.objectName = "";
        mousePress(s, s.width * 0.75, s.height / 2);
        verify(Math.abs(s.value - s.to * 0.75) < s.to * 0.03, "the bar follows the mouse: " + s.value);
        verify(fakeBridge.objectName === "" || !JSON.parse(fakeBridge.objectName).seeked, "no seek while held");
        mouseMove(s, s.width * 0.5, s.height / 2);
        verify(Math.abs(s.value - s.to * 0.5) < s.to * 0.03, "drag: " + s.value);
        mouseRelease(s, s.width * 0.5, s.height / 2);
        verify(JSON.parse(fakeBridge.objectName).seeked, "seek on release");
        Player.bridge = null;
    }

    // ---- Fullscreen: real previous/next icons, not rewind/forward.
    function test_now_playing_skip_icons() {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", Qt.resolvedUrl("../../qml/PlayerBar.qml"), false); // its controls, over it too
        xhr.send();
        verify(xhr.responseText.indexOf('"skip-back"') > 0);
        verify(xhr.responseText.indexOf('"skip-forward"') > 0);
        verify(xhr.responseText.indexOf("rewind") < 0 && xhr.responseText.indexOf('"forward-fill"') < 0);
    }

    // ---- Fullscreen: controls show while the mouse moves, and hide when it rests.
    function test_now_playing_hides_controls() {
        Player.play(albumTracks(), 2);
        const np = create("NowPlaying.qml", { width: 1280, height: 820 });
        mouseMove(np, 300, 300);
        mouseMove(np, 320, 310);
        tryCompare(np, "chrome", 1, 1000);
        tryCompare(np, "chrome", 0, 4000);
        verify(np.idle);
        mouseMove(np, 340, 320);
        tryCompare(np, "chrome", 1, 1000);
    }

    // ---- Fullscreen: the three layouts, picked from the switcher and remembered.
    function test_now_playing_layouts() {
        Player.play(albumTracks(), 0);
        const np = create("NowPlaying.qml", { width: 1280, height: 820 });
        const switcher = findChild(np, "switcher");
        verify(switcher);
        mouseMove(np, 600, 400); // the bars show
        mouseMove(np, 610, 410);
        tryCompare(np, "chrome", 1, 1000);
        wait(450);
        mouseClick(findChild(np, "layoutButton"));
        verify(switcher.open);
        verify(!findChild(np, "layout-controls"), "Controls: a phone's only");
        Player.lyrics = [];
        verify(!findChild(np, "layout-fullLyric").enabled, "no lyrics: Full lyric can't be picked");
        Player.settings.layout = "fullLyric";
        compare(np.layout, "classic", "no lyrics: Classic");
        Player.lyrics = [{ time: 0, text: "a" }];
        compare(np.layout, "fullLyric", "lyrics: the setting again");
        for (const id of ["fullCover", "fullLyric", "classic"]) {
            switcher.open = true;
            wait(200);
            mouseClick(findChild(np, "layout-" + id));
            compare(Player.settings.layout, id);
            compare(np.layout, id);
            verify(!switcher.open, "picking closes the switcher");
            wait(50);
        }
        Player.settings.layout = "fullLyric";
        verify(!np.centered, "the lyric layouts never centre a cover");
        Player.settings.layout = "classic";
        Player.lyrics = [];

        // The background: SPlayer's still blur or its moving flow.
        const blur = findChild(np, "blurBackdrop"), flow = findChild(np, "flowBackdrop");
        switcher.open = true;
        wait(200);
        mouseClick(findChild(np, "backdrop-flow"));
        compare(Player.settings.backdrop, "flow");
        verify(flow.visible && !blur.visible);
        verify(switcher.open, "the background is picked without closing");
        mouseClick(findChild(np, "backdrop-blur"));
        compare(Player.settings.backdrop, "blur");
        verify(blur.visible && !flow.visible);
        switcher.open = false;
    }

    // ---- Home: the three shelves come from Navidrome.
    function test_home_loads_library() {
        const home = create("HomePage.qml", { width: 1200, height: 800 });
        tryVerify(function () { return home.recent.length === 4 && home.newest.length === 4; }, 5000);
        tryVerify(function () { return home.pick !== null; }, 5000, "an album to rediscover");
        verify(findChild(home, "resume").visible);
        // One a session: a Home made again (back from a page) keeps it.
        const again = create("HomePage.qml", { width: 1200, height: 800 });
        compare(again.pick, home.pick);
        mouseClick(findChild(home, "reroll"));
        tryVerify(function () { return home.pick !== null; }, 5000);
    }

    // ---- Home as on the phone: Resume, what plays, the album to rediscover, New; a wide window
    // has the album beside what plays, a narrow one under it.
    function test_home_order_data() {
        return [{ tag: "wide", width: 1200, side: true }, { tag: "narrow", width: 560, side: false }];
    }
    function test_home_order(data) {
        const pick = Nav.homePick;
        try {
            Nav.homePick = { id: "pick", title: "Picked", artist: "A", cover: "" };
            const home = create("HomePage.qml", { width: data.width, height: 800 });
            tryVerify(function () { return home.recent.length === 4 && home.newest.length === 4; }, 5000);
            home.recent = [{ id: "r1", title: "R", artist: "A", cover: "" }];
            home.newest = [{ id: "n1", title: "N", artist: "A", cover: "" }];
            const box = function (name) {
                const o = findChild(home, name);
                verify(o.visible, name);
                const p = o.mapToItem(home.contentItem, 0, 0);
                return { x: p.x, y: p.y, right: p.x + o.width, foot: p.y + o.height };
            };
            tryVerify(function () { return findChild(home, "lucky").opacity === 1; }, 3000);
            const resume = box("resume"), lucky = box("lucky"), karaoke = box("karaoke"), art = box("pick"), news = box("news");
            verify(resume.foot < lucky.y, "Resume first");
            compare(lucky.x, resume.x);
            if (data.side) {
                verify(art.x > lucky.right, "the album beside what plays");
                verify(art.y < karaoke.foot);
            } else {
                verify(art.y > karaoke.foot, "the album under what plays");
                compare(art.x, resume.x);
            }
            verify(news.y > art.foot && news.y > karaoke.foot, "New last");
        } finally {
            Nav.homePick = pick;
        }
    }

    // ---- The album to rediscover starts to play: another takes its place, also when Home was away.
    function test_home_pick_played() {
        const pick = Nav.homePick;
        const ahead = Api.known.nextPick;
        const other = function (id) { Api.known.nextPick = JSON.stringify({ id: id, title: id, artist: "A", cover: "" }); };
        const song = function (albumId) { return { id: "s", title: "S", artist: "A", album: "P", albumId: albumId, cover: "", duration: 100, starred: false }; };
        try {
            Player.play([song("another")], 0);
            Nav.homePick = { id: "pick", title: "Picked", artist: "A", cover: "" };
            const home = create("HomePage.qml", { width: 1200, height: 800 });
            other("next");
            Player.play([song("elsewhere")], 0);
            compare(home.pick.id, "pick", "another album plays: it stays");
            Player.play([song("pick")], 0);
            tryVerify(function () { return home.pick && home.pick.id === "next"; }, 2000, "it plays: another one");
            home.destroy();
            wait(50);
            other("later");
            Player.play([song("next")], 0);
            const again = create("HomePage.qml", { width: 1200, height: 800 });
            tryVerify(function () { return again.pick && again.pick.id === "later"; }, 2000, "played with Home away");
        } finally {
            Player.queue = [];
            Nav.homePick = pick;
            Api.known.nextPick = ahead;
        }
    }

    // ---- Home opened offline (with the session, before the network): filled once it answers.
    function test_home_late_network() {
        const url = Api.settings.url;
        const ahead = Api.known.nextPick;
        try {
            Api.settings.url = "http://127.0.0.1:1";
            Api.known.nextPick = "";
            Nav.homePick = null;
            let home = create("HomePage.qml", { width: 1200, height: 800 });
            tryVerify(function () { return !Api.online; }, 5000);
            compare(home.pick, null, "offline, none picked ahead: none");
            Api.settings.url = url;
            tryVerify(function () { return home.pick !== null && home.recent.length === 4; }, 9000, "loaded again once online");
            Api.settings.url = "http://127.0.0.1:1";
            Api.known.nextPick = JSON.stringify({ id: "ahead", title: "Ahead", artist: "A", cover: "" });
            Nav.homePick = null;
            home = create("HomePage.qml", { width: 1200, height: 800 });
            compare(home.pick.id, "ahead", "offline: the album picked ahead, at once");
        } finally {
            Api.settings.url = url;
            Api.known.nextPick = ahead;
        }
    }

    // ---- Library › Favorites: the liked albums; Home's Coup de foudre plays the liked songs.
    function test_favorites_page() {
        const page = create("AlbumsPage.qml", { width: 1200, height: 800, type: "starred" });
        tryVerify(function () { return page.albums.length === 4; }, 5000);
        const home = create("HomePage.qml", { width: 1200, height: 800 });
        Player.queue = [];
        mouseClick(findChild(home, "playFavorites"));
        tryVerify(function () { return Player.queue.length > 0 && Player.index === 0; }, 5000, "the heart plays the liked songs");
    }

    // ---- Karaoke from Home: songs mixed, karaoke on, the lyrics full screen.
    function test_home_karaoke() {
        const home = create("HomePage.qml", { width: 1200, height: 800 });
        Player.queue = [];
        mouseClick(findChild(home, "karaoke"));
        tryVerify(function () { return Player.queue.length > 0 && Player.karaoke && Nav.lyrics; }, 5000);
        Player.settings.karaoke = false;
        Nav.lyrics = false;
    }

    // ---- The four actions: the glyph is drawn at rest, as on the phone; a hover that comes
    // back while its animation still runs keeps it drawn (not the gold circle alone).
    function test_home_action_glyphs() {
        const home = create("HomePage.qml", { width: 1200, height: 800 });
        const names = ["lucky", "radio", "playFavorites", "karaoke"];
        const acts = names.map(function (n) { return findChild(home, n); });
        tryVerify(function () { return acts.every(function (a) { return a.opacity === 1; }); }, 2000, "the entrance");
        const glyphs = acts.map(function (a) {
            return findChildren(a, "").filter(function (c) { return c.kind !== undefined && c.on !== undefined; })[0];
        });
        const drawn = glyphs.map(function (g) { return g.children.filter(function (c) { return c.visible; })[0]; });
        drawn.forEach(function (d, i) { compare(d.opacity, 1, names[i] + ": the glyph at rest"); });
        for (let i = 0; i < acts.length; i++) {
            mouseMove(acts[i]);
            tryVerify(function () { return glyphs[i].on; }, 1000, names[i] + ": the hover");
            mouseMove(home, 10, 10);
            mouseMove(acts[i]); // back at once, its animation still running
            wait(300);
            compare(drawn[i].opacity, 1, names[i] + ": a quick re-hover keeps the glyph");
        }
        mouseMove(home, 10, 10);
    }

    // ---- Home's plays: at work until the songs come; none found, it says so. The queue's
    // end rolls the dice; the volume icon follows the volume.
    function test_home_play_answers() {
        const spy = Qt.createQmlObject("import QtTest; SignalSpy { signalName: 'nothing' }", root);
        spy.target = Player;
        try {
            let give = null;
            Player.begin("lucky", function (cb) { give = cb; }, function (l) { Player.play(l, 0); });
            compare(Player.starting, "lucky");
            const home = create("HomePage.qml", { width: 1200, height: 700 });
            verify(findChild(home, "lucky").busy);
            give([]);
            compare(Player.starting, "");
            compare(spy.count, 1);
            compare(spy.signalArguments[0][0], "lucky");
            tryVerify(function () { return findChild(home, "nothingNote").text === qsTrId("ryugin-la-nothing_to_play"); });
            Player.play([{ id: "s0", title: "a", artist: "b", album: "c", albumId: "a", cover: "" }], 0);
            Player.repeat = "off";
            const panel = create("QueuePanel.qml", { width: 360, height: 600 });
            tryVerify(function () { return findChild(panel, "queueDice") !== null && findChild(panel, "queueDice").visible; }, 2000, "the last song: the dice");
            const bar = create("PlayerBar.qml", { width: 1200 });
            const was = Player.settings.volume;
            const mute = findChildren(bar, "").filter(function (c) { return c.level !== undefined; })[0];
            Player.setVolume(0);
            compare(mute.icon, "volume-x");
            Player.setVolume(0.2);
            compare(mute.icon, "volume");
            Player.setVolume(0.5);
            compare(mute.icon, "volume-1");
            Player.setVolume(0.9);
            compare(mute.icon, "volume-2");
            Player.setVolume(was);
            // The desktop with pactl (Go): played at full, the volume the stream's.
            const bridge = Qt.createQmlObject("import QtQuick; QtObject {}", root);
            Player.bridge = bridge;
            Player.command({ cmd: "systemVolume", available: true });
            verify(Player.systemVolume);
            Player.setVolume(0.3);
            compare(JSON.parse(bridge.objectName).volume, 0.3, "MPRIS: the stream's");
            Player.command({ cmd: "systemVolume", value: 0.6 }); // changed in the mixer
            compare(Player.settings.volume, 0.6);
            verify(findChild(bar, "volume").visible);
            Player.command({ cmd: "systemVolume", available: false }); // no pactl: the system's alone
            verify(!Player.systemVolume && !findChild(bar, "volume").visible);
            Player.systemVolume = true;
            Player.settings.volume = was;
            Player.bridge = null;
        } finally {
            spy.destroy();
            Player.starting = "";
        }
    }

    // ---- A playlist: its owner renames it and takes a song out (by its place in the whole
    // playlist, a search on); another user's is shared and played only.
    function test_playlist_edits() {
        const page = create("PlaylistPage.qml", { width: 1000, height: 700, playlistId: "p1", name: "Ambient" });
        tryVerify(function () { return page.tracks.length === 3 && page.editable; }, 5000);
        verify(findChild(page, "renamePlaylist").visible);
        mock.calls(true);
        findChild(page, "renamePlaylist").clicked();
        const field = findChild(page, "playlistNewName");
        tryVerify(function () { return field.visible; });
        compare(field.text, "Ambient");
        field.text = "Night";
        field.accepted();
        tryCompare(page, "name", "Night", 5000);
        verify(mock.called("updatePlaylist", "playlistId=p1&name=Night"));
        verify(!page.renaming);
        page.startSearch();
        findChild(page, "titleSearch").text = "Feel";
        const list = findChildren(page, "").filter(function (c) { return c.playlistId === "p1" && c.all !== undefined; })[0];
        tryVerify(function () { return list.tracks.length === 1; });
        mock.calls(true);
        list.removeSong(list.tracks[0]);
        tryVerify(function () { return mock.called("updatePlaylist", "songIndexToRemove=2"); }, 5000, "its place in the whole playlist");
        const theirs = create("PlaylistPage.qml", { width: 1000, height: 700, playlistId: "p2", name: "Theirs" });
        tryVerify(function () { return theirs.tracks.length === 3; }, 5000);
        verify(!theirs.editable);
        verify(!findChild(theirs, "renamePlaylist").visible && !findChild(theirs, "deletePlaylist").visible);
        verify(Api.mine("u") && !Api.mine("someone"));
    }

    // ---- A playlist: Delete asks again in place, then deletes it and goes back.
    function test_delete_playlist() {
        const page = create("PlaylistPage.qml", { width: 1000, height: 700, playlistId: "p1", name: "Ambient" });
        tryVerify(function () { return page.editable; }, 5000);
        const back = Qt.createQmlObject("import QtTest; SignalSpy { signalName: 'back' }", root);
        back.target = Nav;
        try {
            findChild(page, "deletePlaylist").clicked();
            verify(page.confirming);
            verify(findChild(page, "confirmDelete").visible);
            findChild(page, "confirmDelete").clicked();
            tryCompare(back, "count", 1);
        } finally {
            back.destroy();
        }
    }

    // ---- Settings › Home: rows hidden and moved, Home follows.
    // ---- Settings › Shortcuts: click an action, press its new keys; taken from another action
    // that had them; Escape keeps them; Reset puts them all back.
    function test_settings_shortcuts() {
        const page = create("SettingsPage.qml", { width: 760, height: 560 }); // past the test window: clicked() for a click
        page.section = "shortcuts";
        try {
            const next = findChild(page, "keys-next"), previous = findChild(page, "keys-previous");
            next.clicked();
            keyClick(Qt.Key_N, Qt.ControlModifier);
            compare(Nav.keys("next"), ["Ctrl+N"]);
            previous.clicked();
            keyClick(Qt.Key_Control); // a modifier alone: it waits
            keyClick(Qt.Key_N, Qt.ControlModifier);
            compare(Nav.keys("previous"), ["Ctrl+N"]);
            compare(Nav.keys("next"), [], "taken by Previous song");
            next.clicked();
            keyClick(Qt.Key_Escape);
            compare(Nav.keys("next"), []);
            next.clicked();
            keyClick(Qt.Key_F5);
            keyClick(Qt.Key_Space); // done listening: a key now is no new shortcut
            compare(Nav.keys("next"), ["F5"]);
            next.clicked();
            keyClick(Qt.Key_Left, Qt.AltModifier | Qt.ShiftModifier | Qt.MetaModifier);
            compare(Nav.keys("next"), ["Alt+Shift+Meta+Left"]);
        } finally {
            findChild(page, "resetKeys").clicked();
        }
        compare(Nav.keys("play"), ["Space", "Ctrl+Space"]);
        compare(Nav.keys("next"), ["Ctrl+Right"]);
        compare(Nav.keys("queue"), ["Ctrl+J"]);
    }

    // ---- Search in a page: the field in the title's place keeps what matches; Escape shows all.
    function test_page_search() {
        const albums = create("AlbumsPage.qml", { width: 1200, height: 800 });
        const grid = findChild(albums, "albumGrid");
        tryVerify(function () { return grid.count === 4; }, 5000);
        albums.startSearch();
        const field = findChild(albums, "titleSearch");
        verify(field.visible && field.activeFocus);
        keyClick("z"); keyClick("z"); keyClick("z");
        compare(grid.count, 0, "nothing matches");
        keyClick(Qt.Key_Escape);
        verify(!field.visible);
        compare(grid.count, 4, "all again");
        const artists = create("ArtistsPage.qml", { width: 1200, height: 800 });
        tryVerify(function () { return artists.artists.length > 0; }, 5000);
        artists.startSearch();
        keyClick("z"); keyClick("z"); keyClick("z");
        compare(artists.filter, "zzz");
    }

    // ---- Search: the sidebar's entry asks for the search page; its field takes the typing.
    function test_search_page() {
        const side = create("Sidebar.qml", { height: 800 });
        const asked = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "openSearch" }', testCase);
        asked.target = Nav;
        mouseClick(findChild(side, "sideSearch"));
        compare(asked.count, 1);
        const page = create("SearchPage.qml", { width: 1200, height: 800 });
        const field = findChild(page, "searchField");
        tryVerify(function () { return field.activeFocus; }, 2000, "ready to type");
        keyClick("y");
        keyClick("o");
        compare(page.query, "yo");
        tryVerify(function () { return page.result.songs.length + page.result.albums.length + page.result.artists.length > 0; }, 5000);
    }

    // ---- The sidebar's Queue: opens and closes the queue, counts its songs; a liked song has a heart, × removes it.
    function test_side_queue() {
        Player.queue = [{ id: "s0", title: "a", artist: "b", album: "c", albumId: "a", cover: "", starred: true }];
        try {
            const side = create("Sidebar.qml", { height: 800 });
            const entry = findChild(side, "sideQueue");
            compare(entry.count, "1");
            mouseClick(entry);
            verify(Nav.queue);
            mouseClick(entry);
            verify(!Nav.queue);
            const panel = create("QueuePanel.qml", { width: 360, height: 600 });
            tryVerify(function () { return findChildren(panel, "").some(function (c) { return c.name === "heart-fill" && c.visible; }); }, 2000);
            compare(findChildren(panel, "queueRemove").length, 0, "no × until a hover");
            // Add to playlist › New playlist: a name field; × or Escape cancels.
            const newPlaylist = function () {
                findChild(panel, "savePlaylist").clicked();
                tryVerify(function () { return panel.picker.opened; });
                compare(panel.picker.itemAt(0).objectName, "queueNewPlaylist");
                panel.picker.itemAt(0).triggered();
                panel.picker.close();
            };
            newPlaylist();
            const name = findChild(panel, "playlistName");
            verify(name.visible);
            keyClick(Qt.Key_Escape);
            verify(!name.visible, "Escape cancels");
            newPlaylist();
            findChild(panel, "cancelPlaylist").clicked();
            verify(!name.visible, "× cancels");
            // Its grip moves a song.
            Player.queue = Player.queue.concat([{ id: "s1", title: "d", artist: "b", album: "c", albumId: "a", cover: "" }]);
            const grips = function () { return findChildren(panel, "queueGrip").filter(function (g) { return g.parent.visible; }); };
            tryVerify(function () { return grips().length === 2; });
            const grip = grips().sort(function (a, b) { return a.mapToItem(panel, 0, 0).y - b.mapToItem(panel, 0, 0).y; })[0];
            mousePress(grip, 10, 10);
            mouseMove(grip, 10, 30);
            mouseMove(grip, 10, 50);
            mouseRelease(grip, 10, 50);
            compare(Player.queue.map(function (t) { return t.id; }).join(" "), "s1 s0", "dragged down by one");
            // × takes the song out; it is made on hover only (a long queue scrolls lighter).
            const remove = function () { return findChildren(panel, "queueRemove"); };
            mouseMove(grips()[0], 20, 10);
            tryVerify(function () { return remove().length === 1; }, 1000, "× on the row under the pointer");
            remove()[0].clicked();
            compare(Player.queue.length, 1);
        } finally {
            Player.queue = [];
        }
    }

    // ---- An album hidden from its page is listed in Settings, where its eye shows it again.
    // ---- Share: only with the setting on and the server sharing; the link in the clipboard.
    function test_share_album() {
        const was = Api.settings.share;
        try {
            Api.settings.share = false;
            Api.askShares();
            tryCompare(Api, "serverShares", true, 5000);
            const page = create("AlbumPage.qml", { albumId: "a", width: 1000, height: 800 });
            tryVerify(function () { return page.album !== null; }, 5000);
            const button = findChild(page, "shareAlbum");
            verify(!button.visible, "off until the setting is on");
            const settings = create("SettingsPage.qml", { width: 800, height: 900 });
            const toggle = findChild(settings, "shareToggle");
            Api.serverShares = false;
            verify(!toggle.enabled && !toggle.checked, "the server does not share: off, not to be turned on");
            Api.serverShares = true;
            toggle.toggled(true);
            verify(Api.settings.share);
            verify(button.visible);
            mock.calls(true);
            button.clicked();
            // The mock's links are on 127.0.0.1: copied, and said to open at home only.
            tryCompare(Nav, "shared", "home", 5000);
            compare(button.text, qsTrId("ryugin-la-link_copied_home"));
            verify(mock.called("createShare", "id=a&description=Green"));
            compare(Nav.clip.text, "http://127.0.0.1:4533/share/s1");
            tryCompare(Nav, "shared", "", 3000);
            const share = function (item) {
                let got = null;
                Api.share(item, function (u, home) { got = { url: u, home: home }; });
                tryVerify(function () { return got !== null; }, 5000);
                return got;
            };
            mock.calls(true);
            compare(share({ id: "b", name: "B", ids: ["t6", "t5"] }).url, "http://127.0.0.1:4533/share/s2", "the same songs: the same link");
            verify(!mock.called("createShare"), "not a new one");
            share({ id: "c", name: "C", ids: ["t7", "t8", "t9"] });
            verify(mock.called("createShare", "id=c"), "one song of it shared: not the album's link");
            compare(share({ id: "t7", name: "T", ids: ["t7"] }).url, "http://127.0.0.1:4533/share/s3", "the song's own link");
            mock.calls(true);
            share({ id: "t1", name: "T", ids: ["t1"] });
            verify(mock.called("createShare", "id=t1"), "its link ended: a new one");
            // Two taps before Navidrome answers: one link.
            mock.calls(true);
            let n = 0;
            Api.share({ id: "x", name: "X", ids: ["x"] }, function (u) { n++; });
            Api.share({ id: "x", name: "X", ids: ["x"] }, function (u) { n++; });
            tryVerify(function () { return n === 2; }, 5000);
            compare(mock.calls(false).filter(function (c) { return c.startsWith("createShare?"); }).length, 1);
            // Refused: no link, the button says so.
            const refused = share({ id: "refused", name: "R", ids: ["r"] });
            compare(refused.url, "");
            verify(Api.error !== "");
            Nav.share({ id: "refused", name: "R", ids: ["r"] });
            tryCompare(Nav, "shared", "failed", 5000);
            compare(Nav.shareText("refused"), qsTrId("ryugin-la-no_link"));
        } finally {
            Api.settings.share = was;
        }
    }
    function test_hide_album() {
        const known = Api.known.albums;
        try {
            mock.calls(true);
            const page = create("AlbumPage.qml", { albumId: "a", width: 1000, height: 800 });
            tryVerify(function () { return page.album !== null; }, 5000);
            const button = findChild(page, "hideAlbum");
            compare(button.text, "Hide album");
            button.clicked();
            tryVerify(function () { return mock.called("setRating", "id=a&rating=1"); }, 5000);
            compare(button.text, "Show album");
            const settings = create("SettingsPage.qml", { width: 800, height: 900 });
            const hidden = findChild(settings, "hiddenAlbums");
            verify(hidden.visible);
            const eye = findChildren(hidden, "").filter(function (c) { return c.icon === "eye"; });
            compare(eye.length, 1);
            eye[0].clicked();
            tryVerify(function () { return mock.called("setRating", "id=a&rating=0"); }, 5000);
            verify(!hidden.visible, "none hidden: no list");
            compare(button.text, "Hide album");
        } finally {
            Api.known.albums = known;
        }
    }

    // ---- The preferences show the version the build set.
    function test_settings_version() {
        Qt.application.version = "9.8.7";
        const about = findChild(create("SettingsPage.qml", { width: 800, height: 900 }), "about");
        verify(about.text.indexOf("Ryūgin 龍吟 9.8.7,") === 0, about.text);
        Qt.application.version = "";
    }

    // ---- The cache: songs off hides their size, not the covers; sizes read in MB, then GB.
    function test_settings_cache() {
        const page = create("SettingsPage.qml", { width: 800, height: 900, section: "cache" });
        const toggle = findChild(page, "cacheToggle");
        const limit = findChild(page, "cacheLimit");
        try {
            verify(toggle.checked && limit.visible);
            mouseClick(toggle);
            verify(!Player.settings.cache);
            verify(!limit.visible, "off: no size");
            page.showUsed({ songs: 5 << 20, covers: 3 * 1024 * 1024 * 1024 });
            compare(findChild(page, "cacheSize").desc, "5 MB used");
            compare(findChild(page, "coverCache").desc, "3.0 GB used · every album's, kept offline");
            verify(findChild(page, "coverCache").visible, "covers: always kept");
        } finally {
            Player.settings.cache = true;
        }
    }

    // ---- The close button: the phone's way out of the settings.
    function test_settings_close() {
        const page = create("SettingsPage.qml", { width: 800, height: 900 });
        let closed = false;
        page.closeRequested.connect(function () { closed = true; });
        const x = findChild(page, "settingsClose");
        verify(x.visible, "a server is set: it can close");
        mouseClick(x);
        verify(closed);
    }

    // ---- The mouse wheel on the volume: 5 % a notch.
    function test_volume_wheel() {
        const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root);
        const v = findChild(w.contentItem, "volume");
        waitForRendering(w.contentItem);
        Player.setVolume(0.5);
        mouseWheel(v, v.width / 2, v.height / 2, 0, 120);
        fuzzyCompare(Player.settings.volume, 0.55, 0.001);
        mouseWheel(v, v.width / 2, v.height / 2, 0, -240);
        fuzzyCompare(Player.settings.volume, 0.45, 0.001);
        Player.setVolume(0.8);
    }

    // ---- The window border in the song's colours (Go writes it for Umbriel): sent once the
    // tone has faded in; none with Follow album colours off.
    QtObject {
        id: borderCatcher
        property var border: null
        onObjectNameChanged: function () {
            const m = JSON.parse(borderCatcher.objectName);
            if (m.border)
                border = m.border;
        }
    }
    function test_window_border_follows_song() {
        Theme.settings.followCover = true;
        const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root);
        verify(w);
        Player.bridge = borderCatcher;
        borderCatcher.border = null;
        tryVerify(function () { return borderCatcher.border !== null; }, 3000, "the border is sent");
        compare(borderCatcher.border.focused, w.opaque(Theme.gold));
        compare(borderCatcher.border.unfocused, w.opaque(Theme.bg));
        verify(/^#[0-9a-f]{6}$/.test(borderCatcher.border.focused), borderCatcher.border.focused);
        Theme.settings.followCover = false;
        tryVerify(function () { return borderCatcher.border.focused === ""; }, 4000, "off: the user's own border");
        compare(borderCatcher.border.unfocused, "");
        Theme.settings.followCover = true;
        Player.bridge = null;
    }

    // ---- Main window: history, search, Go commands, the tray.
    // ---- A new scan in Navidrome: the lists reload in place; the same scan, nothing.
    // ---- Settings › Library › Scan: Navidrome scans, the pages reload at its end.
    function test_settings_scan() {
        Api.lastScan = "before"; // the mark of an older scan
        const page = create("SettingsPage.qml", { width: 800, height: 900 });
        const button = findChild(page, "scanButton");
        verify(findChild(page, "scan").visible);
        let changed = false;
        const mark = function () { changed = true; };
        Api.libraryChanged.connect(mark);
        try {
            mock.calls(true);
            mouseClick(button);
            tryVerify(function () { return mock.called("startScan"); }, 5000);
            tryVerify(function () { return changed && !Api.scanning; }, 5000);
            compare(Api.songTotal, 1234);
        } finally {
            Api.libraryChanged.disconnect(mark);
        }
    }

    function test_library_refresh() {
        const home = create("HomePage.qml", { width: 1200, height: 800 });
        const albums = create("AlbumsPage.qml", { width: 1200, height: 800 });
        const artists = create("ArtistsPage.qml", { width: 1200, height: 800 });
        const artist = create("ArtistPage.qml", { artistId: "ar1", width: 1200, height: 800 });
        tryVerify(function () { return artist.loaded && home.newest && albums.albums.length > 0 && artists.artists.length > 0; }, 5000);
        Api.lastScan = "";
        Api.checkLibrary(); // the mark
        tryVerify(function () { return Api.lastScan !== ""; }, 5000);
        let scans = 0;
        const count = function () { scans++; };
        Api.scanned.connect(count); // the new songs' lyrics looked at (Player)
        mock.calls(true);
        Api.checkLibrary(); // the same scan
        wait(300);
        verify(!mock.called("getAlbumList2") && !mock.called("getArtists"), "no new scan, no reload");
        compare(scans, 0);
        mock.scan();
        Api.checkLibrary();
        tryVerify(function () { return mock.called("getAlbumList2", "type=newest") && mock.called("getAlbumList2", "alphabeticalByName") && mock.called("getArtists"); }, 5000);
        tryVerify(function () { return mock.called("getArtist", "id=ar1"); }, 5000, "the artist's page too");
        compare(scans, 1);
        Api.scanned.disconnect(count);
        verify(home.newest.length > 0 && albums.albums.length > 0, "the old lists stay while the new ones come");
        // A scan still running: asked again on its own until it ends, then the reload.
        mock.scan(true);
        Api.checkLibrary();
        tryVerify(function () { return Api.scanWait.running; }, 5000);
        mock.calls(true);
        Api.scanWait.interval = 100;
        mock.scan();
        tryVerify(function () { return mock.called("getAlbumList2", "alphabeticalByName"); }, 5000);
        verify(!Api.scanWait.running, "the scan ended: no more asking");
        Api.scanWait.interval = 30000;
    }

    // ---- Its menu again: the page is kept (no blink), scrolled to the top; from an album
    // opened there, back to that same page.
    function test_menu_again_keeps_the_page() {
        const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root, { height: 500 });
        w.go("home");
        let greeting = null;
        tryVerify(function () { greeting = findChild(w.contentItem, "home"); return greeting !== null; });
        let page = greeting;
        while (page && page.contentY === undefined)
            page = page.parent;
        tryVerify(function () { return page.contentHeight > page.height; }, 5000);
        page.contentY = 300;
        w.go("home");
        compare(findChild(w.contentItem, "home"), greeting, "the same page, not a new one");
        tryCompare(page, "contentY", page.originY, 2000, "back to the top");
        Nav.openAlbum("a");
        w.go("home");
        tryCompare(findChild(w.contentItem, "home"), "visible", true);
        compare(findChild(w.contentItem, "home"), greeting, "back to the page as it was");
    }

    // ---- The window resized: the closed player stays out of sight (it slid in, following
    // the height); opened, it fills the window at once.
    function test_resize_keeps_the_player_closed() {
        const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root);
        const np = findChild(w.contentItem, "nowPlaying");
        verify(!np.visible);
        let shown = false;
        const seen = function () { shown = shown || np.visible; };
        np.visibleChanged.connect(seen);
        const h = w.contentItem.height;
        w.height += 200;
        tryVerify(function () { return w.contentItem.height > h; }, 2000);
        wait(100);
        np.visibleChanged.disconnect(seen);
        verify(!shown, "closed: nothing slides in");
        Nav.lyrics = true;
        tryCompare(np, "y", 0);
        w.height -= 100;
        compare(np.y, 0, "open: still in place");
        compare(np.height, w.contentItem.height);
        Nav.lyrics = false;
        tryVerify(function () { return !np.visible; }, 2000);
    }

    // ---- The gear opens Navidrome as a popup; a second click closes it.
    function test_settings_popup() {
        const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root);
        w.go("albums");
        w.go("settings");
        tryVerify(function () { return w.settingsOpen; });
        compare(w.section, "albums", "the page under the popup stays");
        w.go("settings");
        tryVerify(function () { return !w.settingsOpen; }, 1000, "the gear closes it again");
        w.go("settings");
        tryVerify(function () { return w.settingsOpen; });
        w.go("home"); // any page closes it
        tryVerify(function () { return !w.settingsOpen; });
        compare(w.section, "home");
    }

    // ---- Global menu (menu.go) commands reach the window.
    function test_menu_commands() {
        const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root);
        let n = 0;
        const send = function (c) { c.n = ++n; w.goCommand = JSON.stringify(c); };
        send({ cmd: "go", page: "artists" });
        compare(w.section, "artists");
        const lyrics = Nav.lyrics, queue = Nav.queue;
        send({ cmd: "nowPlaying" });
        compare(Nav.lyrics, !lyrics);
        send({ cmd: "nowPlaying" });
        send({ cmd: "queue" });
        compare(Nav.queue, !queue);
        send({ cmd: "queue" });
        send({ cmd: "backdrop", value: "flow" });
        compare(Player.settings.backdrop, "flow");
        send({ cmd: "backdrop", value: "blur" });
        compare(Player.settings.backdrop, "blur");
        const repeat = Player.repeat;
        send({ cmd: "repeat" });
        verify(Player.repeat !== repeat);
        Player.repeat = repeat;
        Player.play(albumTracks(), 0);
        const starred = !!Player.current.starred;
        send({ cmd: "like" });
        compare(!!Player.current.starred, !starred);
        send({ cmd: "like" });
        send({ cmd: "lucky" });
        tryVerify(function () { return Player.queue.length > 0 && Player.index === 0; });
    }

    // ---- The layout popup is frosted glass over what lies behind it.
    function test_switcher_frost() {
        const np = create("NowPlaying.qml", { width: 1280, height: 820 });
        const frost = findChild(np, "frost");
        verify(frost);
        verify(frost.blurEnabled && frost.blur > 0);
        verify(frost.source);
    }

    // ---- Phone (Sailfish OS): tabs at the bottom, no rail, compact bar, one column, and the
    // fullscreen player as the cover over its controls with lyrics in its place.
    function test_phone() {
        Nav.phone = true;
        try {
            const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root, { width: 432, height: 900 });
            const tabs = findChild(w.contentItem, "tabs");
            compare(w.topInset, 36, "upright: room for the notch");
            const search = findChild(w.contentItem, "search");
            verify(search.mapToItem(null, 0, 0).y >= 36, "the search field is under the notch's band");
            verify(search.mapToItem(null, 0, 0).x + search.width <= 432, "the search field fits the screen");
            verify(tabs.visible && tabs.height > 0);
            waitForRendering(w.contentItem); // its own window: clicks wait until it is shown
            mouseClick(findChild(tabs, "tab-albums"));
            compare(w.section, "albums");
            let albums = null;
            tryVerify(function () { albums = findChild(w.contentItem, "albumGrid"); return albums !== null && albums.width > 0; });
            compare(albums.columns, 2, "two columns of albums, not one and half the width empty");
            w.width = 354; // the Jolla Phone's width
            compare(albums.columns, 2, "two columns on the narrowest phone too");
            compare(albums.cellHeight - albums.card - albums.titles, albums.cellWidth - albums.card, "the same gap between rows as between cards");
            // On its side: the pages move to a rail at the left.
            w.width = 900;
            w.height = 432;
            const rail = findChild(w.contentItem, "sidebar");
            tryVerify(function () { return !tabs.visible && rail.visible && rail.width > 0; }, 1000, "a rail, no tabs");
            tryVerify(function () { return albums.columns >= 4; }, 1000, "more columns on its side");
            w.width = 432;
            w.height = 900;
            tryVerify(function () { return tabs.visible && !rail.visible; }, 1000, "upright: tabs again");
            mouseClick(findChild(tabs, "tab-settings"));
            tryVerify(function () { return w.settingsOpen; });
            w.go("home");

            const np = create("NowPlaying.qml", { width: 432, height: 900, topInset: 36 });
            verify(findChild(np, "lyricLines").mapToItem(np, 0, 0).y >= 36, "nothing under the notch");
            compare(np.layout, "controls");
            verify(!np.showLyrics, "a phone opens on the cover");
            compare(np.chrome, 1, "no hover on a phone: the buttons stay");
            verify(!findChild(np, "layoutButton").visible);
            Player.lyrics = [{ time: 0, text: "a" }];
            Player.lyricsSynced = true;
            np.showLyrics = true;
            verify(np.lyricVisible);
            const lines = findChild(np, "lyricLines");
            const p = lines.mapToItem(np, 0, 0);
            verify(p.x >= 0 && p.x + lines.width <= np.width, "lyrics fit the screen");
            verify(findChild(np, "lyricsToggle").visible, "a button shows the lyrics");
            // The playlist takes the cover's place: one fades out, then the other in.
            np.showLyrics = false;
            const ctl = findChild(np, "controlsGrid").parent, list = findChild(np, "queuePanel");
            tryCompare(ctl, "opacity", 1);
            for (const open of [true, false]) {
                np.showQueue = open;
                for (let t = 0; t < 600; t += 20) {
                    verify(ctl.opacity === 0 || list.opacity === 0, "cover and playlist both shown: " + open + " " + t + " " + ctl.opacity + " " + list.opacity);
                    wait(20);
                }
                compare(list.opacity, open ? 1 : 0);
                compare(ctl.opacity, open ? 0 : 1);
            }

            // On its side: the cover beside its controls, inside the screen; the queue has room.
            w.width = 900; w.height = 400; // the phone turns
            tryCompare(w, "topInset", 0); // on its side the system keeps the notch's band
            const side = create("NowPlaying.qml", { width: 900, height: 400 });
            verify(side.wide);
            const box = findChild(side, "controlsCoverBox"), grid = findChild(side, "controlsGrid");
            const b = box.mapToItem(side, 0, 0), gp = grid.mapToItem(side, 0, 0);
            verify(b.y >= 0 && b.y + box.height <= side.height, "the cover fits the height");
            verify(gp.x >= 0 && gp.x + grid.width <= side.width, "cover and controls fit the width");
            const q = findChild(side, "queuePanel");
            verify(q.height >= side.height - 40, "the queue takes the screen's height");
        } finally {
            Nav.phone = false;
        }
    }

    // A double tap on the cover opens the playlist; pulling down from above the cover closes.
    function test_now_playing_gestures() {
        Nav.phone = true;
        try {
            Player.queue = [{ id: "s0", title: "a", artist: "b", album: "c", albumId: "a", artistId: "ar1", cover: "" }];
            const np = create("NowPlaying.qml", { width: 432, height: 900, topInset: 36 });
            Nav.lyrics = true;
            waitForRendering(np);
            const cb = findChild(np, "controlsCoverBox");
            mouseClick(cb);
            verify(!np.showQueue, "one tap is not enough");
            mouseClick(cb);
            tryVerify(function () { return np.showQueue; }, 2000, "a double tap opens the playlist");
            np.showQueue = false;
            const zone = findChild(np, "pullZone");
            verify(zone.height > 100, "the space above the cover pulls");
            // A slow pull: 60 px over 0.6 s.
            const x = np.width / 2, y = zone.height - 20;
            mousePress(zone, x, y);
            for (let d = 4; d <= 60; d += 4) {
                mouseMove(zone, x, y + d, 40);
                verify(np.pull <= d - 4, "no jump by the drag threshold: " + np.pull + " at " + d);
            }
            verify(np.pull > 0 && np.pull <= 60, "follows the finger: " + np.pull);
            mouseRelease(zone, x, y + 60);
            verify(Nav.lyrics, "a short slow pull springs back");
            tryCompare(np, "pull", 0);
            mouseDrag(zone, x, y, 0, 300);
            verify(!Nav.lyrics, "a long pull closes");
            Nav.lyrics = true;
            tryCompare(np, "y", 0);
            mouseDrag(zone, x, y, 0, 80); // fast
            verify(!Nav.lyrics, "a flick down closes");
        } finally {
            Nav.phone = false;
            Nav.lyrics = false;
            Player.queue = [];
        }
    }

    // Sailfish's ways on a phone: swipe right to go back, remorse.
    function test_phone_sailfish_ways() {
        Nav.phone = true;
        try {
            const w = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root, { width: 432, height: 900 });
            const stack = findChild(w.contentItem, "stack");
            waitForRendering(w.contentItem);

            // Swipe right: back; a short swipe springs back.
            w.open("AlbumPage.qml", { albumId: "a" });
            compare(stack.depth, 2);
            tryCompare(stack, "busy", false);
            const swipe = function (dx) {
                mousePress(stack, 40, 500);
                for (let d = 10; d <= dx; d += 10)
                    mouseMove(stack, 40 + d, 500, 15);
                mouseRelease(stack, 40 + dx, 500);
            };
            swipe(60);
            compare(stack.depth, 2);
            tryCompare(stack.currentItem, "x", 0);
            swipe(250);
            tryCompare(stack, "depth", 1);

            // The bin clears after a few seconds; a tap on its bar cancels.
            Player.queue = [{ id: "s1", title: "A", artist: "B", album: "C", albumId: "c", artistId: "b", cover: "", duration: 100 },
                            { id: "s2", title: "D", artist: "B", album: "C", albumId: "c", artistId: "b", cover: "", duration: 100 }];
            const np = create("NowPlaying.qml", { width: 432, height: 900 });
            np.showQueue = true;
            const bar = findChild(np, "remorse");
            tryCompare(findChild(np, "queuePanel"), "opacity", 1);
            mouseClick(findChild(np, "clearQueue"));
            verify(bar.visible);
            compare(Player.queue.length, 2, "not at once");
            mouseClick(bar);
            verify(!bar.visible);
            wait(4500);
            compare(Player.queue.length, 2, "cancelled");
            mouseClick(findChild(np, "clearQueue"));
            tryVerify(function () { return Player.queue.length === 0; }, 6000, "cleared after the remorse");
        } finally {
            Nav.phone = false;
            Player.queue = [];
        }
    }

    function test_main_window() {
        const c = Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml"));
        verify(c.status === Component.Ready, c.errorString());
        const w = createTemporaryObject(c, root);
        verify(w);
        const stack = findChild(w.contentItem, "stack");
        verify(stack);

        w.go("albums");
        compare(w.section, "albums");
        compare(stack.depth, 1);
        w.open("AlbumPage.qml", { albumId: "a" });
        compare(stack.depth, 2);
        w.back();
        compare(stack.depth, 1);
        compare(w.ahead.length, 1);
        w.forward();
        compare(stack.depth, 2);
        compare(w.ahead.length, 0);
        w.back();
        w.back(); // nothing left: stays
        compare(stack.depth, 1);

        // The queue: docked beside the page, over the whole middle when the window is narrow.
        const queue = findChild(w.contentItem, "queueDock"), side = findChild(w.contentItem, "sidebar");
        Nav.queue = true;
        w.width = 1400;
        tryVerify(function () { return !queue.over && queue.width === Nav.layout.queueWidth; }, 2000);
        w.width = 900;
        tryVerify(function () { return queue.over && queue.width === w.contentItem.width - side.width; }, 2000);
        Nav.queue = false;

        Nav.search("yoshi");
        compare(stack.currentItem.objectName, "search");
        compare(stack.currentItem.query, "yoshi");
        const depth = stack.depth;
        Nav.search("hiro"); // same page, new query
        compare(stack.depth, depth);
        compare(stack.currentItem.query, "hiro");
        Nav.search(""); // cleared: back to the page before
        compare(stack.depth, depth - 1);
        verify(stack.currentItem.objectName !== "search");
        Nav.search(""); // not on the search page: nothing happens
        compare(stack.depth, depth - 1);
        const shown = stack.currentItem;
        if (shown.searchable) { // Ctrl+F on a page that searches itself: its field, no new page
            Nav.openSearch();
            compare(stack.currentItem, shown);
            verify(shown.filter === "" && findChild(shown, "titleSearch").visible);
            keyClick(Qt.Key_Escape);
        }
        Nav.home();
        Nav.openSearch(); // Home: the whole library's search page
        compare(stack.currentItem.objectName, "search");
        const at = stack.depth;
        Nav.openSearch(); // there already: its field, no second page
        compare(stack.depth, at);
        Nav.back();

        Player.play(albumTracks(), 0);
        w.goCommand = JSON.stringify({ cmd: "next", n: 1 });
        compare(Player.index, 1);
        w.goCommand = JSON.stringify({ cmd: "coverColor", color: "#3060c0", url: "http://elsewhere", n: 2 });
        verify(Theme.seed !== Qt.color("#3060c0"), "a colour for another cover is ignored");
        w.goCommand = JSON.stringify({ cmd: "coverColor", color: "#3060c0", url: Api.cover(Player.current.cover, 128), n: 3 });
        compare(Theme.seed, Qt.color("#3060c0"));
        compare(Theme.settings.lastTone, Qt.color("#3060c0"), "kept: the next start opens in it");
        w.goCommand = JSON.stringify({ cmd: "coverColor", color: "#3060c0", wash: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGMUUDBgYGBgYmBgYGBgAAAEigBkY8dNNAAAAABJRU5ErkJggg==", url: Api.cover(Player.current.cover, 128), n: 6 });
        verify(Theme.wash.startsWith("data:image/png"));

        w.hasTray = true;
        w.close();
        verify(!w.visible, "with a tray, closing hides");
        w.goCommand = JSON.stringify({ cmd: "toggleWindow", n: 4 });
        verify(w.visible);
        w.goCommand = JSON.stringify({ cmd: "toggleWindow", n: 5 });
        verify(!w.visible);
    }

    // ---- Offline (pins): a pinned album's card has the pin, gold, or while it downloads a
    // gold line as far as it got; offline, the cards not kept are faint, the songs not on
    // this device too, and one line over the player bar says so.
    // As a call with no answer leaves it (the URL kept: every cover would load anew).
    function offline(on) {
        Api.asked = true;
        Api.online = !on;
        compare(Api.offline, on);
    }
    function test_pinned_card_and_page() {
        try {
            const page = create("AlbumPage.qml", { albumId: "a", width: 1000, height: 800 });
            tryVerify(function () { return page.tracks.length === 3; }, 5000);
            const button = findChild(page, "pinAlbum");
            compare(button.text, "Download");
            button.clicked();
            verify(Api.isPinned("a"));
            compare(button.text, "Pinned");
            verify(button.held);
            const card = create("AlbumCard.qml", { album: album() });
            const mark = findChild(card, "pinMark");
            const line = findChild(card, "pinProgress");
            verify(mark.visible && !line.visible, "pinned: the pin");
            Api.pinsRead({ songs: { s0: { done: 9, total: 9, state: "done" }, s1: { done: 50, total: 100, state: "loading" } }, bytes: 9 });
            verify(!mark.visible && line.visible, "downloading: the line");
            compare(line.children[0].width, card.width * 0.5);
            compare(findChild(page, "keptNote").text, "2 songs not on this device");
            compare(findChildren(page, "onDevice").filter(function (l) { return l.active; }).length, 1, "a check on the song here");
            const other = create("AlbumCard.qml", { album: { id: "b", title: "Wet Land", artist: "Hiroshi Yoshimura", cover: "c" } });
            const main = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../../qml/Main.qml")), root);
            const lineOff = findChild(main.contentItem, "offlineLine");
            verify(!lineOff.visible);
            offline(true);
            compare(card.opacity, 1, "kept: as it is");
            compare(other.opacity, 0.45, "not kept: faint");
            verify(lineOff.visible);
            compare(lineOff.height, 24);
            offline(false);
            verify(!lineOff.visible);
            button.clicked();
            verify(!Api.isPinned("a"));
            compare(button.text, "Download");
        } finally {
            Api.online = true;
            Api.unpinAll();
            Api.pinsRead({ songs: {}, bytes: 0 });
            Api.pinsKnown = false;
        }
    }
    // ---- On this device: the albums pinned only; none yet, an empty grid that says so.
    function test_albums_on_this_device() {
        const page = create("AlbumsPage.qml", { width: 1200, height: 800 });
        const grid = findChild(page, "albumGrid");
        tryVerify(function () { return grid.count === 4; }, 5000);
        try {
            const chip = findChild(page, "keptChip");
            mouseClick(chip);
            verify(page.keptOnly);
            compare(grid.count, 0);
            verify(findChild(page, "nothingKept").visible);
            Api.pin("album", page.albums[1], [{ id: "s1" }]);
            compare(grid.count, 1);
            verify(!findChild(page, "nothingKept").visible);
            mouseClick(chip);
            compare(grid.count, 4);
        } finally {
            Api.unpinAll();
        }
    }
    // ---- Offline: the queue's songs not on this device are faint; an artist with no album
    // known and the search say, in one faint line, that they need Navidrome.
    function test_offline_queue_artist_search() {
        const queue = Player.queue;
        try {
            Player.queue = [{ id: "s0", title: "a", artist: "b", album: "c", albumId: "a", cover: "" },
                            { id: "s1", title: "d", artist: "b", album: "c", albumId: "a", cover: "" }];
            Api.pinsRead({ songs: { s0: { done: 9, total: 9, state: "done" } }, bytes: 9 });
            const panel = create("QueuePanel.qml", { width: 360, height: 600 });
            tryVerify(function () { return findChildren(panel, "queueSong").length === 2; }, 2000);
            const rows = findChildren(panel, "queueSong").map(function (a) { return a.parent; });
            const ink = function () { return rows.map(function (r) { return r.modelData.t.id + ":" + r.opacity; }).sort(); };
            compare(ink(), ["s0:1", "s1:1"], "online: as they are");
            const artist = create("ArtistPage.qml", { artistId: "ar1", width: 1000, height: 800 });
            tryVerify(function () { return artist.loaded; }, 5000);
            const note = findChild(artist, "offlineNote");
            const search = create("SearchPage.qml", { width: 1200, height: 800 });
            const searchNote = findChild(search, "searchNote");
            verify(!note.visible && !searchNote.visible);
            offline(true);
            compare(ink(), ["s0:1", "s1:0.45"], "offline: the song not here faint");
            verify(!note.visible, "its albums known: no note");
            artist.albums = [];
            verify(note.visible);
            compare(note.text, "Not available offline");
            verify(searchNote.visible);
            compare(searchNote.text, "Not available offline");
            offline(false);
            verify(!note.visible && !searchNote.visible);
        } finally {
            Api.online = true;
            Player.queue = queue;
            Api.pinsRead({ songs: {}, bytes: 0 });
            Api.pinsKnown = false;
        }
    }
    // ---- Downloads (Settings › Cache): their size; Clear asks again, for 4 s, then unpins all.
    function test_settings_downloads() {
        const page = create("SettingsPage.qml", { width: 800, height: 900, section: "cache" });
        try {
            Api.pin("album", album(), [{ id: "s0" }]);
            page.showUsed({ songs: 1, covers: 1, pins: 5 << 20 });
            compare(findChild(page, "pinsRow").desc, "5 MB used · Pinned albums and playlists");
            const clear = findChild(page, "pinsClear");
            const confirm = findChild(page, "pinsConfirm");
            verify(clear.visible && !confirm.visible);
            clear.clicked();
            verify(!clear.visible && confirm.visible, "asked again");
            verify(Api.isPinned("a"), "not yet");
            confirm.clicked();
            verify(!Api.isPinned("a"));
            verify(clear.visible);
            clear.clicked();
            tryVerify(function () { return clear.visible; }, 6000, "4 s later, as it was");
        } finally {
            Api.unpinAll();
        }
    }
}
}
