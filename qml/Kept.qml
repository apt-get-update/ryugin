import QtQuick

// Over a cover (fills it): an album or a playlist pinned, kept on this device, shows Lucide's
// pin, gold on a sumi disc, at the top right; while its songs download, a 2 px gold line at
// the foot, as far as they got (songs, the bytes of those on their way counted).
Item {
    id: kept
    property string itemId
    property int inset: 8
    readonly property var pins: Api.kept(itemId)
    Rectangle {
        objectName: "pinMark"
        visible: kept.pins !== null && !kept.pins.loading
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: kept.inset
        width: 24
        height: 24
        radius: 12
        color: Qt.rgba(0, 0, 0, 0.45)
        Icon { anchors.centerIn: parent; name: "pin"; size: 14; color: Theme.gold }
    }
    Rectangle {
        objectName: "pinProgress"
        visible: kept.pins !== null && kept.pins.loading
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 2
        color: Theme.track
        Rectangle { width: parent.width * (kept.pins ? kept.pins.fraction : 0); height: 2; color: Theme.gold }
    }
}
