import QtQuick

Item {
    id: card
    property var album
    property var song: null
    property var songs: [song]
    readonly property var item: song || album
    function playSongs() {
        Player.play(songs, Math.max(0, songs.findIndex(function (s) { return s.id === song.id; })));
    }
    // Pins are by album: a song's card shows its album's.
    readonly property string albumId: song ? song.albumId : album ? album.id : ""
    // Offline, an album not kept: faint, still there (and it opens).
    readonly property bool faint: Api.offline && !Api.isPinned(albumId)
    width: 168
    height: width + 52
    enabled: item !== null // an empty card, while its row loads
    opacity: faint ? 0.45 : 1

    Cover {
        id: art
        width: card.width
        height: card.width
        size: Api.albumCover
        coverId: card.item ? card.item.cover : ""
        scale: area.containsMouse || play.containsMouse ? 1.03 : 1
        Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            // Opens at once (its ▶ plays).
            onClicked: Nav.openAlbum(card.song ? card.song.albumId : card.album.id)
        }
        // ▶: sumi ink with a gold ring, as kintsugi; gold fills it under the mouse. It only
        // fades in: the cover already moves.
        Rectangle {
            id: playButton
            readonly property bool shown: card.item !== null && (Nav.phone || area.containsMouse || play.containsMouse)
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 10
            width: Nav.phone ? 42 : 36
            height: width
            radius: width / 2
            color: play.containsMouse ? Theme.gold : Qt.rgba(0, 0, 0, 0.55)
            border.width: 1.5
            border.color: Theme.alpha(Theme.gold, play.containsMouse ? 1 : 0.85)
            objectName: "playAlbum"
            opacity: shown ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 150 } }
            Behavior on color { ColorAnimation { duration: 120 } }
            Icon { anchors.centerIn: parent; anchors.horizontalCenterOffset: 1; name: "play-fill"; size: Nav.phone ? 18 : 15; color: play.containsMouse ? Theme.goldInk : Theme.gold }
            MouseArea {
                id: play
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: card.song ? card.playSongs() : Player.playAlbum(card.item)
            }
        }
        Kept { anchors.fill: parent; itemId: card.albumId }
    }
    Text {
        id: title
        anchors.top: art.bottom
        anchors.topMargin: 10
        width: card.width
        text: card.item ? card.item.title : ""
        color: card.faint ? Theme.faint : Theme.text
        font.pixelSize: 14
        elide: Text.ElideRight
    }
    Text {
        anchors.top: title.bottom
        anchors.topMargin: 3
        width: card.width
        text: card.item ? card.item.artist : ""
        color: Theme.dim
        font.pixelSize: 12
        elide: Text.ElideRight
    }
}
