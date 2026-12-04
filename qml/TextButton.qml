import QtQuick
import QtQuick.Controls

Item {
    id: b
    property string text
    property string icon: ""
    property bool primary: false
    property bool flat: false
    signal clicked()
    implicitWidth: btn.implicitWidth
    implicitHeight: btn.implicitHeight
    Button {
        id: btn
        anchors.fill: parent
        text: b.text
        highlighted: b.primary
        flat: b.flat
        focusPolicy: Qt.TabFocus // a click takes no focus: no theme focus mark left on it
        icon.name: Icons.theme[b.icon] || ""
        // Not in the theme: Lucide's, as Go wrote it in the buttons' text colour (KDE's style
        // draws a file as it is; a data: URL, only other styles), else in the text colour here.
        icon.source: Icons.theme[b.icon] || b.icon === "" ? "" : Icons.dir ? Icons.dir + "lucide-" + b.icon + ".svg" : Icons.url(b.icon, 16)
        icon.color: Icons.theme[b.icon] || Icons.dir ? "transparent" : palette.buttonText
        onClicked: b.clicked()
        // Enter presses the button Tab reached (Space stays play/pause, Main.qml).
        Keys.onReturnPressed: b.clicked()
        Keys.onEnterPressed: b.clicked()
    }
}
