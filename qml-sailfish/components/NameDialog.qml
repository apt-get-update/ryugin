import QtQuick 2.0
import Sailfish.Silica 1.0

// A playlist's name: a new playlist's, or a new name (text: the old one).
Dialog {
    id: dialog

    property alias text: name.text
    signal named(string name)

    canAccept: name.text.trim() !== ""
    onAccepted: named(name.text.trim())
    // The field and the keyboard ready to type in (Keel's field alone opens no keyboard), as
    // on the Search page.
    onStatusChanged: {
        if (status === PageStatus.Active) {
            name.forceActiveFocus()
            Qt.inputMethod.show()
        }
    }

    Column {
        width: parent.width

        DialogHeader {
            //% "Save"
            acceptText: qsTrId("ryugin-bt-save")
        }
        TextField {
            id: name

            width: parent.width
            //% "Playlist's name"
            label: qsTrId("ryugin-la-playlist_s_name")
            placeholderText: label
            EnterKey.enabled: text.trim() !== ""
            EnterKey.iconSource: "image://theme/icon-m-enter-accept"
            EnterKey.onClicked: dialog.accept()
        }
    }
}
