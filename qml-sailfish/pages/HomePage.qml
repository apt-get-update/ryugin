import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// Nothing twice, never the album playing (the mini player shows it).
Page {
    id: page

    property var recent: []
    property var newest: []
    property bool allNew: false // "and n more" tapped: the whole list
    property var pick: null
    // Where the rows' labels start (after their icon): the new albums' names line up there.
    readonly property real labelX: Theme.horizontalPageMargin + Theme.iconSizeMedium + Theme.paddingLarge
    // Two blocks side by side in landscape, one above the other in portrait.
    readonly property real cell: isLandscape ? column.width / 2 : column.width
    property var counts: ({}) // Library row -> its count, as Navidrome answers

    // Now Playing is the pane to the right while there is something to play: a swipe
    // left on Home opens it, and from there the queue. Attached only while Home is the
    // top page (pushAttached attaches to the top), and never twice.
    function syncPlaying() {
        if (pageStack.currentPage !== page || pageStack.busy)
            return;
        const next = pageStack.nextPage(page);
        if (R.Player.queue.length > 0) {
            if (next === null)
                pageStack.pushAttached(Qt.resolvedUrl("NowPlayingPage.qml"), { objectName: "NowPlayingPage" });
        } else if (next !== null) {
            pageStack.popAttached();
        }
    }

    onStatusChanged: {
        if (status === PageStatus.Active)
            syncPlaying();
    }

    function load() {
        R.Api.albumList("recent", 20, 0, function (l) { if (page) page.recent = l })
        R.Api.albumList("newest", 20, 0, function (l) { if (page) page.newest = l })
        R.Api.counts(add)
        R.Api.starredSongs(function (l) { add({ favorites: l.length }) })
    }
    function add(more) {
        if (page) page.counts = Object.assign({}, page.counts, more) // not gone meanwhile
    }

    function reroll() {
        R.Api.randomAlbum(function (a) { if (page) page.pick = a })
    }

    // One entry per album, in this order: the one playing (never shown), the pick, the
    // albums of the songs played lately, then the recent ones, then the new (the desktop's).
    readonly property var rows: {
        var seen = {}
        var take = function (l) { return l.filter(function (a) { var ok = a.id && !seen[a.id]; seen[a.id] = true; return ok }) }
        if (R.Player.current)
            take([{ id: R.Player.current.albumId }])
        take(pick ? [pick] : [])
        var played = R.Player.history.map(function (s) { return { id: s.albumId, title: s.album, artist: s.artist, cover: s.cover } })
        return { resume: take(played.concat(recent)).slice(0, 5), news: take(newest) }
    }

    Component.onCompleted: {
        load()
        reroll()
    }

    Connections {
        target: R.Api

        function onLibraryChanged() { page.load() }
        function onConfiguredChanged() {
            page.load()
            page.reroll()
        }
        function onPlaylistsChanged() { page.load() }
    }
    Connections {
        target: R.Player

        // Scrobbles change the recent albums: refresh after a song starts, as
        // the desktop's Home.
        function onIndexChanged() { refresh.restart() }
        function onQueueChanged() { page.syncPlaying() }
        // The album to rediscover starts to play: another one takes its place.
        function onCurrentChanged() {
            if (page.pick && R.Player.current && R.Player.current.albumId === page.pick.id)
                page.reroll()
        }
        function onLiked() { R.Api.starredSongs(function (l) { page.add({ favorites: l.length }) }) }
        // A play that found nothing says so.
        function onNothing(what) {
            Notices.show(what === "favorites"
                         //% "No favorites yet"
                         ? qsTrId("ryugin-la-no_favorites_yet")
                         //% "Nothing to play"
                         : qsTrId("ryugin-la-nothing_to_play"))
        }
    }

    Timer {
        id: refresh

        interval: 4000
        onTriggered: page.load()
    }

    SilicaFlickable {
        anchors.fill: parent
        // With room for the player docked over its end (the pull-down menu owns bottomMargin).
        contentHeight: column.height + Theme.paddingLarge + R.Nav.playerRoom

        PullDownMenu {
            MenuItem {
                //% "Settings"
                text: qsTrId("ryugin-me-settings")
                onClicked: R.Nav.open("SettingsPage")
            }
            MenuItem {
                visible: R.Api.configured // no server: nothing to search
                //% "Search"
                text: qsTrId("ryugin-me-search")
                onClicked: R.Nav.open("SearchPage")
            }
        }

        Column {
            id: column

            visible: R.Api.configured // none: the placeholder alone
            width: parent.width

            PageHeader {
                title: "Ryūgin"
            }

            Component {
                id: resumeBlock

                Column {
                    SectionHeader {
                        //% "Resume"
                        text: qsTrId("ryugin-he-resume")
                    }
                    Row {
                        x: Theme.horizontalPageMargin - Theme.paddingSmall

                        Repeater {
                            model: page.rows.resume

                            delegate: AlbumTile {
                                width: (column.width - 2 * (Theme.horizontalPageMargin - Theme.paddingSmall)) / 5
                                album: modelData
                            }
                        }
                    }
                }
            }
            // Resume first in portrait: the Play rows stay in the thumb's reach. Landscape: two
            // blocks a row, as Jolla's Settings (Play | Library, Rediscover | New), and Resume
            // under them at full width: its covers are large there.
            Loader {
                width: column.width
                active: !page.isLandscape && page.rows.resume.length > 0
                visible: active // a Loader keeps its old height when off: out of the layout
                sourceComponent: resumeBlock
            }
            Grid {
                columns: page.isLandscape ? 2 : 1

                Column {
                    width: page.cell

                    SectionHeader {
                        //% "Play"
                        text: qsTrId("ryugin-he-play")
                    }
                    Repeater {
                        model: [
                            //% "Roll the dice"
                            { name: qsTrId("ryugin-la-roll_the_dice"),
                              //% "%n random songs"
                              hint: qsTrId("ryugin-de-n_random_songs", 50),
                              icon: R.Icons.silica("dices", Theme.iconSizeMedium, Theme.primaryColor),
                              what: "lucky",
                              run: function () { R.Player.lucky() } },
                            //% "Library radio"
                            { name: qsTrId("ryugin-la-library_radio"),
                              //% "%n random songs"
                              hint: qsTrId("ryugin-de-n_random_songs", 500),
                              icon: "image://theme/icon-m-media-radio",
                              what: "radio",
                              run: function () { R.Player.radio() } },
                            //% "Heartbeat"
                            { name: qsTrId("ryugin-la-heartbeat"),
                              //% "Your favorites, at random"
                              hint: qsTrId("ryugin-de-favorites_at_random"),
                              icon: R.Icons.silica("heartbeat", Theme.iconSizeMedium, Theme.primaryColor),
                              what: "favorites",
                              run: function () { R.Player.favorites() } },
                            //% "Karaoke"
                            { name: qsTrId("ryugin-la-karaoke"),
                              //% "Songs to sing"
                              hint: qsTrId("ryugin-de-songs_to_sing"),
                              icon: "image://theme/icon-m-mic",
                              what: "karaoke",
                              // Now playing on the lyrics, as the desktop's
                              run: function () {
                                  R.Player.sing(function () {
                                      R.Nav.layout.upNext = false
                                      R.Nav.open("NowPlayingPage")
                                  })
                              } }
                        ]

                        delegate: BackgroundItem {
                            id: action

                            width: page.cell
                            height: Theme.itemSizeMedium
                            enabled: R.Api.configured
                            onClicked: modelData.run()

                            // Its songs asked for: busy until they play (karaoke takes seconds on a
                            // big library).
                            BusyIndicator {
                                anchors {
                                    right: parent.right
                                    rightMargin: Theme.horizontalPageMargin
                                    verticalCenter: parent.verticalCenter
                                }
                                size: BusyIndicatorSize.ExtraSmall
                                running: R.Player.starting === modelData.what
                            }
                            Icon {
                                id: actionIcon

                                anchors {
                                    left: parent.left
                                    leftMargin: Theme.horizontalPageMargin
                                    verticalCenter: parent.verticalCenter
                                }
                                source: modelData.icon
                                highlighted: action.highlighted
                            }
                            Column {
                                anchors {
                                    left: actionIcon.right
                                    leftMargin: Theme.paddingLarge
                                    right: parent.right
                                    rightMargin: Theme.horizontalPageMargin
                                    verticalCenter: parent.verticalCenter
                                }

                                Label {
                                    width: parent.width
                                    truncationMode: TruncationMode.Fade
                                    color: action.highlighted ? palette.highlightColor : palette.primaryColor
                                    text: modelData.name
                                }
                                Label {
                                    width: parent.width
                                    truncationMode: TruncationMode.Fade
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    color: action.highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
                                    text: modelData.hint
                                }
                            }
                        }
                    }
                }
                Column {
                    width: page.cell

                    SectionHeader {
                        //% "Library"
                        text: qsTrId("ryugin-he-library")
                    }

                    Repeater {
                        model: [
                            //% "Albums"
                            { name: qsTrId("ryugin-la-albums"), icon: "image://theme/icon-m-media-albums", page: "AlbumsPage", key: "albums" },
                            //% "Artists"
                            { name: qsTrId("ryugin-la-artists"), icon: "image://theme/icon-m-media-artists", page: "ArtistsPage", key: "artists" },
                            //% "Playlists"
                            { name: qsTrId("ryugin-la-playlists"), icon: "image://theme/icon-m-media-playlists", page: "PlaylistsPage", key: "playlists" },
                            //% "Favorites"
                            { name: qsTrId("ryugin-la-favorites"), icon: R.Icons.silica("heart", Theme.iconSizeMedium, Theme.primaryColor), page: "FavoritesPage", key: "favorites" }
                        ]

                        delegate: BackgroundItem {
                            id: section

                            width: page.cell
                            height: Theme.itemSizeSmall
                            enabled: R.Api.configured
                            onClicked: R.Nav.open(modelData.page)

                            Icon {
                                id: icon

                                anchors {
                                    left: parent.left
                                    leftMargin: Theme.horizontalPageMargin
                                    verticalCenter: parent.verticalCenter
                                }
                                source: modelData.icon
                                highlighted: section.highlighted
                            }
                            Label {
                                anchors {
                                    left: icon.right
                                    leftMargin: Theme.paddingLarge
                                    right: count.left
                                    rightMargin: Theme.paddingMedium
                                    verticalCenter: parent.verticalCenter
                                }
                                truncationMode: TruncationMode.Fade
                                color: section.highlighted ? palette.highlightColor : palette.primaryColor
                                text: modelData.name
                            }
                            Label {
                                id: count

                                anchors {
                                    right: parent.right
                                    rightMargin: Theme.horizontalPageMargin
                                    verticalCenter: parent.verticalCenter
                                }
                                font.pixelSize: Theme.fontSizeSmall
                                color: section.highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
                                text: page.counts[modelData.key] || ""
                            }
                        }
                    }
                }
                // An album to rediscover: below, and its title in the plain colour, so it never
                // passes for the song playing (the highlight marks that one in the lists).
                Column {
                    width: page.cell
                    visible: page.pick !== null

                    SectionHeader {
                        //% "Rediscover"
                        text: qsTrId("ryugin-he-rediscover")
                    }
                    BackgroundItem {
                        id: pickItem

                        width: page.cell
                        height: Math.max(art.height, words.height) // a title on two lines is the taller
                        onClicked: R.Nav.openAlbum(page.pick.id)

                        R.Cover {
                            id: art

                            x: Theme.horizontalPageMargin
                            anchors.verticalCenter: parent.verticalCenter
                            // Landscape: as tall as the four new albums beside it.
                            width: Math.round(page.isLandscape ? Math.min(4 * Theme.itemSizeSmall, page.cell * 0.45) : page.width * 0.36)
                            height: width
                            radius: Theme.paddingSmall
                            size: R.Api.albumCover // fetched ahead: at once
                            coverId: page.pick ? page.pick.cover : ""
                        }
                        Column {
                            id: words

                            anchors {
                                left: art.right
                                leftMargin: Theme.paddingLarge
                                right: parent.right
                                rightMargin: Theme.horizontalPageMargin
                                verticalCenter: parent.verticalCenter
                            }
                            spacing: Theme.paddingSmall

                            Label {
                                width: parent.width
                                color: pickItem.highlighted ? palette.highlightColor : palette.primaryColor
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                text: page.pick ? page.pick.title : ""
                            }
                            Label {
                                width: parent.width
                                font.pixelSize: Theme.fontSizeSmall
                                color: pickItem.highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
                                truncationMode: TruncationMode.Fade
                                text: page.pick ? page.pick.artist + (page.pick.year ? "  ·  " + page.pick.year : "") : ""
                            }
                            Item {
                                width: 1
                                height: Theme.paddingMedium
                            }
                            Row {
                                spacing: Theme.paddingMedium

                                Button {
                                    anchors.verticalCenter: parent.verticalCenter
                                    preferredWidth: Theme.buttonWidthExtraSmall
                                    text: qsTrId("ryugin-me-play_album")
                                    onClicked: R.Player.playAlbum(page.pick)
                                }
                                IconButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    icon.source: R.Icons.silica("refresh-cw", Theme.iconSizeMedium, Theme.primaryColor)
                                    onClicked: page.reroll()
                                }
                            }
                        }
                    }
                }
                Column {
                    width: page.cell

                    SectionHeader {
                        visible: page.rows.news.length > 0
                        //% "New"
                        text: qsTrId("ryugin-he-new")
                    }
                    // New in the library: a small cover under the rows' icons, the names under their labels.
                    Repeater {
                        model: page.allNew ? page.rows.news : page.rows.news.slice(0, 4)

                        delegate: BackgroundItem {
                            id: news

                            width: page.cell
                            height: Theme.itemSizeSmall
                            onClicked: R.Nav.openAlbum(modelData.id)

                            R.Cover {
                                x: Theme.horizontalPageMargin
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.iconSizeMedium
                                height: width
                                radius: Theme.paddingSmall / 2
                                size: 128
                                coverId: modelData.cover
                            }
                            Column {
                                anchors {
                                    left: parent.left
                                    leftMargin: page.labelX
                                    right: parent.right
                                    rightMargin: Theme.horizontalPageMargin
                                    verticalCenter: parent.verticalCenter
                                }

                                Label {
                                    width: parent.width
                                    truncationMode: TruncationMode.Fade
                                    color: news.highlighted ? palette.highlightColor : palette.primaryColor
                                    text: modelData.title
                                }
                                Label {
                                    width: parent.width
                                    truncationMode: TruncationMode.Fade
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    color: news.highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
                                    text: modelData.artist
                                }
                            }
                        }
                    }
                    BackgroundItem {
                        id: moreNew

                        readonly property int more: page.rows.news.length - 4

                        visible: more > 0 && !page.allNew
                        width: page.cell
                        height: Theme.itemSizeExtraSmall
                        onClicked: page.allNew = true

                        Label {
                            x: page.labelX
                            anchors.verticalCenter: parent.verticalCenter
                            font.pixelSize: Theme.fontSizeSmall
                            color: moreNew.highlighted ? palette.highlightColor : palette.secondaryColor
                            //% "and %n more"
                            text: qsTrId("ryugin-la-and_n_more", moreNew.more)
                        }
                    }
                }
            }
            Loader {
                width: column.width
                active: page.isLandscape && page.rows.resume.length > 0
                visible: active
                sourceComponent: resumeBlock
            }
        }

        ViewPlaceholder {
            enabled: !R.Api.configured
            //% "No Navidrome server"
            text: qsTrId("ryugin-la-no_navidrome_server")
            //% "Pull down for Settings"
            hintText: qsTrId("ryugin-de-pull_down")
        }

        VerticalScrollDecorator {}
    }
}
