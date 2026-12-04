pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as C

// type "starred": Favorites.
Item {
    id: page
    property string type: ""
    property var albums: []
    readonly property bool searchable: true
    readonly property string filter: titleBox.filter
    function startSearch() { titleBox.start(); }
    function load() {
        const done = function (l) { if (!page) return; page.albums = l; };
        if (type === "starred")
            Api.albumList("starred", 500, 0, done);
        else
            Api.allAlbums(done);
    }
    Component.onCompleted: load()
    Connections { target: Api; function onLibraryChanged() { page.load(); } }
    TitleSearch {
        id: titleBox
        x: 28
        y: 8
        size: 30
        title: page.type === "starred" ? /*% "Favorites" */ qsTrId("ryugin-he-favorites") : /*% "Albums" */ qsTrId("ryugin-he-albums")
    }
    GridView {
        id: grid
        objectName: "albumGrid"
        anchors.fill: parent
        // Part of the margins inside the grid: a hovered card grows into them, not cut.
        anchors.topMargin: 56
        anchors.leftMargin: 20
        topMargin: 8
        leftMargin: 8
        // A phone: cards of 150 px or more, at least two (upright, the Jolla Phone's 354 px
        // gave one with half the width empty); four on its side.
        readonly property int columns: Nav.phone ? Math.max(2, Math.floor((width - 36) / 150)) : Math.max(1, Math.floor((width - 36) / 190))
        cellWidth: (width - 36) / columns
        // The gap between rows is the one between cards: a card, its two title lines (as
        // AlbumCard draws them, in this system's font), a gap.
        readonly property real card: Math.min(168, cellWidth - (Nav.phone ? 14 : 22))
        readonly property real titles: 10 + titleLine.height + 3 + artistLine.height
        cellHeight: card + titles + (cellWidth - card)
        Text { id: titleLine; visible: false; text: "Ag"; font.pixelSize: 14 }
        Text { id: artistLine; visible: false; text: "Ag"; font.pixelSize: 12 }
        clip: true
        model: page.albums.filter(function (a) { return Nav.matches(a.title + " " + a.artist, page.filter); })
        delegate: AlbumCard { required property var modelData; album: modelData; width: grid.card }
        boundsBehavior: Flickable.StopAtBounds
        C.ScrollBar.vertical: Scroller {}
    }
}
