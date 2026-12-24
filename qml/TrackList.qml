pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as C

ListView {
    id: list
    property var tracks: []
    // A playlist's page: all its songs (tracks may be a search's part of them), and whether
    // the user may change it (Navidrome lets its owner only).
    property string playlistId: ""
    property var all: tracks
    property bool editable: false
    property bool showArtist: true
    property bool showNumber: true
    property var album: null
    readonly property bool showCover: album === null
    model: tracks
    interactive: false
    height: contentHeight
    spacing: 2
    // In a page that scrolls (view: Page.qml, the list in its column), only the rows in
    // sight are made, with a page's height more on each side: all 500 rows of a long
    // playlist took 0.7 s to open. seen: the page's top in the list.
    property Flickable view: null
    readonly property real seen: view ? view.contentY - y - parent.y : 0
    displayMarginBeginning: view ? -Math.max(0, seen - view.height) : 0
    displayMarginEnd: view ? -Math.max(0, height - seen - 2 * view.height) : 0
    delegate: Column {
        id: entry
        required property var modelData
        required property int index
        width: list.width
        Item {
            visible: list.album !== null && Api.discStart(list.tracks, entry.index)
            width: parent.width
            height: 40
            Cover {
                id: disc
                x: 10
                anchors.bottom: parent.bottom
                width: 28
                height: 28
                radius: 4
                size: 96
                coverId: parent.visible ? entry.modelData.cover : ""
            }
            Text {
                anchors.left: disc.right
                anchors.leftMargin: 12
                anchors.right: parent.right
                anchors.verticalCenter: disc.verticalCenter
                text: Api.discName(list.album, entry.modelData.disc)
                color: Theme.dim
                font.pixelSize: 13
                font.letterSpacing: 1.2
                font.capitalization: Font.AllUppercase
                elide: Text.ElideRight
            }
        }
        Rectangle {
            id: row
            readonly property var modelData: entry.modelData
            readonly property int index: entry.index
            readonly property bool isCurrent: Player.current !== null && Player.current.id === modelData.id
            property bool starred: modelData.starred
            width: list.width
            height: list.showCover ? 56 : 44
            // Offline, a song not on this device: faint (it may still play from the cache).
            opacity: Api.offline && !Api.onDevice(modelData.id) ? 0.45 : 1
            radius: Theme.radius
            color: Theme.lit(row.isCurrent, area.containsMouse)
            Behavior on color { ColorAnimation { duration: 120 } }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: function (m) {
                    if (m.button === Qt.RightButton)
                        list.openMenu(row.index);
                    else
                        Player.play(list.tracks, row.index);
                }
            }
            Item {
                id: num
                x: 10
                width: 34
                height: parent.height
                Text {
                    anchors.centerIn: parent
                    visible: !row.isCurrent && !area.containsMouse
                    text: list.showNumber && row.modelData.number ? row.modelData.number : row.index + 1
                    color: Theme.faint
                    font.pixelSize: 13
                }
                Loader {
                    anchors.centerIn: parent
                    active: row.isCurrent || area.containsMouse
                    sourceComponent: Icon { name: row.isCurrent && Player.playing ? "volume-2" : "play"; size: 15; color: row.isCurrent ? Theme.gold : Theme.text }
                }
            }
            Cover {
                id: thumb
                anchors.left: num.right
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                visible: list.showCover
                width: visible ? 40 : 0
                height: width
                radius: Theme.radius
                size: 96
                coverId: visible ? row.modelData.cover : ""
            }
            Column {
                anchors.left: thumb.right
                anchors.leftMargin: list.showCover ? 14 : 6
                anchors.right: marks.width > 0 ? marks.left : dur.left
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Text { width: parent.width; text: row.modelData.title; color: row.isCurrent ? Theme.gold : Theme.text; font.pixelSize: 14; elide: Text.ElideRight }
                Text { width: parent.width; visible: list.showArtist; text: row.modelData.artist; color: Theme.dim; font.pixelSize: 12; elide: Text.ElideRight }
            }
            // The song's lyrics: the mic synced (by line or by word), the quote the text only;
            // made for those songs only, as the heart.
            // Then a faint check: the song is on this device (pinned).
            Row {
                id: marks
                anchors.right: dur.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Loader {
                    id: lyricsMark
                    readonly property string kind: Player.lyricsMark(row.modelData.id)
                    active: kind !== ""
                    visible: active
                    sourceComponent: Icon { name: lyricsMark.kind; size: 14; color: Theme.faint }
                }
                Loader {
                    objectName: "onDevice"
                    active: Api.onDevice(row.modelData.id)
                    visible: active
                    sourceComponent: Icon { name: "check"; size: 14; color: Theme.faint }
                }
            }
            Text {
                id: dur
                anchors.right: star.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: Theme.time(row.modelData.duration)
                color: Theme.dim
                font.pixelSize: 12
            }
            IconButton {
                id: star
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                icon: row.starred ? "heart-fill" : "heart"
                iconSize: 16
                active: row.starred
                onClicked: {
                    // Rows get a copy of the track: change the list's own object too.
                    const t = list.tracks[row.index];
                    t.starred = !row.starred;
                    Player.setStarred(t.id, t.starred);
                }
            }
            Connections {
                target: Player
                function onLiked(songId, on) { if (songId === row.modelData.id) row.starred = on; }
            }
        }
    }

    // A right click on a song: one menu for all the rows (one each weighed on a long list).
    // Playlists: the user's own, asked as it opens; a song is added at their end.
    function openMenu(index) {
        songMenu.at = index;
        Api.playlists(function (l) { songMenu.playlists = l.filter(function (p) { return Api.mine(p.owner); }); });
        songMenu.popup();
    }
    // Navidrome said no: why, for a while over the page.
    function said(e) {
        if (e) {
            note.text = e;
            note.open();
        }
    }
    // Out by its place in the whole playlist (tracks may be filtered); Api checks it first.
    function removeSong(song) {
        Api.removeFromPlaylist(playlistId, all.indexOf(song), all.map(function (t) { return t.id; }), said);
    }
    C.Menu {
        id: songMenu
        property int at: -1
        property var playlists: []
        readonly property var song: at >= 0 && at < list.tracks.length ? list.tracks[at] : null
        C.MenuItem { text: qsTrId("ryugin-me-add_to_queue"); onTriggered: Player.enqueue([songMenu.song]) }
        C.Menu {
            id: addTo
            title: /*% "Add to playlist" */ qsTrId("ryugin-me-add_to_playlist")
            C.MenuItem { objectName: "newPlaylist"; text: /*% "New playlist" */ qsTrId("ryugin-me-new_playlist"); onTriggered: naming.open() }
            C.MenuSeparator {}
            Instantiator {
                model: songMenu.playlists
                delegate: C.MenuItem {
                    required property var modelData
                    text: modelData.name
                    onTriggered: Api.addToPlaylist(modelData.id, [songMenu.song.id], list.said)
                }
                onObjectAdded: function (i, o) { addTo.insertItem(i + 2, o); }
                onObjectRemoved: function (i, o) { addTo.removeItem(o); }
            }
        }
        C.MenuItem {
            visible: list.album === null && !!songMenu.song && songMenu.song.albumId !== ""
            height: visible ? implicitHeight : 0
            text: qsTrId("ryugin-me-go_to_album")
            onTriggered: Nav.openAlbum(songMenu.song.albumId)
        }
        C.MenuItem {
            objectName: "removeFromPlaylist"
            visible: list.editable
            height: visible ? implicitHeight : 0
            text: /*% "Remove from playlist" */ qsTrId("ryugin-me-remove_from_playlist")
            onTriggered: list.removeSong(songMenu.song)
        }
    }
    // A new playlist with the song: its name, then it is made.
    C.Popup {
        id: naming
        parent: C.Overlay.overlay
        anchors.centerIn: parent
        modal: true
        padding: 16
        background: Rectangle { color: Theme.popup; radius: Theme.radius; border.color: Theme.border }
        onOpened: { newName.text = ""; newName.forceActiveFocus(); }
        contentItem: Field {
            id: newName
            objectName: "newPlaylistName"
            implicitWidth: 300
            icon: "list-plus"
            placeholderText: qsTrId("ryugin-ph-new_playlist_s_name")
            onAccepted: {
                if (text.trim() !== "")
                    Api.createPlaylist(text.trim(), [songMenu.song.id], function (e) { list.said(e); if (!e) naming.close(); });
            }
        }
    }
    C.ToolTip {
        id: note
        parent: C.Overlay.overlay
        x: (parent.width - width) / 2
        y: parent.height - height - 96
        timeout: 4000
    }
}
