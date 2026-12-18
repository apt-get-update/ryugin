import QtQuick 2.15 // PointHandler
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// As Jolla's Media player shows a song; the queue attached, as SubMusic has its playlist.
Page {
    id: page

    readonly property var track: R.Player.current

    // Pulling the pull-up menu pushes the whole content up with the finger: the cover
    // (full-width) slides out of the top, in one piece with the panel. No Behavior: it
    // would trail behind the finger.
    property real push: page.isLandscape ? 0 : panel.menuExtra

    allowedOrientations: Orientation.All
    // While the finger seeks on the bar, no page swipe either way, as Jolla's busy pages
    // hold theirs; a drag on the cover is a song change, never a page turn (only off it).
    // Locked from the first touch on the cover: the page's swipe sees each move before the
    // cover does, so waiting for cover.moving let a page turn slip through.
    backNavigation: !panel.seeking && !coverTouch.active && !cover.moving
    forwardNavigation: !panel.seeking && !coverTouch.active && !cover.moving

    onStatusChanged: {
        // Once: attached again on the way back (a quick swipe left then right), it replaced
        // the queue mid-animation and left both pages drawn over each other.
        if (status === PageStatus.Active && pageStack.nextPage(page) === null) {
            pageStack.pushAttached(Qt.resolvedUrl("QueuePage.qml"))
        }
    }

    SilicaFlickable {
        id: flick

        // How far the pull-down menu is pulled: the panel (outside this flickable) goes
        // down by as much, so the window moves as one piece both ways.
        readonly property real pulled: Math.max(0, pullDown._inactivePosition - contentY)

        anchors.fill: parent
        contentHeight: height

        ShareLink { id: shareLink }

        PullDownMenu {
            id: pullDown

            MenuItem {
                visible: R.Api.canShare && page.track !== null
                //% "Share"
                text: qsTrId("ryugin-me-share")
                onClicked: shareLink.share({ id: page.track.id, name: page.track.title + " — " + page.track.artist, ids: [page.track.id] })
            }
            MenuItem {
                visible: page.track !== null && page.track.albumId !== ""
                //% "Go to album"
                text: qsTrId("ryugin-me-go_to_album")
                onClicked: R.Nav.openAlbum(page.track.albumId)
            }
            MenuItem {
                visible: R.Player.lyrics.length > 0 // plain lyrics too, which the page does not show
                //% "Lyrics"
                text: qsTrId("ryugin-me-lyrics")
                onClicked: R.Nav.open("LyricsPage")
            }
            MenuItem {
                visible: page.track !== null
                //% "Add to playlist"
                text: qsTrId("ryugin-me-add_to_playlist")
                onClicked: R.Nav.open("AddToPlaylistPage", { ids: [page.track.id] })
            }
        }

        // Edge to edge: the page's width (its height in landscape, at the left), smaller only
        // when the lyrics would have no room.
        // The queue's covers in a row: a swipe on them changes the song, the
        // cover that lands in the middle plays. A swipe anywhere else on the page turns to
        // Home (left) or the queue (right), the page stack's own.
        PathView {
            id: cover

            readonly property real room: page.isLandscape ? page.height : page.height - panel.height - Theme.itemSizeHuge

            width: Math.min(page.isLandscape ? page.height : page.width, room)
            height: width
            x: page.isLandscape ? 0 : (page.width - width) / 2
            y: -page.push
            clip: true

            // Only watches the finger (no grab): the cover's own swipe still works.
            PointHandler { id: coverTouch }

            model: R.Player.queue
            pathItemCount: 3
            snapMode: PathView.SnapOneItem
            highlightRangeMode: PathView.StrictlyEnforceRange
            preferredHighlightBegin: 0.5
            preferredHighlightEnd: 0.5

            path: Path {
                startX: -cover.width
                startY: cover.height / 2
                PathLine { x: cover.width; y: cover.height / 2 }
                PathLine { x: cover.width * 2; y: cover.height / 2 }
            }

            delegate: Image {
                width: cover.width
                height: cover.height
                sourceSize {
                    width: width
                    height: height
                }
                fillMode: Image.PreserveAspectCrop
                // Decode off the GUI thread, and keep the neighbours alive: a swipe
                // must not wait on a picture (the smoothness of a local-thumbnail player).
                asynchronous: true
                source: R.Api.cover(modelData.cover, 720)
            }

            // The song changed elsewhere (the panel's buttons, the end of a song, shuffle,
            // a tap in the queue): the covers follow, unless the finger is on them. Late,
            // so a new queue has settled in the view first (it starts again at its first).
            function settle() {
                Qt.callLater(cover.align);
            }
            function align() {
                if (dragging || flicking || R.Player.queue.length === 0)
                    return;
                const i = Math.max(0, R.Player.index);
                if (currentIndex !== i)
                    positionViewAtIndex(i, PathView.Center);
            }

            Connections {
                target: R.Player
                function onIndexChanged() { cover.settle() }
                function onQueueChanged() { cover.settle() }
            }

            onMovementEnded: {
                if (currentIndex >= 0 && currentIndex < R.Player.queue.length && currentIndex !== R.Player.index)
                    R.Player.jump(currentIndex);
            }

            Component.onCompleted: settle()
        }

        // Between the cover and the controls (at its right in landscape): the synced lyrics,
        // or the next songs of the queue; two labels switch, as Silica's tab headers (the
        // choice kept). No synced lyrics: the next songs only. Past the last song, the queue
        // starts again on repeat all (unless shuffled: a new order then); else, its end and
        // one tap for more.
        Item {
            id: area

            readonly property bool hasLyrics: R.Player.lyricsSynced && R.Player.lyrics.length > 0
            readonly property bool upNext: !hasLyrics || R.Nav.layout.upNext
            readonly property int rows: Math.max(0, Math.min(4, Math.floor((height - tabs.height - 2 * Theme.paddingLarge) / Theme.itemSizeMedium)))
            readonly property bool wraps: R.Player.repeat === "all" && !R.Player.settings.shuffle
            readonly property var next: {
                var out = []
                var n = R.Player.queue.length
                for (var k = R.Player.index + 1; out.length < rows && k < R.Player.index + n && (k < n || wraps); k++)
                    out.push(k % n)
                return out
            }

            x: page.isLandscape ? cover.width : 0
            y: (page.isLandscape ? 0 : cover.height) - page.push
            width: page.width - x
            height: page.height - panel.visibleSize - y // above the pull-up menu too, when open
            clip: true

            Row {
                id: tabs

                anchors.horizontalCenter: parent.horizontalCenter
                y: Theme.paddingLarge
                spacing: Theme.paddingLarge

                Label {
                    visible: area.hasLyrics
                    font.pixelSize: Theme.fontSizeSmall
                    color: area.upNext ? palette.secondaryColor : palette.highlightColor
                    text: qsTrId("ryugin-he-lyrics")

                    MouseArea {
                        anchors.centerIn: parent
                        width: parent.width + 2 * Theme.paddingLarge
                        height: Theme.itemSizeExtraSmall
                        onClicked: R.Nav.layout.upNext = false
                    }
                }
                Label {
                    visible: area.hasLyrics
                    font.pixelSize: Theme.fontSizeSmall
                    color: palette.secondaryColor
                    text: "·"
                }
                Label {
                    font.pixelSize: Theme.fontSizeSmall
                    color: area.upNext ? palette.highlightColor : palette.secondaryColor
                    //% "Up next"
                    text: qsTrId("ryugin-he-up_next")

                    MouseArea {
                        anchors.centerIn: parent
                        width: parent.width + 2 * Theme.paddingLarge
                        height: Theme.itemSizeExtraSmall
                        onClicked: R.Nav.layout.upNext = true
                    }
                }
            }

            // Three lines in full, wrapped as long as they are, the one sung (larger, lit word
            // by word) in the middle; the first three before the singing. A tap opens them whole.
            Column {
                id: lines

                readonly property real start: tabs.y + tabs.height
                readonly property int at: R.Player.lyricIndex

                objectName: "nowLyrics"
                y: start + Math.max(0, (area.height - start - height) / 2)
                width: area.width
                spacing: Theme.paddingMedium
                visible: !area.upNext

                R.LyricClock {
                    id: clock

                    running: page.status === PageStatus.Active && lines.visible
                }

                Repeater {
                    model: 3

                    Label {
                        readonly property int i: (lines.at < 0 ? 0 : lines.at - 1) + index
                        readonly property var line: i >= 0 && i < R.Player.lyrics.length ? R.Player.lyrics[i] : null
                        readonly property bool now: i === lines.at
                        readonly property bool byWord: now && line !== null && !!line.words && line.words.length > 0

                        x: Theme.horizontalPageMargin
                        width: lines.width - 2 * x
                        visible: text !== ""
                        wrapMode: Text.Wrap
                        horizontalAlignment: Text.AlignHCenter
                        font.pixelSize: now ? Theme.fontSizeLarge : Theme.fontSizeMedium
                        textFormat: byWord ? Text.StyledText : Text.PlainText
                        color: now ? palette.highlightColor : palette.secondaryColor
                        text: line === null ? "" : byWord ? clock.sung(line.words, palette.secondaryColor, palette.highlightColor) : line.text
                    }
                }
            }
            MouseArea {
                anchors.fill: lines
                enabled: lines.visible
                onClicked: R.Nav.open("LyricsPage")
            }

            Column {
                y: tabs.y + tabs.height + Theme.paddingMedium
                width: area.width
                visible: area.upNext

                Repeater {
                    model: area.next

                    TrackItem {
                        tracks: R.Player.queue
                        index: modelData
                        width: area.width
                        queued: true
                    }
                }
            }

            // The queue's end: one tap rolls the dice, as on Home.
            Column {
                y: tabs.y + tabs.height + Math.max(0, (area.height - tabs.y - tabs.height - height) / 2)
                width: area.width
                spacing: Theme.paddingLarge
                visible: area.upNext && area.next.length === 0

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    font.pixelSize: Theme.fontSizeLarge
                    color: palette.secondaryHighlightColor
                    //% "End of the queue"
                    text: qsTrId("ryugin-la-end_of_the_queue")
                }
                Button {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: qsTrId("ryugin-la-roll_the_dice")
                    icon.source: R.Icons.silica("dices", Theme.iconSizeSmall, palette.primaryColor)
                    onClicked: R.Player.lucky()
                }
            }
        }
    }

    PlayerPanel {
        id: panel

        transform: Translate { y: flick.pulled }
    }
}
