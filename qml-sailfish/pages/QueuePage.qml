import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

Page {
    id: page

    objectName: "QueuePage" // Now playing's (attached): no mini player over it

    RemorsePopup {
        id: remorse
    }

    SilicaListView {
        id: list

        anchors.fill: parent
        cacheBuffer: 3000 // the off-screen items stay built: scrolling back is instant
        model: R.Player.queue

        PullDownMenu {
            enabled: R.Player.queue.length > 0

            MenuItem { // a new playlist, or the end of one of the user's own
                //% "Add to playlist"
                text: qsTrId("ryugin-me-add_to_playlist")
                onClicked: R.Nav.open("AddToPlaylistPage", { ids: R.Player.queue.map(function (t) { return t.id }) })
            }
            MenuItem {
                //% "Clear queue"
                text: qsTrId("ryugin-me-clear_queue")
                //% "Clearing the queue"
                onClicked: remorse.execute(qsTrId("ryugin-la-clearing_the_queue"), function () {
                    R.Player.clear()
                    // Nothing plays now: past Now playing, back to where it opened from.
                    if (page.status === PageStatus.Active)
                        pageStack.pop(pageStack.previousPage(pageStack.previousPage(page)))
                })
            }
        }

        header: PageHeader {
            //% "Queue"
            title: qsTrId("ryugin-he-queue")
            //% "%n songs"
            description: qsTrId("ryugin-la-n_songs", R.Player.queue.length)
        }

        // As a playlist's rows (TrackItem: cover, title over artist, heart, length); played,
        // then back to Now playing, the page the queue is attached to (as a picker returns
        // to its page).
        delegate: TrackItem {
            id: item

            tracks: R.Player.queue
            index: model.index
            queued: true
            onClicked: pageStack.navigateBack()

            menu: Component {
                ContextMenu {
                    MenuItem {
                        visible: item.index !== R.Player.index
                        //% "Play next"
                        text: qsTrId("ryugin-me-play_next")
                        onClicked: R.Player.move(item.index, item.index < R.Player.index ? R.Player.index : R.Player.index + 1)
                    }
                    MenuItem {
                        visible: item.index > 0
                        //% "Move to top"
                        text: qsTrId("ryugin-me-move_to_top")
                        onClicked: R.Player.move(item.index, 0)
                    }
                    MenuItem {
                        //% "Remove"
                        text: qsTrId("ryugin-me-remove")
                        onClicked: item.remorseDelete(function () { R.Player.removeAt(item.index) })
                    }
                }
            }
        }

        ViewPlaceholder {
            enabled: R.Player.queue.length === 0
            //% "The queue is empty"
            text: qsTrId("ryugin-la-the_queue_is_empty")
        }

        VerticalScrollDecorator {}
    }

    // Kept between swipes (attached): each time it comes in, at the song playing.
    onStatusChanged: if (status === PageStatus.Activating) list.positionViewAtIndex(Math.max(0, R.Player.index), ListView.Center)
}
