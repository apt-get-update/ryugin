import QtQuick
import QtTest
import Sailfish.Silica
import "../../qml" as R

// The lyrics page loads on Keel and lets the screen go off while the song is paused (that it stays
// on while one plays needs a player: seen on the phone).
Item {
    id: root
    width: 270; height: 480
    property alias pageStack: app.pageStack
    property alias __silica_applicationwindow_instance: app

    ApplicationWindow {
        id: app
        anchors.fill: parent
        initialPage: Qt.resolvedUrl("../../qml-sailfish/pages/LyricsPage.qml")
    }
    function screenOn(item) {
        for (let i = 0; i < item.data.length; ++i)
            if (item.data[i].objectName === "screenOn")
                return item.data[i]
        return null
    }

    TestCase {
        name: "Lyrics"
        when: windowShown

        function cleanup() { R.Player.lyrics = [] }

        function test_screen() {
            failOnWarning(/LyricsPage\.qml/)
            tryVerify(function () { return app.pageStack.currentPage !== null && app.pageStack.currentPage.status === PageStatus.Active })
            let on = root.screenOn(app.pageStack.currentPage)
            verify(on !== null)
            R.Player.lyrics = [{ time: 0, text: "One" }]
            compare(R.Player.playing, false)
            compare(on.preventBlanking, false, "paused: the screen may go off")
        }
    }
}
