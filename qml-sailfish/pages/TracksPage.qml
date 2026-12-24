import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

Page {
    id: page

    property string title
    property string empty
    property var tracks: []
    property bool loaded
    // A playlist's page: it is shared, and its songs taken out by its owner (editable).
    property string playlistId
    property bool editable
    readonly property bool pinned: playlistId !== "" && R.Api.isPinned(playlistId)

    R.PinWatch {
        view: page
    }

    RemorsePopup {
        id: remorse
    }

    SilicaListView {
        anchors.fill: parent
        cacheBuffer: 3000 // the off-screen items stay built: scrolling back is instant
        // Room for the player docked over its end (the pull-down menu owns bottomMargin).
        footer: Item {
            width: 1
            height: R.Nav.playerRoom
        }
        model: page.tracks

        ShareLink { id: shareLink }

        PullDownMenu {
            enabled: page.tracks.length > 0

            // A playlist kept on the phone; Pinned again: no more, after a remorse.
            MenuItem {
                visible: page.playlistId !== ""
                text: page.pinned ? qsTrId("ryugin-me-pinned") + "  ✓" : qsTrId("ryugin-me-download")
                onClicked: {
                    var id = page.playlistId
                    if (!page.pinned) {
                        R.Api.pin("playlist", { id: id, name: page.title, owner: page.editable ? R.Api.settings.user : "" }, page.tracks)
                        return
                    }
                    remorse.execute(qsTrId("ryugin-la-unpinning"), function () { R.Api.unpin(id) })
                }
            }
            MenuItem {
                visible: page.playlistId !== "" && R.Api.canShare
                //% "Share"
                text: qsTrId("ryugin-me-share")
                onClicked: shareLink.share({ id: page.playlistId, name: page.title, ids: page.tracks.map(function (t) { return t.id }) })
            }
            MenuItem {
                //% "Add to queue"
                text: qsTrId("ryugin-me-add_to_queue")
                onClicked: R.Player.enqueue(page.tracks)
            }
            MenuItem {
                //% "Play"
                text: qsTrId("ryugin-me-play")
                onClicked: R.Player.play(page.tracks, 0)
            }
        }

        header: PageHeader {
            title: page.title
            //% "%n songs"
            // and the songs not on the phone yet (offline, a playlist not kept)
            description: page.loaded ? [qsTrId("ryugin-la-n_songs", page.tracks.length), page.playlistId !== "" ? R.Api.keptNote(page.playlistId) : ""]
                                       .filter(function (x) { return x !== "" }).join("  ·  ") : ""
        }

        delegate: TrackItem {
            tracks: page.tracks
            index: model.index
            playlistId: page.playlistId
            editable: page.editable
        }

        ViewPlaceholder {
            enabled: page.loaded && page.tracks.length === 0
            text: page.empty
        }

        PageBusyIndicator {
            running: !page.loaded
        }

        VerticalScrollDecorator {}
    }
}
