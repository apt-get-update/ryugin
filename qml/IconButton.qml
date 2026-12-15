import QtQuick
import QtQuick.Controls

Item {
    id: b
    property string icon
    property int iconSize: 20
    property bool active: false
    property bool filled: false
    property string tip: ""
    property color iconColor: active ? Theme.gold : (btn.hovered ? Theme.text : Theme.dim)
    signal clicked()
    implicitWidth: iconSize + 16
    implicitHeight: iconSize + 16
    // The same hands as the rest: hover lifts a breath, press takes it back (Theme's tokens).
    scale: btn.pressed ? 0.9 : btn.hovered ? 1.08 : 1
    Behavior on scale { NumberAnimation { duration: Theme.ms; easing.type: Theme.curve } }
    Behavior on iconColor { ColorAnimation { duration: Theme.md; easing.type: Theme.curve } }
    Button {
        id: btn
        anchors.fill: parent
        padding: 0
        flat: !b.filled
        checked: b.active
        // A click takes no focus (the theme's focus mark stayed under it); Tab still does.
        focusPolicy: Qt.TabFocus
        contentItem: Item { Icon { anchors.centerIn: parent; name: b.icon; size: b.iconSize; color: b.iconColor } }
        onClicked: b.clicked()
        // Enter presses the button Tab reached (Space stays play/pause, Main.qml).
        Keys.onReturnPressed: b.clicked()
        Keys.onEnterPressed: b.clicked()
        ToolTip.visible: b.tip !== "" && hovered
        ToolTip.text: b.tip
        ToolTip.delay: 400
    }
}
