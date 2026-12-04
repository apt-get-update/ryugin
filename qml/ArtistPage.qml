import QtQuick

Page {
    id: page
    property string artistId
    property string name
    property var albums: []
    title: name
    searchable: true
    searchHint: qsTrId("ryugin-he-albums")
    Component.onCompleted: Api.getArtist(artistId, function (n, l) { if (!page) return; if (n) page.name = n; page.albums = l; })
    Row {
        spacing: 10
        TextButton { icon: "play"; text: /*% "Play all" */ qsTrId("ryugin-la-play_all"); primary: true; onClicked: Player.playArtist(page.albums) }
    }
    AlbumGrid { albums: page.albums.filter(function (a) { return Nav.matches(a.title, page.filter); }) }
}
