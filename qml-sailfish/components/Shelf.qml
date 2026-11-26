import QtQuick 2.0
import Sailfish.Silica 1.0

// A row of albums under a section header, flicked sideways. Hidden while empty.
Column {
    id: shelf

    property alias title: header.text
    property var albums: []

    width: parent.width
    visible: albums.length > 0

    SectionHeader {
        id: header
    }

    SilicaListView {
        width: parent.width
        height: Theme.itemSizeHuge * 1.4 + Theme.itemSizeSmall
        // Its albums past the page's edge stay hidden (they showed over the next page as
        // pages slid).
        clip: true
        orientation: ListView.Horizontal
        leftMargin: Theme.horizontalPageMargin - Theme.paddingSmall
        rightMargin: leftMargin
        model: shelf.albums

        delegate: AlbumTile {
            width: Theme.itemSizeHuge * 1.4
            album: modelData
        }

        HorizontalScrollDecorator {}
    }
}
