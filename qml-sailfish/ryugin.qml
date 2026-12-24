import QtQuick 6.4
import Sailfish.Silica 1.0
import "../qml" as R
import "components"

// The Silica UI over the desktop's Api and Player (qml/).
ApplicationWindow {
    id: app

    property string goCommand

    initialPage: Qt.resolvedUrl("pages/HomePage.qml")
    cover: Qt.resolvedUrl("cover/CoverPage.qml")
    // The song's mini ambience (1.2's "follow cover colour"), made as Sailfish makes one
    // from a picture (jolla-gallery-ambience): the hue of the cover's colour (color.go) at
    // full saturation and half value gives the highlight for the ambience's scheme, which
    // gives the rest; primary and secondary are the scheme's. On the page stack and the
    // player: every page takes it. The hue and its fade are the desktop's (Theme.qml): a
    // near hue turns the short way round, a far one through grey (ink). Switched off or
    // on, the palette blends over 800 ms (Theme.k) between the ambience's and the song's.
    readonly property real _k: R.Player.current !== null ? R.Theme.k : 0
    readonly property var _palette: {
        var own = {
            primaryColor: Theme.primaryColor,
            secondaryColor: Theme.secondaryColor,
            highlightColor: Theme.highlightColor,
            secondaryHighlightColor: Theme.secondaryHighlightColor,
            highlightBackgroundColor: Theme.highlightBackgroundColor,
            highlightDimmerColor: Theme.highlightDimmerColor
        }
        if (_k === 0)
            return own
        var scheme = Theme.colorScheme
        var light = scheme === Theme.DarkOnLight
        var highlight = Theme.highlightFromColor(Qt.hsva(R.Theme.h, R.Theme.ink, 0.5, 1.0), scheme)
        var song = {
            primaryColor: light ? Theme.darkPrimaryColor : Theme.lightPrimaryColor,
            secondaryColor: light ? Theme.darkSecondaryColor : Theme.lightSecondaryColor,
            highlightColor: highlight,
            secondaryHighlightColor: Theme.secondaryHighlightFromColor(highlight, scheme),
            highlightBackgroundColor: Theme.highlightBackgroundFromColor(highlight, scheme),
            highlightDimmerColor: Theme.highlightDimmerFromColor(highlight, scheme)
        }
        if (_k === 1)
            return song
        var out = {}
        for (var name in own)
            out[name] = R.Theme.mix(own[name], song[name], _k)
        return out
    }

    allowedOrientations: defaultAllowedOrientations
    _defaultPageOrientations: defaultAllowedOrientations // the pages too (Sailfish's app template)

    onGoCommandChanged: {
        var c = JSON.parse(goCommand)
        if (c.cmd === "raise") {
            activate()
        } else if (c.cmd === "quit") {
            Qt.quit()
        } else {
            R.Player.command(c)
        }
    }

    // Opens a page (its name in pages/), or goes back to it when it is open already (the
    // same album, artist, Now playing...: the first property names it): each page once in
    // the stack, so the way home stays a few swipes, as Jolla's apps keep theirs
    // (pageStack.find, then pop). Pages ask through R.Nav, as the desktop's do.
    function openPage(name, props) {
        props = props || {}
        var key = Object.keys(props)[0] // its id (albumId...): another album is another page
        var found = pageStack.find(function (page) {
            return page.objectName === name && (!key || page[key] === props[key])
        })
        props.objectName = name
        if (found === null) {
            // An attached page (Home's Now Playing) is not in the stack until entered:
            // turn to it rather than push a second copy.
            var next = pageStack.currentPage ? pageStack.nextPage(pageStack.currentPage) : null
            if (next && next.objectName === name) pageStack.navigateForward()
            else pageStack.animatorPush(Qt.resolvedUrl("pages/" + name + ".qml"), props)
        } else if (found !== pageStack.currentPage) pageStack.pop(found)
    }

    Connections {
        target: R.Nav
        function onOpenPage(name, props) { app.openPage(name, props) }
        function onOpenAlbum(id) { app.openPage("AlbumPage", { albumId: id }) }
        function onOpenArtist(id, name) { app.openPage("ArtistPage", { artistId: id, name: name }) }
        function onOpenPlaylist(id, name) { app.openPage("PlaylistPage", { playlistId: id, name: name }) }
    }

    // The "player" audio class, as Jolla's players ask for it (Nemo.Policy, from Keel): while a
    // song plays the volume keys set the media volume, not the ringer's; a call or another
    // player takes the sound, and the song pauses. Held while playing, let go on pause. Made
    // here, as Nemo.Ngf is: a phone without the module still plays (then as "othermedia").
    property QtObject audioClass: null
    function askAudioClass() {
        try {
            audioClass = Qt.createQmlObject("import Nemo.Policy 1.0; Permissions { applicationClass: 'player'; autoRelease: true; Resource { type: Resource.AudioPlayback } }", app, "audioClass")
        } catch (e) {
            console.log("audio class:", e)
            return
        }
        audioClass.enabled = Qt.binding(function () { return R.Player.going && !R.Player.paused })
        var pause = function () { if (R.Player.playing) R.Player.media.pause() }
        audioClass.lost.connect(pause)
        audioClass.denied.connect(pause)
        audioClass.releasedByManager.connect(pause)
    }

    // A song that could not play: a passing notification, as Jolla's media player does.
    property QtObject failNotice: null
    Connections {
        target: R.Player
        function onFailed() {
            if (!app.failNotice) {
                try {
                    app.failNotice = Qt.createQmlObject("import Nemo.Notifications 1.0; Notification { isTransient: true; urgency: Notification.Critical; icon: 'icon-system-warning' }", app, "failNotice")
                } catch (e) {
                    console.log("notice:", e)
                    return
                }
            }
            app.failNotice.previewBody = qsTrId("ryugin-la-song_failed")
            app.failNotice.publish()
        }
    }

    Component.onCompleted: {
        R.Api.client = "ryugin-sailfish" // Navidrome tells the phone's play queue from the desktop's
        askAudioClass()
        // Context properties from Go: unknown to qmllint.
        if (typeof goBridge !== "undefined") {
            R.Player.bridge = goBridge // qmllint disable unqualified
        }
        if (typeof goStreamProxy !== "undefined") {
            R.Api.streamProxy = goStreamProxy // qmllint disable unqualified
        }
        if (typeof goPin !== "undefined") {
            _pin.begin()
        }
        if (typeof goUnpin !== "undefined") {
            _pin.unpin(goUnpin) // qmllint disable unqualified
        }
        R.Api.cache({ on: R.Player.settings.cache ? 1 : 0, limit: R.Player.settings.cacheLimit })
        Object.keys(_palette).forEach(function (name) {
            pageStack.palette[name] = Qt.binding(function () { return app._palette[name] })
            player.songPalette[name] = Qt.binding(function () { return app._palette[name] })
        })
        if (typeof goStartPage !== "undefined" && goStartPage !== "cover") { // qmllint disable unqualified
            // "AlbumPage?albumId=x": a page with its properties.
            var parts = goStartPage.split("?") // qmllint disable unqualified
            var props = {}
            ;(parts[1] || "").split("&").forEach(function (kv) { if (kv) props[kv.split("=")[0]] = kv.split("=")[1] })
            props.objectName = parts[0]
            pageStack.push(Qt.resolvedUrl("pages/" + parts[0] + ".qml"), props, PageStackAction.Immediate)
        }
        if (typeof goShot !== "undefined") {
            _shot.start()
        }
        if (typeof goLandscape !== "undefined") {
            deviceOrientation = Orientation.Landscape
        }
        if (typeof goScroll !== "undefined") {
            _scroll.start()
        }
        if (typeof goPerf !== "undefined") {
            _perf.running = true
        }
        if (typeof goKeyboard !== "undefined") {
            _keyboard.start()
        }
    }

    // Asks Go for the song's colours, once the window has its size (none yet when made).
    Binding {
        target: R.Player
        property: "backdropSide"
        value: Math.max(app.width, app.height)
        when: app.width > 0
    }

    // The song's cover, the wallpaper under every page, turned with them (as the ambience's
    // in landscape), one for each way: on a turn, the new one is under at once and the one
    // before fades out over it, as long as the page's own turn (Silica's: out, turn, in).
    // Out of the window's content, which fades out while the screen turns: it stays, as a
    // real wallpaper behind an app.
    Item {
        id: backdrops

        readonly property int orientation: pageStack.currentPage ? pageStack.currentPage.orientation : Orientation.Portrait
        readonly property bool landscape: (orientation & Orientation.LandscapeMask) !== 0
        readonly property Item shown: turns.count === 2 ? turns.itemAt(landscape ? 1 : 0) : null
        readonly property int angle: orientation === Orientation.Landscape ? 90
                                   : orientation === Orientation.PortraitInverted ? 180
                                   : orientation === Orientation.LandscapeInverted ? 270 : 0

        anchors.fill: parent
        z: -1
        Component.onCompleted: parent = app

        Repeater {
            id: turns

            model: 2 // portrait, landscape

            Item {
                readonly property bool mine: (index === 1) === backdrops.landscape

                anchors.centerIn: parent
                width: index === 1 ? parent.height : parent.width
                height: index === 1 ? parent.width : parent.height
                rotation: (index === 1) === backdrops.landscape ? backdrops.angle : index * 90
                z: mine ? 0 : 1
                opacity: mine ? 1 : 0
                onMineChanged: {
                    fade.stop()
                    if (mine) {
                        opacity = 1
                    } else {
                        fade.start()
                    }
                }

                NumberAnimation on opacity {
                    id: fade

                    running: false
                    from: 1
                    to: 0
                    duration: 300
                    easing.type: Easing.InOutQuad
                }

                Backdrop {
                    anchors.fill: parent
                }
            }
        }
    }

    // tests/silica.sh OFFLINE=1 (RYUGIN_OFFLINE): Navidrome out of reach without cutting the
    // phone's network (ssh stays): the calls go to a dead port, the server set stays as it
    // is. Bound before the first page asks anything. Logged: "offline: yes" once Api says
    // so, "mirror: album <id> <n> tracks" when a pin's songs are shown as kept.
    Binding {
        target: R.Api
        property: "testServer"
        value: "http://127.0.0.1:9"
        when: typeof goOffline !== "undefined" // qmllint disable unqualified
    }
    Connections {
        target: R.Api
        enabled: typeof goOffline !== "undefined" // qmllint disable unqualified
        function onOfflineChanged() {
            if (R.Api.offline)
                console.log("offline: yes")
        }
        function onMirrored(kind, id, count) { console.log("mirror:", kind, id, count, "tracks") }
    }

    // tests/silica.sh OFFLINE=1, RYUGIN_PIN: the first album known pinned, as its pulley's
    // Download does ("pin: <id> new"; "kept": the user's pin already, left his), then Go
    // asked every 2 s until its songs are on the device ("pin: done <n> songs, loading <k>":
    // k other pins still on their way; "pin: songs <ids>"), or not ("pin: error <n> songs",
    // "pin: metered": mobile data, nothing sent). RYUGIN_UNPIN=<id>: that album unpinned
    // ("unpin: <id> done, <k> kept": its songs another pin keeps). Ids only, never a URL.
    Timer {
        id: _pin

        property string albumId

        function begin() {
            R.Api.allAlbums(function (list) {
                if (_pin.albumId !== "" || !list.length)
                    return // the server's list, when none is known yet
                var id = list[0].id
                _pin.albumId = id
                var was = R.Api.isPinned(id)
                console.log("pin:", id, was ? "kept" : "new")
                R.Api.metered(function (paid) {
                    if (paid && !R.Api.mobileData)
                        console.log("pin: metered, nothing sent")
                })
                if (!was)
                    R.Api.pinById("album", id)
                _pin.start()
            })
        }
        function unpin(id) {
            if (!R.Api.isPinned(id)) {
                console.log("unpin:", id, "not pinned")
                return
            }
            var m = R.Api.mirror(R.Api.pinned[id], id)
            var songs = m ? m.tracks.map(function (t) { return t.id }) : []
            R.Api.unpin(id)
            console.log("unpin:", id, "done,", songs.filter(function (s) { return R.Api.pinnedSongs[s] }).length, "kept")
        }

        interval: 2000
        repeat: true
        onTriggered: R.Api.readPins(function (ok) {
            var k = R.Api.kept(_pin.albumId)
            if (!ok || !k || !k.count || !_pin.running)
                return
            var tracks = R.Api.mirror("album", _pin.albumId).tracks
            var state = R.Api.pinState
            var failed = tracks.filter(function (t) { return state[t.id] && state[t.id].state === "error" }).length
            var loading = Object.keys(state).filter(function (s) { return state[s].state === "queued" || state[s].state === "loading" }).length
            if (k.missing === 0) {
                console.log("pin: songs", tracks.map(function (t) { return t.id }).join(" "))
                console.log("pin: done", k.count, "songs, loading", loading)
                _pin.stop()
            } else if (failed && !k.loading) {
                console.log("pin: error", failed, "songs")
                _pin.stop()
            }
        })
    }

    // Over the pages' end (they leave room for it), not beside: its glass shows them.
    Binding {
        target: R.Nav
        property: "playerRoom"
        value: R.Player.current ? Theme.itemSizeLarge : 0
    }

    MiniPlayer {
        id: player

        backdrop: backdrops.shown
    }

    // tests/silica.sh, page "cover": the home screen's card, drawn over the window.
    Loader {
        anchors.centerIn: parent
        width: Theme.coverSizeLarge.width
        height: Theme.coverSizeLarge.height
        z: 1000
        active: typeof goStartPage !== "undefined" && goStartPage === "cover" // qmllint disable unqualified
        source: app.cover
    }

    // tests/silica.sh, SCROLL=1: the page's view, where it is each frame it moves (60 s),
    // while someone scrolls it.
    // tests/silica.sh, KEYBOARD=1: the page's first text field focused and the keyboard
    // shown, as a tap on it does ("keyboard:").
    Timer {
        id: _keyboard

        function input(item) {
            if (item.placeholderText !== undefined && item.forceActiveFocus !== undefined) {
                return item
            }
            for (var i = 0; i < item.children.length; i++) {
                var found = input(item.children[i])
                if (found) {
                    return found
                }
            }
            return null
        }

        interval: 3000
        onTriggered: {
            var field = pageStack.currentPage ? input(pageStack.currentPage) : null
            if (field) {
                field.forceActiveFocus()
            }
            console.log("keyboard:", field !== null, Qt.inputMethod.visible)
        }
    }
    // tests/silica.sh, PERF=1: a page pushed and popped every 1.2 s for 20 s; the frames
    // that took long logged ("perf:"), then a sum. PERF=Page:fling: the page stays, its
    // list flung down and up every 1.2 s.
    FrameAnimation {
        id: _perf

        property int flung
        property int frames
        property int slow
        property real worst
        property real total

        onTriggered: {
            if (elapsedTime < 2) return
            if (elapsedTime > 22) {
                running = false
                console.log("perf: frames", frames, "slow(>20ms)", slow, "worst", Math.round(worst * 1000), "ms", "fps", Math.round(frames / total))
                return
            }
            frames++
            total += frameTime
            worst = Math.max(worst, frameTime)
            if (frameTime > 0.02) {
                slow++
                console.log("perf: slow", Math.round(frameTime * 1000), "ms at +" + Math.round((elapsedTime % 1.2) * 1000), "depth", pageStack.depth)
            }
            if (Math.floor((elapsedTime - frameTime) / 1.2) !== Math.floor(elapsedTime / 1.2)) {
                var page = goPerf.split(":")[0] // qmllint disable unqualified
                var view = pageStack.depth > 1 && goPerf.split(":")[1] === "fling" ? _scroll.find(pageStack.currentPage) : null // qmllint disable unqualified
                if (view) view.flick(0, (++flung % 2 ? -1 : 1) * 6000)
                else if (pageStack.depth > 1) pageStack.pop()
                else pageStack.animatorPush(Qt.resolvedUrl("pages/" + (page === "1" ? "AlbumsPage" : page) + ".qml"))
            }
        }
    }
    Timer {
        id: _scroll

        property var view
        property var page
        property real last: -1e9
        property int ticks
        property string panes

        // Every page drawn (the stack's containers that are visible), as "name x,y op":
        // a page drawn while the stack has settled, other than the current one, is a STRAY
        // (two panes mixed together).
        function drawn() {
            var cur = pageStack._currentContainer
            var all = cur && cur.parent ? cur.parent.children : []
            var out = []
            for (var i = 0; i < all.length; i++) {
                var c = all[i]
                if (c.page === undefined || !c.visible || c.opacity === 0)
                    continue
                var stray = c !== cur && !pageStack.busy && !pageStack.dragInProgress
                out.push((stray ? "STRAY " : "") + (c.page ? c.page.objectName || String(c.source).split("/").pop() : "?")
                         + " " + Math.round(c.x) + "," + Math.round(c.y) + " " + c.opacity.toFixed(2))
            }
            return out.join(" | ")
        }

        function find(item) {
            for (var i = 0; item.children && i < item.children.length; i++) {
                var c = item.children[i]
                if (c.flick !== undefined && c.pullDownMenu !== undefined) {
                    return c
                }
                var f = find(c)
                if (f) {
                    return f
                }
            }
            return null
        }

        interval: 16
        repeat: true
        onTriggered: {
            if (++ticks > 3750) {
                stop()
            }
            var p = drawn()
            if (p !== panes) {
                panes = p
                var cur = pageStack._currentContainer
                var name = function (c) { return !c ? "-" : c.page ? c.page.objectName || String(c.source).split("/").pop() : "?" }
                console.log("panes:", Date.now() % 100000, "busy", pageStack.busy, "drag", pageStack.dragInProgress,
                            "dir", pageStack.dragDirection, "fwd", pageStack.forwardNavigation,
                            "att", name(cur && cur.attachedContainer), "pend", name(pageStack._pendingContainer),
                            "partner", name(cur && cur.transitionPartner), "|", p)
            }
            if (pageStack.currentPage && (page !== pageStack.currentPage || !view)) {
                page = pageStack.currentPage
                view = find(page)
                console.log("scroll: view", page.objectName, view, view ? view.contentHeight + " in " + view.height : "")
            }
            if (view && view.contentY + view.contentItem.opacity !== last) {
                last = view.contentY + view.contentItem.opacity
                var m = view.pullDownMenu
                console.log("scroll:", Date.now() % 100000, view.contentY.toFixed(1), view.originY.toFixed(1),
                            view.height, view.dragging, view.flicking, view.boundsBehavior,
                            view.contentItem.opacity.toFixed(2),
                            m ? [m._inactivePosition, m.active, m._activationInhibited, m._activationPermitted].join(" ") : "")
            }
        }
    }

    // tests/silica.sh: the window's picture, saved to goShot 8 s after the start; the
    // pane a swipe would turn to is logged beside it ("attached:").
    Timer {
        id: _shot

        interval: 8000
        onTriggered: app.grabToImage(function (r) {
            console.log("shot:", r.saveToFile(goShot), goShot) // qmllint disable unqualified
            var next = pageStack.currentPage ? pageStack.nextPage(pageStack.currentPage) : null
            console.log("attached:", next ? next.objectName : "none")
            var tracks = app.pageStack.currentPage ? app.pageStack.currentPage["tracks"] : undefined // qmllint disable missing-property
            if (tracks && tracks.length !== undefined)
                console.log("tracks:", tracks.length) // the songs the page lists
        })
    }
}
