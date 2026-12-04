pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import org.kde.purpose as Purpose

// KDE's share menu (Purpose: KDE Connect to the phone, email, the clipboard...) for a share
// link. Main.qml loads it only when Purpose is installed (an optional package); else Nav
// copies the link.
Popup {
    id: menu
    property string name
    property bool home: false // the link opens on a home network only
    property string problem: ""
    function show(u, n, h) {
        name = n;
        home = h;
        problem = "";
        view.inputData = { "urls": [u], "title": n, "mimeType": "text/x-uri" };
        view.reset();
        open();
    }
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: 360
    modal: true
    padding: 16
    background: Rectangle { color: Theme.popup; radius: Theme.radius; border.color: Theme.border }
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.45) }
    contentItem: Column {
        spacing: 10
        Text { width: parent.width; text: menu.name; color: Theme.text; font.pixelSize: 15; elide: Text.ElideRight }
        Text { visible: menu.home; width: parent.width; text: qsTrId("ryugin-la-home_network_only"); color: Theme.gold; font.pixelSize: 12; wrapMode: Text.Wrap }
        Text { visible: menu.problem !== ""; width: parent.width; text: menu.problem; color: Theme.gold; font.pixelSize: 12; wrapMode: Text.Wrap }
        Purpose.AlternativesView {
            id: view
            width: parent.width
            pluginType: "ShareUrl"
            delegate: TextButton {
                required property string display
                required property int index
                width: ListView.view.width
                flat: true
                text: display
                onClicked: view.createJob(index)
            }
            onFinished: function (output, error, message) {
                if (error) {
                    menu.problem = message;
                    view.reset();
                } else {
                    menu.close();
                }
            }
        }
    }
}
