import QtQuick
import QtTest
import Sailfish.Silica
import "../../qml-sailfish/pages"

// Against a Keel build, as tst_miniplayer.qml. The About page loads clean, its icon with it.
Item {
    width: 540; height: 1200

    Component {
        id: about
        AboutPage { width: 540; height: 1200 }
    }

    TestCase {
        name: "About"
        when: windowShown

        function test_icon() {
            failOnWarning(/AboutPage\.qml/)
            var page = createTemporaryObject(about, parent)
            verify(page !== null)
            tryCompare(page.icon, "status", Image.Ready)
            verify(page.icon.width > 0)
        }
    }
}
