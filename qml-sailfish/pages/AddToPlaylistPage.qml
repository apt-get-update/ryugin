import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// Songs (ids) added at the end of one of the user's playlists, as Jolla's Media adds them:
// a tap adds and goes back; New playlist in the pull-down menu makes one with them.
Page {
    id: page

    objectName: "AddToPlaylistPage"

    property var ids: []
    property var playlists: []
    property bool loaded
    property bool leave // a playlist made: back past this page once the dialog is gone

    function done(e) {
        if (e)
            Notices.show(e)
        else if (status === PageStatus.Active)
            pageStack.pop()
        else
            leave = true
    }

    onStatusChanged: if (status === PageStatus.Active && leave) pageStack.pop()
    Component.onCompleted: R.Api.playlists(function (list) {
        if (!page)
            return
        page.playlists = list.filter(function (p) { return R.Api.mine(p.owner) })
        page.loaded = true
    })

    Component {
        id: nameDialog

        NameDialog {
            onNamed: function (name) { R.Api.createPlaylist(name, page.ids, page.done) }
        }
    }

    SilicaListView {
        anchors.fill: parent
        model: page.playlists

        PullDownMenu {
            MenuItem {
                //% "New playlist"
                text: qsTrId("ryugin-me-new_playlist")
                onClicked: pageStack.animatorPush(nameDialog)
            }
        }

        header: PageHeader {
            //% "Add to"
            title: qsTrId("ryugin-he-add_to")
        }

        delegate: BackgroundItem {
            height: Theme.itemSizeMedium
            onClicked: R.Api.addToPlaylist(modelData.id, page.ids, page.done)

            R.Cover {
                id: art

                anchors {
                    left: parent.left
                    leftMargin: Theme.horizontalPageMargin
                    verticalCenter: parent.verticalCenter
                }
                width: Theme.itemSizeMedium - 2 * Theme.paddingSmall
                height: width
                radius: Theme.paddingSmall / 2
                size: 128
                coverId: modelData.cover
            }
            Column {
                anchors {
                    left: art.right
                    leftMargin: Theme.paddingLarge
                    right: parent.right
                    rightMargin: Theme.horizontalPageMargin
                    verticalCenter: parent.verticalCenter
                }

                Label {
                    width: parent.width
                    truncationMode: TruncationMode.Fade
                    color: highlighted ? palette.highlightColor : palette.primaryColor
                    text: modelData.name
                }
                Label {
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: highlighted ? palette.secondaryHighlightColor : palette.secondaryColor
                    text: qsTrId("ryugin-la-n_songs", modelData.songCount)
                }
            }
        }

        ViewPlaceholder {
            enabled: page.loaded && page.playlists.length === 0
            //% "Create playlist"
            text: qsTrId("ryugin-la-create_playlist")
        }

        PageBusyIndicator {
            running: !page.loaded
        }

        VerticalScrollDecorator {}
    }
}
