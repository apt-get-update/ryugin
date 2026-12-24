import QtQuick
import QtTest
import Sailfish.Silica
import "../../qml-sailfish/components"

// Against a Keel build, as tst_miniplayer.qml. The pin mark over a cover reads the Silica
// palette: a plain Item's `palette` is Qt Quick's, without Silica's colour names.
Item {
    width: 200; height: 200

    Component {
        id: mark
        KeptMark { anchors.fill: parent }
    }

    TestCase {
        name: "KeptMark"
        when: windowShown

        function test_no_warning() {
            failOnWarning(/KeptMark\.qml/)
            var m = createTemporaryObject(mark, parent, { itemId: "none" })
            verify(m !== null)
            wait(50)
        }
    }
}
