pragma ComponentBehavior: Bound
import QtQuick

Page {
    id: page
    title: /*% "Playlists" */ qsTrId("ryugin-he-playlists")
    searchable: true
    property var playlists: []
    function load() { Api.playlists(function (l) { if (!page) return; page.playlists = l; }); }
    Component.onCompleted: load()
    PinWatch { view: page }
    Connections { target: Api; function onPlaylistsChanged() { page.load(); } }
    Flow {
        width: parent.width
        spacing: 22
        Repeater {
            model: page.playlists.filter(function (p) { return Nav.matches(p.name, page.filter); })
            delegate: Column {
                id: playlist
                required property var modelData
                readonly property bool faint: Api.offline && !Api.isPinned(modelData.id) // offline, not kept
                spacing: 8
                opacity: faint ? 0.45 : 1
                Cover {
                    width: 168
                    height: 168
                    size: 360
                    coverId: playlist.modelData.cover
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Nav.openPlaylist(playlist.modelData.id, playlist.modelData.name)
                    }
                    Kept { anchors.fill: parent; itemId: playlist.modelData.id }
                }
                Text { width: 168; text: playlist.modelData.name; color: Theme.text; font.pixelSize: 14; elide: Text.ElideRight }
                Text { text: /*% "%n songs" */ qsTrId("ryugin-la-n_songs", playlist.modelData.songCount); color: Theme.dim; font.pixelSize: 12 }
            }
        }
    }
}
