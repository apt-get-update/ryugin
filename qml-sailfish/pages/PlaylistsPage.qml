import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

Page {
    id: page

    property var playlists: []
    property bool loaded

    function load() {
        R.Api.playlists(function (list) {
            if (!page)
                return // gone before Navidrome answered
            page.playlists = list
            page.loaded = true
        })
    }

    Component.onCompleted: load()

    R.PinWatch {
        view: page
    }

    Component {
        id: renameDialog

        NameDialog {
            property string playlistId

            onNamed: function (name) { R.Api.renamePlaylist(playlistId, name, function (e) { if (e) Notices.show(e) }) }
        }
    }

    Connections {
        target: R.Api

        function onPlaylistsChanged() { page.load() }
    }

    SilicaListView {
        anchors.fill: parent
        bottomMargin: R.Nav.playerRoom // the player docked over its end
        model: page.playlists

        header: PageHeader {
            //% "Playlists"
            title: qsTrId("ryugin-he-playlists")
        }

        delegate: ListItem {
            id: item

            readonly property bool faint: R.Api.offline && !R.Api.isPinned(modelData.id) // offline, not kept

            contentHeight: Theme.itemSizeMedium
            onClicked: R.Nav.openPlaylist(modelData.id, modelData.name)

            menu: Component {
                ContextMenu {
                    MenuItem {
                        text: qsTrId("ryugin-me-play")
                        onClicked: R.Api.getPlaylist(modelData.id, function (list) { R.Player.play(list, 0) })
                    }
                    MenuItem {
                        text: R.Api.isPinned(modelData.id) ? qsTrId("ryugin-me-unpin") : qsTrId("ryugin-me-download")
                        onClicked: {
                            var id = modelData.id
                            if (R.Api.isPinned(id)) {
                                item.remorseAction(qsTrId("ryugin-la-unpinning"), function () { R.Api.unpin(id) })
                            } else {
                                R.Api.pinById("playlist", id, modelData.name)
                            }
                        }
                    }
                    MenuItem {
                        visible: R.Api.mine(modelData.owner)
                        //% "Rename"
                        text: qsTrId("ryugin-me-rename")
                        onClicked: pageStack.animatorPush(renameDialog, { playlistId: modelData.id, text: modelData.name })
                    }
                    MenuItem {
                        visible: R.Api.mine(modelData.owner)
                        //% "Delete"
                        text: qsTrId("ryugin-me-delete")
                        onClicked: {
                            var id = modelData.id
                            item.remorseDelete(function () { R.Api.deletePlaylist(id, function (e) { if (e) Notices.show(e) }) })
                        }
                    }
                }
            }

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
                opacity: item.faint ? 0.45 : 1

                KeptMark {
                    anchors.fill: parent
                    itemId: modelData.id
                }
            }
            Column {
                opacity: item.faint ? 0.45 : 1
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
                    color: palette.secondaryColor
                    //% "%n songs"
                    text: qsTrId("ryugin-la-n_songs", modelData.songCount)
                }
            }
        }

        ViewPlaceholder {
            enabled: page.loaded && page.playlists.length === 0
            //% "No playlists"
            text: qsTrId("ryugin-la-no_playlists")
        }

        PageBusyIndicator {
            running: !page.loaded
        }

        VerticalScrollDecorator {}
    }
}
