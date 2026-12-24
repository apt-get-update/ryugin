import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

// As the Media player shows an album.
Page {
    id: page

    property string albumId
    property var album: null
    property var tracks: []
    property bool loaded
    readonly property bool hidden: album !== null && R.Api.hidden[album.id] !== undefined
    readonly property bool pinned: R.Api.isPinned(albumId)

    R.PinWatch {
        view: page
    }

    RemorsePopup {
        id: remorse
    }

    Component.onCompleted: R.Api.getAlbum(albumId, function (a, t) {
        if (!page)
            return // gone before Navidrome answered
        page.album = a
        page.tracks = t
        page.loaded = true
    })

    // In landscape the cover stays at the left, as tall as the page, the songs at its right
    // (as Now playing); upright it heads the list.
    Image {
        visible: page.isLandscape
        width: visible ? page.height : 0
        height: width
        sourceSize {
            width: width
            height: height
        }
        fillMode: Image.PreserveAspectCrop
        source: visible && page.album ? R.Api.cover(page.album.cover, 720) : ""

        KeptMark {
            anchors.fill: parent
            itemId: page.albumId
        }
    }

    SilicaListView {
        id: list

        anchors.fill: parent
        anchors.leftMargin: page.isLandscape ? page.height : 0
        // Room for the player docked over its end (the pull-down menu owns bottomMargin).
        footer: Item {
            width: 1
            height: R.Nav.playerRoom
        }
        model: page.tracks

        ShareLink { id: shareLink }

        PullDownMenu {
            // Kept on the phone (its songs download); Pinned again: no more, after a remorse.
            MenuItem {
                visible: page.pinned || (page.album !== null && page.tracks.length > 0)
                text: page.pinned
                      //% "Pinned"
                      ? qsTrId("ryugin-me-pinned") + "  ✓"
                      //% "Download"
                      : qsTrId("ryugin-me-download")
                onClicked: {
                    if (!page.pinned) {
                        R.Api.pin("album", page.album, page.tracks)
                        return
                    }
                    var id = page.albumId
                    //% "Unpinning"
                    remorse.execute(qsTrId("ryugin-la-unpinning"), function () { R.Api.unpin(id) })
                }
            }
            MenuItem {
                visible: R.Api.canShare && page.album !== null
                //% "Share"
                text: qsTrId("ryugin-me-share")
                onClicked: shareLink.share({ id: page.album.id, name: page.album.title, ids: page.tracks.map(function (t) { return t.id }) })
            }
            MenuItem {
                visible: page.album !== null
                text: page.hidden
                      //% "Show album"
                      ? qsTrId("ryugin-me-show_album")
                      //% "Hide album"
                      : qsTrId("ryugin-me-hide_album")
                onClicked: R.Api.hide(page.album, !page.hidden)
            }
            MenuItem {
                visible: page.album !== null && page.album.artistId !== ""
                //% "Go to artist"
                text: qsTrId("ryugin-me-go_to_artist")
                onClicked: R.Nav.openArtist(page.album.artistId, page.album.artist)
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

        header: Column {
            width: list.width

            Image {
                visible: !page.isLandscape
                width: parent.width
                height: width
                sourceSize {
                    width: width
                    height: height
                }
                fillMode: Image.PreserveAspectCrop
                source: visible && page.album ? R.Api.cover(page.album.cover, 720) : ""

                KeptMark {
                    anchors.fill: parent
                    itemId: page.albumId
                }
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                topPadding: Theme.paddingLarge
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeLarge
                color: palette.highlightColor
                text: page.album ? page.album.title : ""
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                truncationMode: TruncationMode.Fade
                color: palette.secondaryHighlightColor
                text: page.album ? page.album.artist : ""
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                topPadding: Theme.paddingMedium
                bottomPadding: Theme.paddingMedium
                font.pixelSize: Theme.fontSizeExtraSmall
                color: palette.secondaryHighlightColor
                //% "%n songs"
                text: page.album ? [page.album.year || "", qsTrId("ryugin-la-n_songs", page.tracks.length), R.Theme.time(page.album.duration)]
                                   .filter(function (x) { return x !== "" }).join("  ·  ") : ""
            }
            Label { // songs not on the phone yet; offline, an album not kept
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                visible: text !== ""
                bottomPadding: Theme.paddingMedium
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeTiny
                color: palette.secondaryColor
                text: R.Api.keptNote(page.albumId)
            }
        }

        // A multi-disc album: each disc opens with its name and its cover (the cover of its
        // first song: Navidrome gives a disc, or a song, its own).
        delegate: Column {
            width: list.width

            Item {
                visible: R.Api.discStart(page.tracks, model.index)
                width: parent.width
                height: Theme.itemSizeSmall

                R.Cover {
                    id: disc

                    x: Theme.horizontalPageMargin
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.iconSizeMedium
                    height: width
                    radius: Theme.paddingSmall / 2
                    size: 128
                    coverId: parent.visible ? modelData.cover : ""
                }
                SectionHeader {
                    anchors {
                        left: disc.right
                        leftMargin: Theme.paddingMedium
                        right: parent.right
                        rightMargin: Theme.horizontalPageMargin
                        verticalCenter: parent.verticalCenter
                    }
                    text: R.Api.discName(page.album, modelData.disc)
                }
            }
            TrackItem {
                tracks: page.tracks
                index: model.index
                showNumber: true
                showArtist: page.album !== null && modelData.artist !== page.album.artist
            }
        }

        PageBusyIndicator {
            running: !page.loaded
        }

        VerticalScrollDecorator {}
    }
}
