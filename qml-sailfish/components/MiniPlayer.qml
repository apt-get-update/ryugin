import QtQuick 2.0
import Sailfish.Silica 1.0
import Sailfish.Silica.Background 1.0
import "../../qml" as R

DockedPanel {
    id: panel

    property ApplicationWindow window // the window under the bar, for its glass
    readonly property var songPalette: content.palette
    readonly property bool _songPage: pageStack.currentPage !== null
                                      && ["NowPlayingPage", "QueuePage", "LyricsPage"].indexOf(pageStack.currentPage.objectName) >= 0

    width: parent.width
    height: Theme.itemSizeLarge
    dock: Dock.Bottom
    // Out of the keyboard's way, as Jolla's media panel.
    opacity: Qt.inputMethod.visible ? 0 : 1

    Behavior on opacity {
        FadeAnimation {}
    }
    // A Binding, not a plain one: a swipe down sets open itself, which would end a plain
    // binding and leave the player gone.
    Binding on open {
        value: R.Player.current !== null && !panel._songPage
    }

    // Glass, from Silica's public parts (Sailfish.Silica.Background), as Lipstick builds its
    // own blur: the page under the bar (and a margin above it: the blur reads past the
    // bar's top), captured live, blurred by Silica's glass filter for the scheme, toned, the
    // ambience's grain (Silica's pattern tile at 10 %), and the panel's own tint over it. The
    // wallpaper (the song's or the ambience) is Lipstick's, under the window: it shows
    // through, already blurred. Native DockedPanel has no blur: this is Ryūgin's look.
    background: Component {
        SilicaControl {
            id: glass

            readonly property bool light: palette.colorScheme === Theme.DarkOnLight

            clip: true
            palette.highlightBackgroundColor: pageStack.palette.highlightBackgroundColor
            palette.highlightDimmerColor: pageStack.palette.highlightDimmerColor

            // Without the song's cover, a base the page's text cannot show through.
            Rectangle {
                anchors.fill: parent
                visible: opacity > 0
                color: glass.light ? "white" : "black"
                opacity: wall.visible ? 0 : 0.85
            }
            // The song's cover is Lipstick's wallpaper, in its own window under this one: a
            // window cannot capture another, and the pages are clear, so the bar draws the
            // same picture as its opaque base, placed as the wallpaper window places it (the
            // picture's silica-square crop, a square of the screen's height centred on the
            // screen), blurred by Silica's glass filter, with Lipstick's 60 % dim over it.
            Item {
                id: wall

                readonly property string image: under.window ? String(under.window.background.image) : ""
                // Where the screen's square lands in the bar: mapped from the window's pages
                // (the screen's frame), turned with them; again when the capture's rect moves.
                readonly property var at: {
                    under.sourceRect // qmllint disable confusing-expression-statement
                    var s = under.sourceItem
                    if (!s)
                        return { x: 0, y: 0, r: 0 }
                    var left = (s.width - Screen.height) / 2
                    var a = glass.mapFromItem(s, left, 0)
                    var b = glass.mapFromItem(s, left + 1, 0)
                    return { x: a.x, y: a.y, r: Math.atan2(b.y - a.y, b.x - a.x) * 180 / Math.PI }
                }

                objectName: "miniWall"
                visible: image !== ""
                x: at.x
                y: at.y
                width: Screen.height
                height: Screen.height
                rotation: at.r
                transformOrigin: Item.TopLeft

                FilteredImage {
                    anchors.fill: parent
                    source: wall.visible ? "image://silica-square/" + encodeURIComponent(wall.image) : ""
                    asynchronous: true
                    filters: [glass.light ? Filters.glassBlurLight : Filters.glassBlurDark]
                }
                Rectangle {
                    anchors.fill: parent
                    color: glass.light ? "white" : "black"
                    opacity: 0.6
                }
            }
            // The window's pages under the bar, turned to the bar's frame (the pages stay in
            // the screen's, the bar turns with the page). The bar is out of the pages
            // (DockedPanel moves to the window's rotating item), so it never captures itself.
            // Drawn but zero-sized, as Fuyō's Glass: a texture for the filter, nothing on
            // screen (a visible: false capture is not filled on the phone).
            ShaderEffectSource {
                id: under

                readonly property ApplicationWindow window: panel.window
                readonly property bool turned: Math.abs(rotation) % 180 === 90

                anchors.centerIn: frame
                width: 0
                height: 0
                rotation: under.window ? under.window.contentItem.rotation - under.window.screenRotation : 0
                live: panel.open // open from the start (a song restored): never "expanded"
                sourceItem: under.window ? under.window.contentItem : null
                // the filter takes 192 px at most
                textureSize: turned ? Qt.size(frame.height / 4, frame.width / 4) : Qt.size(frame.width / 4, frame.height / 4)
                sourceRect: {
                    // Again when the bar moves or turns.
                    panel.y
                    panel.width
                    panel.height
                    rotation
                    if (!sourceItem)
                        return Qt.rect(0, 0, 0, 0)
                    var a = frame.mapToItem(sourceItem, 0, 0)
                    var b = frame.mapToItem(sourceItem, frame.width, frame.height)
                    return Qt.rect(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.abs(b.x - a.x), Math.abs(b.y - a.y))
                }
            }
            Item {
                id: frame

                y: -2 * Theme.paddingLarge
                width: parent.width
                height: parent.height - y
            }
            // The capture's picture is in the screen's frame and FilteredImage reads its texture
            // as it is: turned and sized as the capture, so in landscape it is not a tall strip
            // stretched across the bar.
            FilteredImage {
                objectName: "miniGlass"
                anchors.centerIn: frame
                width: under.turned ? frame.height : frame.width
                height: under.turned ? frame.width : frame.height
                rotation: under.rotation
                sourceItem: under
                filters: [glass.light ? Filters.glassBlurLight : Filters.glassBlurDark]
            }
            Rectangle {
                anchors.fill: parent
                visible: !glass.light // glassBlurLight lifts the picture itself (+0.35)
                color: "black"
                opacity: 0.3 // with the filter's value x 0.85: as dark as the old 0.4
            }
            Rectangle {
                anchors.fill: parent
                visible: !glass.light
                color: glass.palette.highlightDimmerColor
                opacity: 0.12
            }
            Image {
                anchors.fill: parent
                source: "image://theme/graphic-shader-texture"
                fillMode: Image.Tile
                smooth: false
                opacity: 0.1
            }
            PanelBackground {
                anchors.fill: parent
            }
        }
    }

    // Its content clear of the display's notch (the screen's top: at the bar's left end in
    // landscape, its right end turned over), as Keel keeps pages clear of it; the glass
    // goes under it, as the wallpaper.
    SilicaControl {
        id: content

        readonly property int orientation: pageStack.currentPage ? pageStack.currentPage.orientation : Orientation.Portrait

        anchors {
            fill: parent
            leftMargin: orientation === Orientation.Landscape ? Screen.topCutout.height : 0
            rightMargin: orientation === Orientation.LandscapeInverted ? Screen.topCutout.height : 0
        }

        BackgroundItem { // lit while pressed, as Jolla's
            anchors.fill: parent
            onClicked: R.Nav.open("NowPlayingPage")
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
                // Offline: a small dot before the title, no banner.
                leftPadding: R.Api.offline ? offlineDot.width + Theme.paddingSmall : 0
                truncationMode: TruncationMode.Fade
                text: R.Player.current ? R.Player.current.title : ""

                Rectangle {
                    id: offlineDot

                    visible: R.Api.offline
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(6 * Theme.pixelRatio)
                    height: width
                    radius: width / 2
                    color: palette.highlightColor
                }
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
                enabled: R.Player.queue.length > 1 // something to go forward to, as Now playing's
                icon.source: "image://theme/icon-m-next"
                onClicked: R.Player.next()
            }
        }
    }
}
