import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

Page {
    id: page

    property string artistId
    property string name
    property var albums: []
    property bool loaded

    function load() {
        R.Api.getArtist(artistId, function (n, list) {
            if (!page)
                return // gone before Navidrome answered
            page.albums = list
            page.loaded = true
        })
    }

    Component.onCompleted: load()

    Connections {
        target: R.Api

        function onLibraryChanged() { page.load() } // a scan done, an album hidden
    }

    SilicaGridView {
        id: grid

        anchors.fill: parent
        bottomMargin: R.Nav.playerRoom // the player docked over its end
        cacheBuffer: 3000 // the off-screen items stay built: scrolling back is instant
        cellWidth: width / Math.max(2, Math.round(width / (Theme.itemSizeHuge * 1.5)))
        cellHeight: cellWidth + Theme.itemSizeSmall
        model: page.albums

        PullDownMenu {
            enabled: page.albums.length > 0

            MenuItem {
                //% "Play all"
                text: qsTrId("ryugin-la-play_all")
                onClicked: R.Player.playArtist(page.albums)
            }
        }

        header: PageHeader {
            title: page.name
            //% "%n albums"
            description: page.loaded ? qsTrId("ryugin-la-n_albums", page.albums.length) : ""
        }

        delegate: AlbumTile {
            width: grid.cellWidth
            album: modelData
        }

        PageBusyIndicator {
            running: !page.loaded
        }

        ViewPlaceholder {
            enabled: page.loaded && page.albums.length === 0
            // Offline, an artist no album known has.
            text: R.Api.offline
                  //% "Not available offline"
                  ? qsTrId("ryugin-la-not_offline")
                  : qsTrId("ryugin-la-no_albums")
            hintText: R.Api.offline ? "" : R.Api.error
        }

        VerticalScrollDecorator {}
    }
}
