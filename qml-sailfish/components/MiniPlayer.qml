import QtQuick 2.0
import QtQuick.Effects
import Sailfish.Silica 1.0
import "../../qml" as R

// The song playing, docked over the end of every page but its own (Now playing, Lyrics):
// its cover, title and artist, play/pause and next; a tap opens it. Frosted glass: the
// page under it blurred, toned as the ambience's panels, in the song's colours (those of
// the page stack, ryugin.qml).
DockedPanel {
    id: panel

    // The song's colours, for its text and buttons (ryugin.qml sets them).
    readonly property var songPalette: content.palette
    readonly property bool _songPage: pageStack.currentPage !== null
                                      && (pageStack.currentPage.objectName === "nowPlaying"
                                          || pageStack.currentPage.objectName === "lyrics")

    width: parent.width
    height: Theme.itemSizeLarge
    dock: Dock.Bottom
    open: R.Player.current !== null && !_songPage

    // Silica glass, as Backdrop: the page under the bar (at a quarter size: a strong blur),
    // blurred, toned to the scheme, tinted with the highlight dimmer, dithered, and the
    // ambience's panel tint over it.
    background: Component {
        SilicaItem {
            id: glass

            readonly property bool light: Theme.colorScheme === Theme.DarkOnLight

            clip: true
            palette.highlightBackgroundColor: pageStack.palette.highlightBackgroundColor
            palette.highlightDimmerColor: pageStack.palette.highlightDimmerColor

            // With a margin above: the blur reads past the bar's top.
            ShaderEffectSource {
                id: under

                readonly property real pad: 2 * Theme.paddingLarge

                y: -pad
                width: parent.width
                height: parent.height + pad
                visible: false
                live: panel.expanded
                sourceItem: pageStack
                textureSize: Qt.size(width / 4, height / 4)
                sourceRect: {
                    panel.y
                    var p = panel.mapToItem(pageStack, 0, -pad)
                    return Qt.rect(p.x, p.y, width, height)
                }
            }
            MultiEffect {
                anchors.fill: under
                source: under
                autoPaddingEnabled: false
                blurEnabled: true
                blur: 1.0
                blurMax: 64
            }
            Rectangle {
                anchors.fill: parent
                color: glass.light ? "white" : "black"
                opacity: glass.light ? 0.35 : 0.4
            }
            Rectangle {
                anchors.fill: parent
                visible: !glass.light
                color: glass.palette.highlightDimmerColor
                opacity: 0.12
            }
            Image {
                anchors.fill: parent
                source: "qrc:/qt/qml/Sailfish/Silica/ambience/glass-dither.png"
                fillMode: Image.Tile
                smooth: false
                opacity: glass.light ? 0.6 : 1.0
            }
            PanelBackground {
                anchors.fill: parent
            }
        }
    }

    SilicaItem {
        id: content

        anchors.fill: parent

        MouseArea {
            anchors.fill: parent
            onClicked: pageStack.push(Qt.resolvedUrl("../pages/NowPlayingPage.qml"))
        }

        Image {
            id: art

            anchors {
                left: parent.left
                verticalCenter: parent.verticalCenter
            }
            width: parent.height
            height: parent.height
            sourceSize {
                width: width
                height: height
            }
            fillMode: Image.PreserveAspectCrop
            source: R.Player.current ? R.Api.cover(R.Player.current.cover, 256) : ""
        }

        Column {
            anchors {
                left: art.right
                leftMargin: Theme.paddingMedium
                right: buttons.left
                verticalCenter: parent.verticalCenter
            }

            Label {
                width: parent.width
                truncationMode: TruncationMode.Fade
                text: R.Player.current ? R.Player.current.title : ""
            }
            Label {
                width: parent.width
                truncationMode: TruncationMode.Fade
                font.pixelSize: Theme.fontSizeSmall
                color: palette.secondaryColor
                text: R.Player.current ? R.Player.current.artist : ""
            }
        }

        Row {
            id: buttons

            anchors {
                right: parent.right
                rightMargin: Theme.paddingSmall
                verticalCenter: parent.verticalCenter
            }

            IconButton {
                icon.source: R.Player.playing ? "image://theme/icon-m-pause" : "image://theme/icon-m-play"
                onClicked: R.Player.toggle()
            }
            IconButton {
                icon.source: "image://theme/icon-m-next"
                onClicked: R.Player.next()
            }
        }
    }
}
