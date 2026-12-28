import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R

// The dragon, the name and version, whose work it builds on. Laid out as Fuyō's.
Page {
    id: page

    property alias icon: icon

    // A project it builds on: its name (a tap opens its site), and what comes from it.
    component Thanks: BackgroundItem {
        id: thanks
        property string name
        property string what
        property string url
        height: words.height + 2 * Theme.paddingMedium
        onClicked: Qt.openUrlExternally(url)
        Column {
            id: words
            x: Theme.horizontalPageMargin
            width: parent.width - 2 * x
            anchors.verticalCenter: parent.verticalCenter
            Label {
                width: parent.width
                text: thanks.name
                truncationMode: TruncationMode.Fade
                color: thanks.highlighted ? page.palette.highlightColor : page.palette.primaryColor
            }
            Label {
                width: parent.width
                text: thanks.what
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeExtraSmall
                color: thanks.highlighted ? page.palette.secondaryHighlightColor : page.palette.secondaryColor
            }
        }
    }

    SilicaFlickable {
        anchors.fill: parent
        bottomMargin: R.Nav.playerRoom // the player docked over its end
        contentHeight: content.height + Theme.paddingLarge

        PullDownMenu {
            MenuItem {
                //% "Licence"
                text: qsTrId("ryugin-me-licence")
                onClicked: Qt.openUrlExternally("https://github.com/apt-get-update/ryugin/blob/master/LICENSE")
            }
            MenuItem {
                //% "Source code"
                text: qsTrId("ryugin-me-source_code")
                onClicked: Qt.openUrlExternally("https://github.com/apt-get-update/ryugin")
            }
        }

        Column {
            id: content
            width: parent.width

            PageHeader {
                //% "About Ryūgin"
                title: qsTrId("ryugin-he-about_ryugin")
            }

            Image {
                id: icon
                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.iconSizeExtraLarge
                height: width
                sourceSize: Qt.size(width, height)
                source: "../icon.png"
            }
            Item { width: 1; height: Theme.paddingLarge }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "龍吟 Ryūgin " + Qt.application.version
                font.pixelSize: Theme.fontSizeLarge
                color: page.palette.highlightColor
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                //% "The dragon's song"
                text: qsTrId("ryugin-la-dragon_s_song") + "\nAGPL-3.0-or-later"
                font.pixelSize: Theme.fontSizeExtraSmall
                color: page.palette.secondaryColor
            }

            SectionHeader {
                //% "Built on"
                text: qsTrId("ryugin-he-built_on")
            }
            Thanks {
                name: "SPlayer"
                //% "Design, layouts and code, by imsyy"
                what: qsTrId("ryugin-la-from_splayer")
                url: "https://github.com/imsyy/SPlayer"
            }
            Thanks {
                name: "AMLL"
                //% "Lyrics"
                what: qsTrId("ryugin-la-from_amll")
                url: "https://github.com/amll-dev/applemusic-like-lyrics"
            }
            Thanks {
                name: "Keel"
                //% "Silica on Qt 6"
                what: qsTrId("ryugin-la-from_keel")
                url: "https://github.com/patrickjquinn/shipwright-open"
            }
            Thanks {
                name: "miqt"
                //% "Qt for Go"
                what: qsTrId("ryugin-la-from_miqt")
                url: "https://github.com/mappu/miqt"
            }
            Thanks {
                name: "Chinese black dragon"
                //% "The icon's dragon, Wikimedia Commons, CC BY-SA 3.0"
                what: qsTrId("ryugin-la-from_dragon")
                url: "https://commons.wikimedia.org/wiki/File:Chinese_black_dragon.svg"
            }
        }
        VerticalScrollDecorator {}
    }
}
