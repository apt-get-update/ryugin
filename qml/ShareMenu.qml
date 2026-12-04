pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import org.kde.purpose as Purpose

// KDE's share menu (Purpose: KDE Connect to the phone, email, the clipboard...) for a share
// link. Main.qml loads it only when Purpose is installed (an optional package); else Nav
// copies the link. A dialog of its own, as Settings: the compositor blurs behind it. Escape,
// or a click elsewhere, closes it (not while a share runs: its own steps may take focus).
Window {
    id: menu
    property string name
    property bool home: false // the link opens on a home network only
    property string problem: ""
    function offer(u, n, h) {
        name = n;
        home = h;
        problem = "";
        view.inputData = { "urls": [u], "title": n, "mimeType": "text/x-uri" };
        view.reset();
        show();
        raise();
        requestActivate();
    }
    title: qsTrId("ryugin-me-share")
    flags: Qt.Dialog
    readonly property int fit: content.implicitHeight + 32 // its rows: a fixed size, no resizing
    width: 400
    height: fit
    minimumWidth: 400
    maximumWidth: 400
    minimumHeight: fit
    maximumHeight: fit
    color: Theme.bg
    onActiveChanged: if (!active && visible && !view.running) close()
    Column {
        id: content
        x: 16
        y: 16
        width: parent.width - 32
        spacing: 10
        // The item, quiet: the actions are the point.
        Text { width: parent.width; bottomPadding: 6; text: menu.name; color: Theme.dim; font.pixelSize: 12; font.letterSpacing: 1.2; font.capitalization: Font.AllUppercase; elide: Text.ElideRight }
        Text { visible: menu.home; width: parent.width; text: qsTrId("ryugin-la-home_network_only"); color: Theme.gold; font.pixelSize: 12; wrapMode: Text.Wrap }
        Text { visible: menu.problem !== ""; width: parent.width; text: menu.problem; color: Theme.gold; font.pixelSize: 12; wrapMode: Text.Wrap }
        Purpose.AlternativesView {
            id: view
            width: parent.width
            pluginType: "ShareUrl"
            // Escape, from the row with the keys or from the view: the view keeps the focus.
            Keys.onShortcutOverride: function (e) { e.accepted = e.key === Qt.Key_Escape; }
            Keys.onEscapePressed: menu.close()
            // Rows as the sidebar's: left, a soft fill under the mouse, a line icon for the
            // plugins known (Lucide, monochrome), none for the others.
            delegate: Rectangle {
                id: row
                required property string display
                required property string pluginId
                required property int index
                readonly property bool hot: area.containsMouse || activeFocus
                readonly property string glyph: ({
                    clipboardplugin: "copy", emailplugin: "mail", kdeconnectsmsplugin: "message-square",
                    kdeconnectplugin: "smartphone", barcodeplugin: "qr-code", bluetoothplugin: "bluetooth",
                    telegramplugin: "send"
                })[pluginId] || ""
                width: ListView.view.width
                height: 32
                radius: 4
                color: Theme.lit(false, hot)
                Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: row.glyph; size: 16; color: row.hot ? Theme.text : Theme.dim; visible: row.glyph !== "" }
                Text { x: 36; width: parent.width - x - 10; anchors.verticalCenter: parent.verticalCenter; text: row.display; color: row.hot ? Theme.text : Theme.dim; font.pixelSize: 13; elide: Text.ElideRight }
                MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: view.createJob(row.index) }
                Keys.onReturnPressed: view.createJob(row.index)
                Keys.onEnterPressed: view.createJob(row.index)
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
