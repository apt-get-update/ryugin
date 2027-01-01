import QtQuick

Page {
    id: page
    property string artistId
    property string name
    property var albums: []
    property bool loaded: false
    title: name
    searchable: true
    searchHint: qsTrId("ryugin-he-albums")
    function load() { Api.getArtist(artistId, function (n, l) { if (!page) return; if (n) page.name = n; page.albums = l; page.loaded = true; }); }
    Component.onCompleted: load()
    Connections { target: Api; function onLibraryChanged() { page.load(); } }
    Row {
        spacing: 10
        TextButton { icon: "play"; text: /*% "Play all" */ qsTrId("ryugin-la-play_all"); primary: true; onClicked: Player.playArtist(page.albums) }
    }
    // Offline, an artist no album known has: one faint line.
    Text {
        objectName: "offlineNote"
        visible: Api.offline && page.loaded && page.albums.length === 0
        text: /*% "Not available offline" */ qsTrId("ryugin-la-not_offline")
        color: Theme.faint
        font.pixelSize: 14
    }
    AlbumGrid { albums: page.albums.filter(function (a) { return Nav.matches(a.title, page.filter); }) }
}
