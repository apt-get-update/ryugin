import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R

// While its row's menu is open, a tap only closes it.
BackgroundItem {
    id: tile

    property var album
    property bool opens: true
    property bool menuOpen // its row's menu shown (closing too: it starts closing at a press anywhere)

    // Offline, an album not kept: faint, still there.
    readonly property bool faint: R.Api.offline && !R.Api.isPinned(album.id)

    property bool _menuWasOpen // at the press

    signal tapped()
    signal closeMenu()

    height: width + Theme.itemSizeSmall
    onPressed: _menuWasOpen = menuOpen
    onClicked: {
        if (_menuWasOpen) {
            closeMenu()
        } else if (opens) {
            R.Nav.openAlbum(album.id)
        } else {
            tapped()
        }
    }

    R.Cover {
        id: art

        x: Theme.paddingSmall
        y: Theme.paddingSmall
        width: parent.width - 2 * Theme.paddingSmall
        height: width
        radius: Theme.paddingSmall
        size: R.Api.albumCover // the size Go fetched ahead
        coverId: tile.album.cover
        opacity: tile.faint ? 0.45 : 1

        KeptMark {
            anchors.fill: parent
            itemId: tile.album.id
        }
    }

    Column {
        opacity: tile.faint ? 0.45 : 1
        anchors {
            left: art.left
            right: art.right
            top: art.bottom
            topMargin: Theme.paddingSmall
        }

        Label {
            width: parent.width
            truncationMode: TruncationMode.Fade
            font.pixelSize: Theme.fontSizeExtraSmall
            color: tile.highlighted ? palette.highlightColor : palette.primaryColor
            text: tile.album.title
        }
        Label {
            width: parent.width
            truncationMode: TruncationMode.Fade
            font.pixelSize: Theme.fontSizeTiny
            color: tile.highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
            text: tile.album.artist
        }
    }
}
