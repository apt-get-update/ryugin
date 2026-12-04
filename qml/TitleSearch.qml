import QtQuick

Item {
    id: t
    property string title
    property string hint: title
    property int size: 28
    property bool searching: false
    readonly property string filter: searching ? field.text.trim() : ""
    function start() {
        searching = true;
        field.forceActiveFocus();
        field.selectAll();
    }
    function stop() {
        searching = false;
        field.text = "";
    }
    implicitWidth: searching ? field.width + close.width + 6 : label.implicitWidth
    implicitHeight: Math.max(label.implicitHeight, field.implicitHeight)
    Text {
        id: label
        visible: !t.searching
        anchors.verticalCenter: parent.verticalCenter
        text: t.title
        color: Theme.text
        font.pixelSize: t.size
        font.weight: Font.Bold
    }
    Field {
        id: field
        objectName: "titleSearch"
        visible: t.searching
        width: 360
        anchors.verticalCenter: parent.verticalCenter
        icon: "search"
        placeholderText: t.hint
        // Escape leaves the search (before the window's Escape, which goes back).
        Keys.onShortcutOverride: function (e) { e.accepted = e.key === Qt.Key_Escape; }
        Keys.onEscapePressed: t.stop()
    }
    IconButton {
        id: close
        visible: t.searching
        x: field.width + 6
        anchors.verticalCenter: parent.verticalCenter
        icon: "x"
        iconSize: 16
        onClicked: t.stop()
    }
}
