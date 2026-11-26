import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R

// An album as its cover, title and artist under it. A tap opens it.
BackgroundItem {
    id: tile

    property var album

    height: width + Theme.itemSizeSmall
    onClicked: pageStack.push(Qt.resolvedUrl("../pages/AlbumPage.qml"), { albumId: album.id })

    Image {
        id: art

        x: Theme.paddingSmall
        y: Theme.paddingSmall
        width: parent.width - 2 * Theme.paddingSmall
        height: width
        sourceSize {
            width: width
            height: height
        }
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        source: R.Api.cover(tile.album.cover, 360)
    }

    Column {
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
