import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R

Column {
    id: shelf

    property alias title: header.text
    property var albums: []
    property var songs: []
    property var _held: null // the album or song whose menu is open
    property ContextMenu _menu: null

    // Shown, until it has closed (it starts closing at a press anywhere).
    readonly property bool _menuShown: _menu !== null && _menu.parent === menuSpace

    // The page's flickable the shelf is in (as Silica's ContextMenu finds its own).
    function _pageFlickable(): Flickable {
        for (let p = shelf.parent; p; p = p.parent) {
            if (p instanceof Flickable)
                return p as Flickable
        }
        return null
    }

    width: parent.width
    visible: albums.length + songs.length > 0

    SectionHeader {
        id: header
    }

    SilicaListView {
        width: parent.width
        height: Theme.itemSizeHuge * 1.4 + Theme.itemSizeSmall
        cacheBuffer: 3000 // the off-screen items stay built: scrolling back is instant
        // Its albums past the page's edge stay hidden (they showed over the next page as
        // pages slid).
        clip: true
        orientation: ListView.Horizontal
        leftMargin: Theme.horizontalPageMargin - Theme.paddingSmall
        rightMargin: leftMargin
        model: shelf.songs.length > 0 ? shelf.songs : shelf.albums

        delegate: AlbumTile {
            width: Theme.itemSizeHuge * 1.4
            album: modelData
            opens: shelf.songs.length === 0
            menuOpen: shelf._menuShown // the press closed it already (a press outside a menu does)
            highlighted: down || (menuOpen && shelf._held === modelData) // as Silica's ListItem
            onTapped: R.Player.play(shelf.songs, index)
            onPressAndHold: {
                shelf._held = modelData
                if (shelf._menu === null) {
                    shelf._menu = (shelf.songs.length > 0 ? songMenu : albumMenu).createObject(shelf)
                }
                shelf._menu.open(menuSpace)
            }
        }

        HorizontalScrollDecorator {}
    }

    // Room for the menu, as tall as it is open: what is under the row moves down. As it
    // opens, the page scrolls it clear of the player docked over the page's end (Silica
    // shows it above the page's end, under the player).
    Item {
        id: menuSpace

        width: parent.width
        height: shelf._menu !== null && shelf._menu.parent === menuSpace ? shelf._menu.height : 0
        onHeightChanged: {
            var f = shelf._menu !== null && shelf._menu.active ? shelf._pageFlickable() : null
            if (f) {
                var end = menuSpace.mapToItem(f.contentItem, 0, height).y
                var shown = f.contentY + f.height - R.Nav.playerRoom
                if (end > shown) {
                    f.contentY += end - shown
                }
            }
        }
    }

    Component {
        id: albumMenu

        ContextMenu {
            MenuItem {
                //% "Play"
                text: qsTrId("ryugin-me-play")
                onClicked: R.Player.playAlbum(shelf._held)
            }
        }
    }

    Component {
        id: songMenu

        ContextMenu {
            MenuItem {
                //% "Play album"
                text: qsTrId("ryugin-me-play_album")
                onClicked: R.Player.playAlbum(shelf._held)
            }
        }
    }
}
