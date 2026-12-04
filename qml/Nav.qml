pragma Singleton
import QtQuick
import QtCore

// Navigation requests from any page; Main.qml acts on them (Sailfish OS: ryugin.qml).
QtObject {
    id: nav

    // Sailfish OS: a page of qml-sailfish/pages by name (a signal takes all its arguments,
    // so props is optional here).
    signal openPage(string page, var props)
    function open(page, props) { openPage(page, props || {}); }
    signal openAlbum(string id)
    signal openArtist(string id, string name)
    signal openPlaylist(string id, string name)
    signal home()
    signal back()
    signal search(string query)
    signal openSearch()
    // Sailfish OS: room for the mini player docked over a page's end (ryugin.qml sets it).
    property real playerRoom: 0
    // QML has no clipboard of its own: a hidden TextEdit's copy.
    readonly property TextEdit clip: TextEdit { visible: false }
    function copy(text) { clip.text = text; clip.selectAll(); clip.copy(); }
    // A song's, an album's or a playlist's share link (Api.share), copied. shared, for 2 s, on
    // the item's button (sharedId): "copied", "home" (copied; it opens on a home network
    // only), "failed" (Api.error says why).
    property string shared: ""
    property string sharedId: ""
    readonly property Timer sharedFor: Timer { interval: 2000; onTriggered: nav.shared = "" }
    property var sharer: null // KDE's share menu (ShareMenu.qml), when Purpose is installed
    function share(item) {
        Api.share(item, function (u, home) {
            if (u && nav.sharer)
                return nav.sharer.offer(u, item.name, home);
            if (u)
                copy(u);
            nav.sharedId = item.id;
            nav.shared = !u ? "failed" : home ? "home" : "copied";
            sharedFor.restart();
        });
    }
    function shareIcon(id) { return sharedId !== id || shared === "" ? "share-2" : shared === "failed" ? "x" : "check"; }
    function shareText(id) {
        if (sharedId !== id || shared === "")
            return /*% "Share" */ qsTrId("ryugin-me-share");
        if (shared === "failed")
            return /*% "No link" */ qsTrId("ryugin-la-no_link");
        return shared === "home" ? /*% "Link copied, for your home network only" */ qsTrId("ryugin-la-link_copied_home") : /*% "Link copied" */ qsTrId("ryugin-la-link_copied");
    }
    property bool lyrics: false
    property var homePick: null // kept between Home's visits
    property bool queue: false
    property bool phone: Qt.application.screens.length > 0 && Qt.application.screens[0].width < 700 // qmllint disable missing-property
    // The pages on a rail at the left (a desktop, a phone on its side), else tabs at the
    // bottom (a phone upright). Main.qml sets it.
    property bool rail: !phone
    component Prefs: Settings {
        category: "layout"
        property int sideWidth: 208
        property bool folded: false
        property int queueWidth: 360
        property bool upNext: false // Sailfish OS: Now playing shows the next songs, not the lyrics
    }
    readonly property Prefs layout: Prefs {}

    // ---- Keyboard shortcuts (Settings › Shortcuts; Main.qml's Shortcuts): each action's keys,
    // ", " between two; saved only when changed (the default otherwise). Escape and the media
    // keys stay as they are.
    readonly property var actions: [
        { key: "play", label: qsTrId("ryugin-me-play_pause"), keys: "Space, Ctrl+Space" },
        { key: "next", label: /*% "Next song" */ qsTrId("ryugin-la-next_song"), keys: "Ctrl+Right" },
        { key: "previous", label: /*% "Previous song" */ qsTrId("ryugin-la-previous_song"), keys: "Ctrl+Left" },
        { key: "nowPlaying", label: /*% "Fullscreen player" */ qsTrId("ryugin-la-fullscreen_player"), keys: "Ctrl+L" },
        { key: "queue", label: qsTrId("ryugin-me-queue"), keys: "Ctrl+J" }, // as a browser's list beside (Ctrl+Q quits KDE apps)
        { key: "search", label: /*% "Search" */ qsTrId("ryugin-he-search"), keys: "Ctrl+F" },
        { key: "back", label: /*% "Previous page" */ qsTrId("ryugin-la-previous_page"), keys: "Alt+Left" },
        { key: "forward", label: /*% "Next page" */ qsTrId("ryugin-la-next_page"), keys: "Alt+Right" },
        { key: "sidebar", label: qsTrId("ryugin-la-fold_sidebar"), keys: "F9" }
    ]
    readonly property Settings keyPrefs: Settings { category: "shortcuts" }
    property var keyMap: actions.reduce(function (m, a) { m[a.key] = String(keyPrefs.value(a.key, a.keys)); return m; }, {})
    function keys(action) { return keyMap[action] ? keyMap[action].split(", ") : []; }
    // Another action that had them loses them.
    function setKeys(action, seq) {
        const m = Object.assign({}, keyMap);
        for (const k in m) {
            const left = m[k].split(", ").filter(function (s) { return s && s !== seq; }).join(", ");
            if (left !== m[k]) { m[k] = left; keyPrefs.setValue(k, left); }
        }
        m[action] = seq;
        keyPrefs.setValue(action, seq);
        keyMap = m;
    }
    function resetKeys() {
        actions.forEach(function (a) { keyPrefs.setValue(a.key, a.keys); });
        keyMap = actions.reduce(function (m, a) { m[a.key] = a.keys; return m; }, {});
    }
    function matches(text, filter) { return !filter || String(text).toLowerCase().indexOf(filter.toLowerCase()) >= 0; }
    // "" for a modifier alone.
    function keyName(e) {
        const names = { [Qt.Key_Space]: "Space", [Qt.Key_Left]: "Left", [Qt.Key_Right]: "Right", [Qt.Key_Up]: "Up",
            [Qt.Key_Down]: "Down", [Qt.Key_Return]: "Return", [Qt.Key_Enter]: "Enter", [Qt.Key_Tab]: "Tab",
            [Qt.Key_Backspace]: "Backspace", [Qt.Key_Delete]: "Del", [Qt.Key_Insert]: "Ins", [Qt.Key_Home]: "Home",
            [Qt.Key_End]: "End", [Qt.Key_PageUp]: "PgUp", [Qt.Key_PageDown]: "PgDown" };
        let name = names[e.key] || "";
        if (!name && e.key >= Qt.Key_F1 && e.key <= Qt.Key_F35)
            name = "F" + (e.key - Qt.Key_F1 + 1);
        if (!name && e.key >= 0x21 && e.key <= 0x7e) // a letter, a digit, a sign: its key, not its text
            name = String.fromCharCode(e.key);
        if (!name)
            return "";
        return (e.modifiers & Qt.ControlModifier ? "Ctrl+" : "") + (e.modifiers & Qt.AltModifier ? "Alt+" : "")
            + (e.modifiers & Qt.ShiftModifier ? "Shift+" : "") + (e.modifiers & Qt.MetaModifier ? "Meta+" : "") + name;
    }
}
