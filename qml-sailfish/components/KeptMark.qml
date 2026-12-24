import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R

// Over a cover (fills it): an album or a playlist pinned, kept on the phone, shows the pin
// at the top right, on a dark disc; while its songs download, a thin line at the foot, as
// far as they got (R.Api.kept).
SilicaItem {
    id: kept

    property string itemId
    readonly property var pins: R.Api.kept(itemId)

    Rectangle {
        visible: kept.pins !== null && !kept.pins.loading
        anchors {
            top: parent.top
            right: parent.right
            margins: Theme.paddingSmall
        }
        width: Theme.iconSizeExtraSmall + Theme.paddingSmall
        height: width
        radius: width / 2
        color: Theme.rgba("black", 0.45)

        R.Icon {
            anchors.centerIn: parent
            name: "pin"
            thin: true
            size: Theme.iconSizeExtraSmall
            color: kept.palette.secondaryHighlightColor
        }
    }
    Rectangle {
        visible: kept.pins !== null && kept.pins.loading
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        height: Math.max(2, Math.round(2 * Theme.pixelRatio))
        color: Theme.rgba(kept.palette.primaryColor, 0.12)

        Rectangle {
            width: parent.width * (kept.pins ? kept.pins.fraction : 0)
            height: parent.height
            color: kept.palette.highlightColor
        }
    }
}
