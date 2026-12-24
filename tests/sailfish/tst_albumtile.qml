import QtQuick
import QtTest
import Sailfish.Silica
import "../../qml-sailfish/components"

// Against a Keel build, as tst_miniplayer.qml. An album's tile and shelf ask Silica's
// public API about their menu (menuOpen, closeMenu(), the menu's parent), not
// ContextMenu's or GridItem's insides.
Item {
    id: root
    width: 300; height: 600

    Component {
        id: tile
        AlbumTile {
            width: 200
            opens: false
            album: ({ id: "al-1", cover: "", title: "A", artist: "B" })
        }
    }
    Component {
        id: page
        SilicaFlickable {
            property alias shelf: shelf
            anchors.fill: parent
            contentHeight: column.height
            Column {
                id: column
                width: parent.width
                Shelf {
                    id: shelf
                    albums: [{ id: "al-1", cover: "", title: "A", artist: "B" }]
                }
            }
        }
    }
    SignalSpy { id: tapped; signalName: "tapped" }
    SignalSpy { id: closing; signalName: "closeMenu" }

    TestCase {
        name: "AlbumTile"
        when: windowShown

        function test_tap_closes_an_open_menu() {
            failOnWarning(/AlbumTile\.qml|Shelf\.qml/)
            const t = createTemporaryObject(tile, root)
            verify(t !== null)
            tapped.target = t
            closing.target = t
            tapped.clear()
            closing.clear()
            t.menuOpen = true
            mouseClick(t)
            compare(closing.count, 1, "the menu closes")
            compare(tapped.count, 0, "nothing else")
            t.menuOpen = false
            mouseClick(t)
            compare(closing.count, 1)
            compare(tapped.count, 1, "a tap without a menu")
        }

        function test_shelf_finds_its_page() {
            failOnWarning(/Shelf\.qml/)
            const f = createTemporaryObject(page, root)
            verify(f !== null)
            compare(f.shelf._pageFlickable(), f, "the page's flickable, not its own list")
            verify(!f.shelf._menuShown)
        }
    }
}
