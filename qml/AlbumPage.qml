import QtQuick

Page {
    id: page
    property string albumId
    property var album: null
    property var tracks: []
    searchable: true
    searchHint: qsTrId("ryugin-he-songs")
    readonly property bool hidden: album !== null && Api.hidden[album.id] !== undefined
    readonly property bool pinned: Api.isPinned(albumId)
    PinWatch { view: page }
    Component.onCompleted: Api.getAlbum(albumId, function (a, t) { if (!page) return; page.album = a; page.tracks = t; })

    Flow { // a phone puts the data under the cover
        width: parent.width
        spacing: 28
        Item {
            width: Nav.phone ? Math.min(parent.width, 300) : 230
            height: width
            Shadow { anchors.fill: art; radius: art.radius; blur: 30; offset.y: 10; color: Qt.rgba(0, 0, 0, 0.45) }
            Cover { id: art; anchors.fill: parent; size: 460; radius: Theme.radiusXl; coverId: page.album ? page.album.cover : "" }
            Kept { anchors.fill: art; itemId: page.albumId; inset: 10 }
        }
        Item { // the data at the cover's foot (under it on a phone)
            width: info.width
            height: Nav.phone ? info.height : Math.max(230, info.height) // a long title: down from the cover's top, not up off the page
            Column {
                id: info
                anchors.bottom: parent.bottom
                spacing: 10
                Text { text: /*% "Album" */ qsTrId("ryugin-la-album"); color: Theme.faint; font.pixelSize: 12 }
                Text {
                    width: Nav.phone ? page.width - 56 : page.width - 56 - 259
                    text: page.album ? page.album.title : ""
                    color: Theme.text
                    font.pixelSize: 34
                    font.weight: Font.Bold
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Text {
                    text: page.album ? page.album.artist : ""
                    color: Theme.gold
                    font.pixelSize: 15
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Nav.openArtist(page.album.artistId, page.album.artist) }
                }
                Text {
                    text: page.album ? [page.album.year || "", /*% "%n songs" */ qsTrId("ryugin-la-n_songs", page.tracks.length), Theme.time(page.album.duration)].filter(function (x) { return x !== ""; }).join("  ·  ") : ""
                    color: Theme.dim
                    font.pixelSize: 13
                }
                Text {
                    objectName: "keptNote"
                    visible: text !== ""
                    text: Api.keptNote(page.albumId)
                    color: Theme.faint
                    font.pixelSize: 11
                }
                Flow {
                    width: Nav.phone ? page.width - 56 : page.width - 56 - 259
                    spacing: 10
                    topPadding: 10
                    TextButton { icon: "play"; text: /*% "Play album" */ qsTrId("ryugin-me-play_album"); primary: true; height: 42; onClicked: Player.play(page.tracks, 0) }
                    TextButton { icon: "plus"; text: /*% "Add to queue" */ qsTrId("ryugin-me-add_to_queue"); height: 42; onClicked: Player.enqueue(page.tracks) }
                    // Kept on this device (Go downloads its songs); again: no more.
                    TextButton {
                        objectName: "pinAlbum"
                        visible: page.pinned || (page.album !== null && page.tracks.length > 0)
                        icon: page.pinned ? "pin" : "download"
                        text: page.pinned ? /*% "Pinned" */ qsTrId("ryugin-me-pinned") : /*% "Download" */ qsTrId("ryugin-me-download")
                        held: page.pinned
                        height: 42
                        onClicked: page.pinned ? Api.unpin(page.albumId) : Api.pin("album", page.album, page.tracks)
                    }
                    TextButton {
                        objectName: "hideAlbum"
                        icon: page.hidden ? "eye" : "eye-off"
                        text: page.hidden ? /*% "Show album" */ qsTrId("ryugin-me-show_album") : /*% "Hide album" */ qsTrId("ryugin-me-hide_album")
                        height: 42
                        onClicked: Api.hide(page.album, !page.hidden)
                    }
                    TextButton {
                        objectName: "shareAlbum"
                        visible: Api.canShare && !!page.album
                        icon: Nav.shareIcon(page.albumId)
                        text: Nav.shareText(page.albumId)
                        height: 42
                        onClicked: Nav.share({ id: page.album.id, name: page.album.title, ids: page.tracks.map(function (t) { return t.id; }) })
                    }
                }
            }
        }
    }
    TrackList {
        width: parent.width
        view: page
        tracks: page.tracks.filter(function (t) { return Nav.matches(t.title + " " + t.artist + " " + t.album, page.filter); })
        album: page.album
        showArtist: page.tracks.some(function (t) { return page.album && t.artist !== page.album.artist; })
    }
}
