import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// The queue, attached to Now playing: a tap plays a song and goes back there; a long press
// moves it (next, to the top) or takes it out. Pull down to
// save it as a playlist or clear it.
Page {
    id: page

    objectName: "QueuePage" // Now playing's (attached): no mini player over it

    RemorsePopup {
        id: remorse
    }

    // The new playlist's name.
    Component {
        id: nameDialog

        Dialog {
            canAccept: name.text.trim() !== ""
            onAccepted: R.Player.saveQueue(name.text)
            // The field and the keyboard ready to type in (Keel's field alone opens no
            // keyboard), as on the Search page.
            onStatusChanged: {
                if (status === PageStatus.Active) {
                    name.forceActiveFocus()
                    Qt.inputMethod.show()
                }
            }

            Column {
                width: parent.width

                DialogHeader {
                    //% "Save"
                    acceptText: qsTrId("ryugin-bt-save")
                }
                TextField {
                    id: name

                    width: parent.width
                    //% "Playlist's name"
                    label: qsTrId("ryugin-la-playlist_s_name")
                    placeholderText: label
                    EnterKey.enabled: text.trim() !== ""
                    EnterKey.iconSource: "image://theme/icon-m-enter-accept"
                    EnterKey.onClicked: accept()
                }
            }
        }
    }

    SilicaListView {
        id: list

        anchors.fill: parent
        model: R.Player.queue

        Pulley {
            enabled: R.Player.queue.length > 0

            MenuItem {
                //% "Save as playlist"
                text: qsTrId("ryugin-me-save_as_playlist")
                onClicked: pageStack.animatorPush(nameDialog)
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
                        onClicked: R.Player.removeAt(item.index)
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
