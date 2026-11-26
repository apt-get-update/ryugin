import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// The library's sections, as Jolla's Media player lists them, then the albums played
// lately, the most played and the newest.
Page {
    id: page

    property var recent: []
    property var frequent: []
    property var newest: []

    function load() {
        R.Api.albumList("recent", 20, 0, function (l) { page.recent = l })
        R.Api.albumList("frequent", 20, 0, function (l) { page.frequent = l })
        R.Api.albumList("newest", 20, 0, function (l) { page.newest = l })
    }

    Component.onCompleted: load()

    Connections {
        target: R.Api

        function onLibraryChanged() { page.load() }
        function onConfiguredChanged() { page.load() }
    }

    SilicaFlickable {
        anchors.fill: parent
        bottomMargin: R.Player.current ? Theme.itemSizeLarge : 0 // the player docked over its end
        contentHeight: column.height + Theme.paddingLarge

        Pulley {
            MenuItem {
                text: "Settings"
                onClicked: pageStack.push(Qt.resolvedUrl("SettingsPage.qml"))
            }
            MenuItem {
                text: "Feeling lucky"
                onClicked: R.Api.randomSongs(50, function (l) { R.Player.play(l, 0) })
            }
            MenuItem {
                text: "Search"
                onClicked: pageStack.push(Qt.resolvedUrl("SearchPage.qml"))
            }
        }

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: "Ryūgin"
            }

            Repeater {
                model: [
                    { name: "Albums", icon: "image://theme/icon-m-media-albums", page: "AlbumsPage.qml" },
                    { name: "Artists", icon: "image://theme/icon-m-media-artists", page: "ArtistsPage.qml" },
                    { name: "Playlists", icon: "image://theme/icon-m-media-playlists", page: "PlaylistsPage.qml" },
                    { name: "Favorites", icon: "image://theme/icon-m-favorite", page: "FavoritesPage.qml" }
                ]

                delegate: BackgroundItem {
                    id: section

                    width: column.width
                    height: Theme.itemSizeSmall
                    enabled: R.Api.configured
                    onClicked: pageStack.push(Qt.resolvedUrl(modelData.page))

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
                            verticalCenter: parent.verticalCenter
                        }
                        color: section.highlighted ? palette.highlightColor : palette.primaryColor
                        text: modelData.name
                    }
                }
            }

            Shelf {
                title: "Recently played"
                albums: page.recent
            }
            Shelf {
                title: "Most played"
                albums: page.frequent
            }
            Shelf {
                title: "New"
                albums: page.newest
            }
        }

        ViewPlaceholder {
            enabled: !R.Api.configured
            text: "No Navidrome server"
            hintText: "Pull down for Settings"
        }

        VerticalScrollDecorator {}
    }
}
