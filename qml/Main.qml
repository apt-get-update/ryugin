pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

// Layout after SPlayer-Next.
ApplicationWindow {
    id: win
    width: 1280
    height: 820
    minimumWidth: Nav.phone ? 0 : 960
    minimumHeight: Nav.phone ? 0 : 620
    visible: true
    color: Theme.bg
    // The controls' accent (sliders, switches, focus) follows the song's colours too.
    palette.highlight: Theme.gold
    palette.highlightedText: Theme.goldInk
    palette.accent: Theme.gold
    title: Player.current ? Player.current.title + " · " + Player.current.artist : "Ryūgin"

    property bool hasTray: false
    onClosing: function (close) {
        console.log("window: close asked, tray", hasTray);
        if (hasTray) {
            close.accepted = false;
            win.hide();
        }
    }

    // The log: what the window does when minimized and back (a blank window once showed
    // only the wallpaper).
    onVisibilityChanged: console.log("window: visibility", win.visibility)
    onActiveChanged: console.log("window: active", win.active)

    property string goCommand: ""
    onGoCommandChanged: {
        const c = JSON.parse(goCommand);
        if (c.cmd === "toggleWindow" && win.visible) {
            win.hide();
        } else if (c.cmd === "raise" || c.cmd === "toggleWindow") {
            win.show();
            win.raise();
            win.requestActivate();
        } else if (c.cmd === "quit") {
            Qt.quit();
        } else if (["go", "nowPlaying", "queue"].indexOf(c.cmd) >= 0) {
            win.show(); // from the global menu: the window may be in the tray
            win.raise();
            if (c.cmd === "go")
                go(c.page);
            else if (c.cmd === "nowPlaying")
                Nav.lyrics = !Nav.lyrics;
            else
                Nav.queue = !Nav.queue;
        } else if (c.cmd === "backdrop") {
            Player.settings.backdrop = c.value;
        } else {
            Player.command(c);
        }
    }

    Component.onCompleted: {
        // Set by Go (main.go) as context properties: unknown to qmllint.
        if (typeof goBridge !== "undefined")
            Player.bridge = goBridge; // qmllint disable unqualified
        if (typeof goIconDir !== "undefined")
            Icons.dir = goIconDir; // qmllint disable unqualified
        if (typeof goIconNames !== "undefined")
            Icons.have = goIconNames.split(" ").reduce(function (m, n) { m[n] = true; return m; }, {}); // qmllint disable unqualified
        if (typeof goStreamProxy !== "undefined")
            Api.streamProxy = goStreamProxy; // qmllint disable unqualified
        Api.cache({ on: Player.settings.cache ? 1 : 0, limit: Player.settings.cacheLimit });
        prefetch.start();
        go("home");
        if (!Api.configured)
            go("settings");
    }

    readonly property var pages: [
        { key: "home", label: /*% "Home" */ qsTrId("ryugin-he-home"), icon: "house", url: "HomePage.qml" },
        { key: "albums", label: /*% "Albums" */ qsTrId("ryugin-he-albums"), icon: "disc-3", url: "AlbumsPage.qml" },
        { key: "favorites", label: /*% "Favorites" */ qsTrId("ryugin-he-favorites"), icon: "favorite", url: "AlbumsPage.qml", props: { type: "starred" } },
        { key: "artists", label: /*% "Artists" */ qsTrId("ryugin-he-artists"), icon: "users", url: "ArtistsPage.qml" },
        { key: "playlists", label: /*% "Playlists" */ qsTrId("ryugin-he-playlists"), icon: "list-music", url: "PlaylistsPage.qml" },
        { key: "settings", label: /*% "Settings" */ qsTrId("ryugin-he-settings"), icon: "settings", url: "SettingsPage.qml", bottom: true }
    ]
    property string section: "home"
    readonly property bool settingsOpen: settingsPopup.opened || (settingsDialog !== null && settingsDialog.visible)
    property Window settingsDialog: null

    property var history: []
    property var ahead: []

    function go(key) {
        if (key === "settings") { // a dialog (a phone: a popup over the page); the gear opens and closes it
            if (settingsOpen) {
                settingsPopup.close();
                if (settingsDialog) settingsDialog.close();
            } else if (Nav.phone) {
                settingsPopup.open();
            } else {
                settingsWindow.active = true;
                settingsDialog.show();
                settingsDialog.raise();
                settingsDialog.requestActivate();
            }
            return;
        }
        settingsPopup.close();
        if (settingsDialog) settingsDialog.close();
        Nav.lyrics = false;
        // Its own page again: no rebuild (it blinked). From an album opened there, back to
        // the list as it was; on the list itself, up to the top.
        if (key === section && stack.depth > 0) {
            history = [];
            ahead = [];
            if (stack.depth > 1)
                stack.pop(null);
            else
                toTop(stack.currentItem);
            return;
        }
        section = key;
        history = [];
        ahead = [];
        stack.clear();
        const p = pages.find(function (p) { return p.key === key; });
        stack.push(p.url, p.props || {});
    }
    function toTop(item) {
        if (!item)
            return false;
        if (item.contentY !== undefined && item.originY !== undefined && item.contentHeight > item.height) {
            scrollTop.target = item;
            scrollTop.to = item.originY;
            scrollTop.restart();
            return true;
        }
        for (const c of item.children)
            if (toTop(c))
                return true;
        return false;
    }
    NumberAnimation { id: scrollTop; property: "contentY"; duration: 300; easing.type: Easing.OutCubic }
    function open(url, props) {
        Nav.lyrics = false;
        history = history.concat([{ url: url, props: props || {} }]);
        ahead = [];
        stack.push(url, props || {});
    }
    function back() {
        if (stack.depth < 2)
            return;
        ahead = ahead.concat([history[history.length - 1]]);
        history = history.slice(0, -1);
        stack.pop();
    }
    function forward() {
        const e = ahead[ahead.length - 1];
        ahead = ahead.slice(0, -1);
        history = history.concat([e]);
        stack.push(e.url, e.props);
    }

    Connections {
        target: Nav
        function onOpenAlbum(id) { win.open("AlbumPage.qml", { albumId: id }); }
        function onOpenArtist(id, name) { win.open("ArtistPage.qml", { artistId: id, name: name }); }
        function onOpenPlaylist(id, name) { win.open("PlaylistPage.qml", { playlistId: id, name: name }); }
        function onHome() { win.go("home"); }
        function onBack() { win.back(); }
        function onOpenSearch() {
            const p = stack.currentItem;
            if (p && p.searchable) // qmllint disable missing-property
                p.startSearch(); // qmllint disable missing-property
            else if (p && p.objectName === "search")
                p.focusField(); // qmllint disable missing-property
            else
                win.open("SearchPage.qml", {});
        }
        function onSearch(query) {
            if (query === "") { // cleared: back to what was there before the search
                if (stack.currentItem && stack.currentItem.objectName === "search")
                    win.back();
                return;
            }
            if (stack.currentItem && stack.currentItem.objectName === "search")
                stack.currentItem.query = query; // qmllint disable missing-property
            else
                win.open("SearchPage.qml", { query: query });
        }
    }

    // The window border in the song's colours (Go: border.go, on Umbriel), once a new tone has
    // faded in; none with Follow album colours off (the user's own border).
    function opaque(c) { return Qt.rgba(c.r, c.g, c.b, 1).toString(); }
    Timer {
        id: borderTint
        interval: 1000
        running: true
        onTriggered: if (Player.bridge) Player.bridge.objectName = JSON.stringify({ border: Theme.settings.followCover
            ? { focused: win.opaque(Theme.gold), unfocused: win.opaque(Theme.bg) } : { focused: "", unfocused: "" }, nonce: Math.random() })
    }
    Connections {
        target: Theme
        function onGoldChanged() { borderTint.restart(); }
    }

    // The keys set in Settings › Shortcuts (Nav.keys); Escape and the media keys as they are.
    Shortcut { sequence: "Media Play"; onActivated: Player.toggle() }
    Shortcut { sequences: Nav.keys("play"); onActivated: Player.toggle() } // a text field keeps its spaces (it takes them first)
    Shortcut { sequences: Nav.keys("next"); onActivated: Player.next() }
    Shortcut { sequences: Nav.keys("previous"); onActivated: Player.previous() }
    Shortcut { sequences: Nav.keys("nowPlaying"); onActivated: Nav.lyrics = !Nav.lyrics }
    Shortcut { sequences: Nav.keys("queue"); onActivated: Nav.queue = !Nav.queue }
    Shortcut { sequence: "Escape"; onActivated: Nav.lyrics ? Nav.lyrics = false : (Nav.queue ? Nav.queue = false : win.back()) }
    Shortcut { sequences: Nav.keys("back"); onActivated: win.back() }
    Shortcut { sequences: Nav.keys("sidebar"); onActivated: Nav.layout.folded = !Nav.layout.folded }
    Shortcut { sequences: Nav.keys("search"); onActivated: Nav.openSearch() }
    Shortcut { sequences: Nav.keys("forward"); onActivated: if (win.ahead.length) win.forward() }

    // Room for a phone's notch (the Jolla Phone's camera) at the top when upright; on its
    // side the system keeps the notch's band itself.
    readonly property real topInset: Nav.phone && win.height > win.width ? 36 : 0
    Binding { target: Nav; property: "rail"; value: !Nav.phone || win.width > win.height }

    Rectangle {
        id: content
        anchors.fill: parent
        color: "transparent" // the window's colour: one layer, so it stays see-through

        Sidebar {
            id: sidebar
            objectName: "sidebar"
            anchors.top: parent.top
            anchors.bottom: tabs.top
            pages: win.pages
            current: win.settingsOpen ? "settings" : win.section
            searching: stack.currentItem !== null && stack.currentItem.objectName === "search"
            onSelected: function (key) { win.go(key); }
            z: 2
        }

        Header {
            id: header
            visible: Nav.phone
            height: visible ? implicitHeight : 0
            anchors.left: sidebar.right
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: win.topInset
            canBack: stack.depth > 1
            canForward: win.ahead.length > 0
            onBack: win.back()
            onForward: win.forward()
        }

        StackView {
            id: stack
            objectName: "stack"
            anchors.left: sidebar.right
            anchors.right: queue.over ? parent.right : queue.left // docked beside the queue, else under it
            // Under the queue (a small window): faded out, the queue's glass shows the window's blur,
            // not the page's covers.
            opacity: queue.over && Nav.queue ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 200 } }
            anchors.top: header.bottom
            anchors.bottom: offlineLine.top
            clip: true
            visible: nowPlaying.y > 0 // under the open player: not drawn
            pushEnter: Transition { ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 200 }
                NumberAnimation { property: "y"; from: 12; to: 0; duration: 220; easing.type: Easing.OutCubic } } }
            pushExit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 120 } }
            popEnter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 200 } }
            popExit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 120 } }
            // A phone: swipe right to go back, the page following the finger (Silica's way).
            // It takes the touch from rows and buttons, not from a row of albums that scrolls
            // sideways (a Flickable keeps its grab once it moves).
            DragHandler {
                id: swipeBack
                enabled: Nav.phone && stack.depth > 1
                target: null
                yAxis.enabled: false
                property real from: NaN
                onTranslationChanged: if (active && stack.currentItem) {
                    if (isNaN(from))
                        from = translation.x;
                    stack.currentItem.x = Math.max(0, translation.x - from);
                }
                onActiveChanged: if (!active && stack.currentItem) {
                    const x = stack.currentItem.x;
                    from = NaN;
                    if (x > stack.width * 0.3 || (x > 24 && centroid.velocity.x > 800))
                        win.back();
                    else
                        springBack.start();
                }
            }
            NumberAnimation { id: springBack; target: stack.currentItem; property: "x"; to: 0; duration: 220; easing.type: Easing.OutCubic }
        }

        // Navidrome out of reach: one faint line over the player bar, no banner; what is
        // kept plays on.
        Rectangle {
            id: offlineLine
            objectName: "offlineLine"
            anchors.left: sidebar.right
            anchors.right: parent.right
            anchors.bottom: tabs.top
            height: Api.offline ? 24 : 0
            visible: height > 0
            color: Theme.panel
            Rectangle { x: 28; anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: Theme.gold }
            Text {
                x: 42
                anchors.verticalCenter: parent.verticalCenter
                text: /*% "Offline · playing what's kept" */ qsTrId("ryugin-la-offline_line")
                color: Theme.faint
                font.pixelSize: 11
            }
        }

        QueuePanel {
            id: queue
            objectName: "queueDock"
            // Over the whole middle when the page beside it would be too narrow (a phone, a
            // small window), else docked at its width.
            over: Nav.phone || content.width - sidebar.width - Nav.layout.queueWidth < 480
            width: Nav.queue ? (over ? content.width - sidebar.width : Nav.layout.queueWidth) : 0
            anchors.right: parent.right
            anchors.top: header.bottom
            anchors.bottom: tabs.top
            visible: width > 0
            clip: true
            Behavior on width { enabled: !queue.resizing; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            z: 3
        }

        // Fullscreen player: slides up over everything but the player bar (a phone: over it
        // too). open (0 to 1) slides, not y: a window resized moves nothing (y followed the
        // height, sliding). Closed by a pull, it slides on from where the finger left it.
        NowPlaying {
            id: nowPlaying
            objectName: "nowPlaying"
            property real open: Nav.lyrics ? 1 : 0
            topInset: win.topInset
            width: parent.width
            height: parent.height
            y: (1 - open) * parent.height + pull * open
            visible: open > 0
            Behavior on open { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
            onOpenChanged: if (open === 0) pull = 0
            barHovered: bar.hovered
            z: 6
        }

        Rectangle {
            id: tabs
            objectName: "tabs"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: bar.top
            height: Nav.rail ? 0 : 56
            visible: !Nav.rail
            color: Theme.panel
            Rectangle { width: parent.width; height: 1; color: Theme.border }
            Row {
                anchors.fill: parent
                Repeater {
                    model: win.pages
                    delegate: Item {
                        id: tab
                        required property var modelData
                        readonly property bool active: (win.settingsOpen ? "settings" : win.section) === tab.modelData.key
                        objectName: "tab-" + tab.modelData.key
                        width: tabs.width / win.pages.length
                        height: tabs.height
                        Icon { anchors.centerIn: parent; name: tab.modelData.icon; size: 22; color: parent.active ? Theme.gold : Theme.dim }
                        MouseArea { anchors.fill: parent; onClicked: win.go(tab.modelData.key) }
                    }
                }
            }
        }

        // Over Now Playing too (not a phone's: its own controls), see-through there, and
        // hidden with its bars when the mouse rests.
        PlayerBar {
            id: bar
            objectName: "playerBar"
            over: Nav.lyrics && !Nav.phone
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            opacity: over ? nowPlaying.chrome : 1
            Behavior on opacity { NumberAnimation { duration: 400 } }
            z: over ? 7 : 5
        }
    }

    // Just after start (the first page's covers come first), every album's cover into the cache.
    Timer {
        id: prefetch
        interval: 5000
        onTriggered: if (Player.settings.cache && Api.configured) Api.prefetchCovers()
    }

    // Navidrome (SettingsPage) as a popup: the gear, a click outside or Escape closes it;
    // it stays until a server is set. Its page is made while it shows (34 MB with the
    // window's, made at the start for nothing).
    // KDE's share menu, when Purpose is installed; without it, Nav copies the link.
    Loader {
        asynchronous: true
        source: "ShareMenu.qml"
        onLoaded: Nav.sharer = item
    }

    Popup {
        id: settingsPopup
        objectName: "settingsPopup"
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        padding: 0
        closePolicy: Api.configured ? Popup.CloseOnEscape | Popup.CloseOnPressOutside : Popup.NoAutoClose
        background: null
        contentItem: Loader {
            active: settingsPopup.visible
            sourceComponent: SettingsPage { onCloseRequested: settingsPopup.close() }
        }
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.45) }
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 150 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 150 } }
    }

    // Settings, a dialog of its own (a phone: the popup above): the compositor blurs it.
    // Made when it opens, gone when it closes, with its own drawing (a context, a thread).
    Loader {
        id: settingsWindow
        active: false
        sourceComponent: Window {
            id: dialog
            objectName: "settingsWindow"
            transientParent: win
            title: /*% "Ryūgin settings" */ qsTrId("ryugin-he-settings_window")
            width: 760
            height: 560
            minimumWidth: 560
            minimumHeight: 400
            color: Theme.bg
            palette.highlight: Theme.gold
            palette.highlightedText: Theme.goldInk
            palette.accent: Theme.gold
            onVisibleChanged: if (!visible) Qt.callLater(function () { settingsWindow.active = false; })
            Component.onCompleted: win.settingsDialog = dialog
            Component.onDestruction: win.settingsDialog = null
            SettingsPage { anchors.fill: parent; onCloseRequested: dialog.close() }
        }
    }
}
