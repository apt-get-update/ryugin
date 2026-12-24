import QtQuick
import QtTest
import Sailfish.Silica
import "../../qml" as R

// Against a Keel build (Silica on Qt 6):
//   QT_QPA_PLATFORM=offscreen qmltestrunner -import <keel build>/qml -input tests/sailfish
// The mini player's glass and content take the song's palette from pageStack: in
// Silica only a Control passes its palette down, a plain SilicaItem does not.
Item {
    id: root
    width: 270; height: 480
    property var app: null

    function findType(item, re, out) {
        if (!item)
            return out
        if (re.test(String(item)))
            out.push(item)
        var kids = item.children || []
        for (var i = 0; i < kids.length; ++i)
            findType(kids[i], re, out)
        return out
    }

    TestCase {
        name: "MiniPlayer"
        when: windowShown

        function test_song_palette_reaches_the_bar() {
            R.Player.queue = [{ id: "s1", title: "Song", artist: "Artist", album: "A", albumId: "", cover: "", duration: 200, starred: false }]
            R.Player.index = 0
            R.Theme.seed = "#3070e0"
            var c = Qt.createComponent(Qt.resolvedUrl("../../qml-sailfish/ryugin.qml"))
            compare(c.status, Component.Ready, c.errorString())
            app = c.createObject(root, { width: root.width, height: root.height })
            verify(app !== null)
            var song = app.pageStack.palette
            tryVerify(function () { return R.Theme.k === 1 }, 3000, "the song palette is on")
            tryVerify(function () { return findType(app, /^PanelBackground/, []).length > 0 }, 3000, "the bar shows")
            var panels = findType(app, /^PanelBackground/, [])
            for (var i = 0; i < panels.length; ++i)
                compare(String(panels[i].palette.highlightBackgroundColor), String(song.highlightBackgroundColor),
                        "panel " + i + " takes the song's highlight background")
            var titles = findType(app, /^Label/, []).filter(function (l) { return l.text === "Song" })
            verify(titles.length > 0, "the mini title")
            compare(String(titles[0].palette.highlightColor), String(song.highlightColor), "the title takes the song's highlight")
            app.destroy()
        }
    }
}
