import QtQuick

Page {
    id: page
    property string playlistId
    property string name
    property var tracks: []
    property bool editable: false // the user's own: Navidrome lets its owner change it
    property bool confirming: false // Delete asked: it asks again, in place
    property bool renaming: false
    title: name
    readonly property bool pinned: Api.isPinned(playlistId)
    PinWatch { view: page }
    searchable: true
    searchHint: qsTrId("ryugin-he-songs")
    // Loaded again once changed (here or elsewhere); a failed load keeps what is shown.
    function load() {
        Api.getPlaylist(playlistId, function (l, e, owner) {
            if (!page || e)
                return;
            page.tracks = l;
            page.editable = Api.mine(owner);
        });
    }
    Component.onCompleted: load()
    Connections { target: Api; function onPlaylistsChanged() { page.load(); } }
    function rename(text) {
        if (text.trim() === "")
            return;
        Api.renamePlaylist(playlistId, text, function (e) {
            list.said(e);
            if (!e) {
                page.name = text.trim();
                page.renaming = false;
            }
        });
    }
    Row {
        spacing: 10
        visible: !page.renaming
        TextButton { icon: "play"; text: /*% "Play" */ qsTrId("ryugin-me-play"); primary: true; onClicked: Player.play(page.tracks, 0) }
        TextButton {
            objectName: "sharePlaylist"
            visible: Api.canShare && page.tracks.length > 0 && !page.confirming
            icon: Nav.shareIcon(page.playlistId)
            text: Nav.shareText(page.playlistId)
            onClicked: Nav.share({ id: page.playlistId, name: page.name, ids: page.tracks.map(function (t) { return t.id; }) })
        }
        TextButton {
            objectName: "pinPlaylist"
            visible: (page.pinned || page.tracks.length > 0) && !page.confirming
            icon: page.pinned ? "pin" : "download"
            text: page.pinned ? qsTrId("ryugin-me-pinned") : qsTrId("ryugin-me-download")
            held: page.pinned
            onClicked: page.pinned ? Api.unpin(page.playlistId) : Api.pin("playlist", { id: page.playlistId, name: page.name, owner: page.editable ? Api.settings.user : "" }, page.tracks)
        }
        TextButton { objectName: "renamePlaylist"; visible: page.editable && !page.confirming; icon: "pencil"; text: /*% "Rename" */ qsTrId("ryugin-me-rename"); onClicked: page.renaming = true }
        TextButton { objectName: "deletePlaylist"; visible: page.editable && !page.confirming; icon: "trash-2"; text: /*% "Delete" */ qsTrId("ryugin-me-delete"); onClicked: page.confirming = true }
        Text { visible: page.confirming; anchors.verticalCenter: parent.verticalCenter; text: /*% "Delete this playlist from Navidrome?" */ qsTrId("ryugin-la-delete_playlist"); color: Theme.text; font.pixelSize: 13 }
        TextButton {
            objectName: "confirmDelete"
            visible: page.confirming
            icon: "trash-2"
            text: /*% "Delete" */ qsTrId("ryugin-me-delete")
            onClicked: Api.deletePlaylist(page.playlistId, function (err) { list.said(err); if (!err) Nav.back(); })
        }
        TextButton { visible: page.confirming; icon: "x"; text: /*% "Cancel" */ qsTrId("ryugin-la-cancel"); onClicked: page.confirming = false }
    }
    Text {
        objectName: "keptNote"
        visible: text !== ""
        text: Api.keptNote(page.playlistId)
        color: Theme.faint
        font.pixelSize: 11
    }
    // Rename in place: Enter keeps the name, Escape (or ×) leaves it.
    Row {
        spacing: 10
        visible: page.renaming
        Field {
            id: newName
            objectName: "playlistNewName"
            width: 320
            icon: "pencil"
            placeholderText: qsTrId("ryugin-la-playlist_s_name")
            onAccepted: page.rename(text)
            Keys.onShortcutOverride: function (e) { e.accepted = e.key === Qt.Key_Escape; }
            Keys.onEscapePressed: page.renaming = false
            onVisibleChanged: if (visible) { text = page.name; selectAll(); forceActiveFocus(); }
        }
        TextButton { icon: "check"; text: /*% "Save" */ qsTrId("ryugin-bt-save"); primary: true; onClicked: page.rename(newName.text) }
        TextButton { icon: "x"; text: qsTrId("ryugin-la-cancel"); onClicked: page.renaming = false }
    }
    TrackList {
        id: list
        width: parent.width
        view: page
        playlistId: page.playlistId
        all: page.tracks
        editable: page.editable
        tracks: page.tracks.filter(function (t) { return Nav.matches(t.title + " " + t.artist + " " + t.album, page.filter); })
    }
}
