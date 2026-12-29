import QtQuick 2.0
import Sailfish.Silica 1.0
import Nemo.KeepAlive 1.2
import "../../qml" as R
import "../components"

Page {
    id: page

    // The screen stays on while one reads along.
    DisplayBlanking {
        objectName: "screenOn"
        preventBlanking: R.Player.playing && list.count > 0 && page.status === PageStatus.Active && Qt.application.active
    }

    LyricLines {
        id: list

        anchors.fill: parent
        running: page.status === PageStatus.Active

        // Named as Sailfish's pages are (it opens from Now playing's lyrics and pulley), the song under.
        header: PageHeader {
            //% "Lyrics"
            title: qsTrId("ryugin-he-lyrics")
            description: R.Player.current ? R.Player.current.title + "  ·  " + R.Player.current.artist : ""
        }

        ViewPlaceholder {
            enabled: list.count === 0
            //% "No lyrics"
            text: qsTrId("ryugin-la-no_lyrics")
        }

        VerticalScrollDecorator {}
    }
}
