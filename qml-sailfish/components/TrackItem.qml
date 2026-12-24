import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R

ListItem {
    id: item

    property var tracks: []
    property int index
    property bool showArtist: true
    property bool showNumber
    property bool queued
    // A playlist's page: its id, and whether the user may change it (its owner only).
    property string playlistId
    property bool editable
    readonly property var track: tracks[index]
    readonly property bool current: R.Player.current !== null && R.Player.current.id === track.id
    // Liked: the list holds its own copy of the song, so a like is followed here (as the
    // desktop's TrackList does).
    property bool starred: !!track.starred
    // The heart's colour, Silica's (inside the Loader, "item" is the Loader's own item).
    readonly property color heartColor: palette.highlightColor
    readonly property color markColor: current || highlighted ? palette.secondaryHighlightColor : palette.secondaryColor // in an icon, palette is its own
    readonly property string lyricsKind: R.Player.lyricsMark(track.id)
    readonly property bool here: R.Api.onDevice(track.id) // pinned, on the phone
    readonly property real ink: R.Api.offline && !here ? 0.45 : 1 // offline and not here: faint

    contentHeight: Theme.itemSizeMedium
    onClicked: queued ? R.Player.jump(index) : R.Player.play(tracks, index)

    menu: Component {
        ContextMenu {
            MenuItem {
                visible: !item.queued
                //% "Add to queue"
                text: qsTrId("ryugin-me-add_to_queue")
                onClicked: R.Player.enqueue([item.track])
            }
            MenuItem {
                //% "Add to playlist"
                text: qsTrId("ryugin-me-add_to_playlist")
                onClicked: R.Nav.open("AddToPlaylistPage", { ids: [item.track.id] })
            }
            MenuItem {
                text: item.starred
                      //% "Unlike"
                      ? qsTrId("ryugin-me-unlike")
                      //% "Like"
                      : qsTrId("ryugin-me-like")
                onClicked: R.Player.setStarred(item.track.id, !item.starred)
            }
            MenuItem {
                visible: item.track.albumId !== "" && !item.showNumber // numbered: on the album already
                //% "Go to album"
                text: qsTrId("ryugin-me-go_to_album")
                onClicked: R.Nav.openAlbum(item.track.albumId)
            }
            MenuItem {
                visible: item.editable
                //% "Remove from playlist"
                text: qsTrId("ryugin-me-remove_from_playlist")
                onClicked: item.removeFromPlaylist()
            }
        }
    }
    // Out by its place, once the remorse is over; Api checks the playlist is still the one
    // shown. Not taken out: a notice says why, and the page loads it again.
    function removeFromPlaylist() {
        var id = playlistId, at = index
        var ids = tracks.map(function (t) { return t.id })
        remorseDelete(function () {
            R.Api.removeFromPlaylist(id, at, ids, function (e) {
                if (e) {
                    Notices.show(e)
                    R.Api.playlistsChanged()
                }
            })
        })
    }

    Label {
        id: number

        visible: item.showNumber
        anchors {
            left: parent.left
            leftMargin: Theme.horizontalPageMargin
            verticalCenter: parent.verticalCenter
        }
        width: visible ? Theme.itemSizeExtraSmall / 2 : 0
        opacity: item.ink
        color: item.current ? palette.highlightColor : palette.secondaryColor
        font.pixelSize: Theme.fontSizeSmall
        text: item.track.number || ""
    }

    R.Cover {
        id: art

        visible: !item.showNumber
        anchors {
            left: parent.left
            leftMargin: Theme.horizontalPageMargin
            verticalCenter: parent.verticalCenter
        }
        width: visible ? Theme.itemSizeMedium - 2 * Theme.paddingSmall : 0
        height: width
        radius: Theme.paddingSmall / 2
        size: 128
        opacity: item.ink
        coverId: item.track.cover // hidden: no width, nothing loaded
    }

    Column {
        id: lines

        opacity: item.ink
        anchors {
            left: item.showNumber ? number.right : art.right
            leftMargin: item.showNumber ? Theme.paddingMedium : Theme.paddingLarge
            right: length.left
            rightMargin: Theme.paddingMedium
            verticalCenter: parent.verticalCenter
        }

        Label {
            id: title

            width: parent.width
            truncationMode: TruncationMode.Fade
            color: item.current || item.highlighted ? palette.highlightColor : palette.primaryColor
            text: item.track.title
        }
        Label {
            id: artist

            visible: item.showArtist
            width: parent.width
            truncationMode: TruncationMode.Fade
            font.pixelSize: Theme.fontSizeExtraSmall
            color: item.current || item.highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
            text: item.track.artist
        }
    }

    // The song's lyrics: the mic synced (by line or by word), the quote the text only.
    Component {
        id: lyricsIcon

        R.Icon {
            name: lyricsKind
            thin: true
            size: Theme.iconSizeExtraSmall
            color: markColor
        }
    }

    // The length (and a liked song's heart) on the title's line; the lyrics on the artist's,
    // or before the heart when there is no artist line. Placed by y: the lines' own Column
    // keeps an anchor to them from loading.
    Row {
        id: length

        anchors {
            right: parent.right
            rightMargin: Theme.horizontalPageMargin
        }
        y: lines.y + title.y + (title.height - height) / 2
        spacing: Theme.paddingSmall
        opacity: item.ink

        Loader {
            visible: active
            active: lyricsKind !== "" && !item.showArtist
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: lyricsIcon
        }
        Loader { // a liked song's heart, made for it only
            visible: active
            active: item.starred
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: Item {
                width: Theme.iconSizeExtraSmall
                height: width

                // Drawn once in white, tinted on the GPU (icon.frag): the song's colour fading
                // in redraws no SVG. Silica's inset: the shape in 24/29 of the box.
                R.Icon {
                    anchors.centerIn: parent
                    name: "heart-fill"
                    size: Math.round(parent.width * 24 / 29)
                    color: heartColor
                }
            }
        }
        Loader { // on the phone: a faint check before the length
            visible: active
            active: item.here
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: R.Icon {
                name: "check"
                thin: true
                size: Theme.iconSizeExtraSmall
                color: markColor
            }
        }
        Label {
            font.pixelSize: Theme.fontSizeExtraSmall
            color: markColor
            text: R.Theme.time(item.track.duration)
        }
    }
    Loader {
        opacity: item.ink
        active: lyricsKind !== "" && item.showArtist
        anchors {
            right: parent.right
            rightMargin: Theme.horizontalPageMargin
        }
        y: lines.y + artist.y + (artist.height - height) / 2
        sourceComponent: lyricsIcon
    }

    Connections {
        target: R.Player
        function onLiked(songId, on) { if (songId === item.track.id) item.starred = on }
    }
}
