import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// One tap to play (50 random songs, the library's radio, the liked songs), then the
// library's sections with their counts, as Jolla's Media player lists them, then the rows
// Settings › Home shows: the songs played lately, the albums added lately (new music, to
// play at once), played lately and the most played.
Page {
    id: page

    property var recent: []
    property var frequent: []
    property var newest: []
    property var counts: ({}) // Library row -> its count, as Navidrome answers

    function load() {
        R.Api.albumList("recent", 20, 0, function (l) { page.recent = l })
        R.Api.albumList("frequent", 20, 0, function (l) { page.frequent = l })
        R.Api.albumList("newest", 20, 0, function (l) { page.newest = l })
        R.Api.counts(add)
        R.Api.starredSongs(function (l) { add({ favorites: l.length }) })
    }
    function add(more) {
        if (page) page.counts = Object.assign({}, page.counts, more) // not gone meanwhile
    }

    Component.onCompleted: load()

    Connections {
        target: R.Api

        function onLibraryChanged() { page.load() }
        function onConfiguredChanged() { page.load() }
        function onPlaylistsChanged() { page.load() }
    }
    Connections {
        target: R.Player

        // Scrobbles change Recent albums and Most played: refresh after a song starts, as
        // the desktop's Home.
        function onIndexChanged() { refresh.restart() }
        // A song liked or unliked: the Favorites count.
        function onLiked() { R.Api.starredSongs(function (l) { page.add({ favorites: l.length }) }) }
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

        Pulley {
            MenuItem {
                //% "Settings"
                text: qsTrId("ryugin-me-settings")
                onClicked: R.Nav.open("SettingsPage")
            }
            MenuItem {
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
                      run: function () { R.Api.randomSongs(50, function (l) { R.Player.play(l, 0) }) } },
                    //% "Library radio"
                    { name: qsTrId("ryugin-la-library_radio"),
                      //% "%n random songs"
                      hint: qsTrId("ryugin-de-n_random_songs", 500),
                      icon: "image://theme/icon-m-media-radio",
                      run: function () { R.Api.randomSongs(500, function (l) { R.Player.play(l, 0) }) } },
                    //% "Heartbeat"
                    { name: qsTrId("ryugin-la-heartbeat"),
                      //% "Your favorites, at random"
                      hint: qsTrId("ryugin-de-favorites_at_random"),
                      icon: R.Icons.silica("heartbeat", Theme.iconSizeMedium, Theme.primaryColor),
                      run: function () { R.Api.starredSongs(function (l) { R.Player.playMixed(l) }) } },
                    //% "Karaoke"
                    { name: qsTrId("ryugin-la-karaoke"),
                      //% "Songs to sing"
                      hint: qsTrId("ryugin-de-songs_to_sing"),
                      icon: "image://theme/icon-m-mic",
                      run: function () { R.Api.allSongs(function (l) { R.Player.playKaraoke(l) }) } }
                ]

                delegate: BackgroundItem {
                    id: action

                    width: column.width
                    height: Theme.itemSizeMedium
                    enabled: R.Api.configured
                    onClicked: modelData.run()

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

                    width: column.width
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

            Shelf {
                shown: R.Nav.homeShown("recentSongs")
                //% "Recently played"
                title: qsTrId("ryugin-he-recently_played")
                songs: R.Player.history
            }
            Shelf {
                shown: R.Nav.homeShown("newest")
                //% "Recently added"
                title: qsTrId("ryugin-he-recently_added")
                albums: page.newest
            }
            Shelf {
                shown: R.Nav.homeShown("recent")
                //% "Recent albums"
                title: qsTrId("ryugin-he-recent_albums")
                albums: page.recent
            }
            Shelf {
                shown: R.Nav.homeShown("frequent")
                //% "Most played"
                title: qsTrId("ryugin-he-most_played")
                albums: page.frequent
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
