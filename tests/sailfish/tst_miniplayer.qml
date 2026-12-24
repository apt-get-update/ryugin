import QtQuick
import QtTest
import Sailfish.Silica
import Sailfish.Silica.Background
import "../../qml" as R

// Against a Keel build (Silica on Qt 6):
//   QT_QPA_PLATFORM=offscreen qmltestrunner -import <keel build>/qml -input tests/sailfish
// The mini player's glass and content take the song's palette from pageStack: in
// Silica only a Control passes its palette down, a plain SilicaItem does not. The glass
// and the song's wallpaper are Silica's public parts only (no MultiEffect, no Keel file).
Item {
    id: root
    width: 270; height: 480
    property var app: null

    function findType(item, re, out) {
        if (!item)
            return out
        if (re.test(String(item)))
            out.push(item)
        let kids = item.children || []
        for (let i = 0; i < kids.length; ++i)
            findType(kids[i], re, out)
        return out
    }
    function findName(item, name) {
        if (!item)
            return null
        if (item.objectName === name)
            return item
        let kids = item.children || []
        for (let i = 0; i < kids.length; ++i) {
            let found = findName(kids[i], name)
            if (found)
                return found
        }
        return null
    }
    // Every item of the app's, without Keel's own desktop stand-in for Lipstick's
    // wallpaper (keelAppWallpaper's parent: Keel's files, never on the phone).
    function appItems(item, skip, out) {
        if (!item || item === skip)
            return out
        out.push(item)
        let kids = item.children || []
        for (let i = 0; i < kids.length; ++i)
            appItems(kids[i], skip, out)
        return out
    }

    TestCase {
        name: "MiniPlayer"
        when: windowShown

        function init() {
            R.Player.queue = [{ id: "s1", title: "Song", artist: "Artist", album: "A", albumId: "", cover: "", duration: 200, starred: false }]
            R.Player.index = 0
            R.Theme.seed = "#3070e0"
            R.Theme.settings.followCover = true
            R.Theme.coverFile = ""
            let c = Qt.createComponent(Qt.resolvedUrl("../../qml-sailfish/ryugin.qml"))
            compare(c.status, Component.Ready, c.errorString())
            root.app = c.createObject(root, { width: root.width, height: root.height })
            verify(root.app !== null)
            tryVerify(function () { return R.Theme.k === 1 }, 3000, "the song palette is on")
            tryVerify(function () { return root.findType(root.app, /^PanelBackground/, []).length > 0 }, 3000, "the bar shows")
        }
        function cleanup() {
            R.Theme.settings.followCover = true
            R.Theme.coverFile = ""
            if (root.app)
                root.app.destroy()
            root.app = null
            wait(0)
        }

        function test_song_palette_reaches_the_bar() {
            let song = root.app.pageStack.palette
            let panels = root.findType(root.app, /^PanelBackground/, [])
            for (let i = 0; i < panels.length; ++i)
                compare(String(panels[i].palette.highlightBackgroundColor), String(song.highlightBackgroundColor),
                        "panel " + i + " takes the song's highlight background")
            let titles = root.findType(root.app, /^Label/, []).filter(function (l) { return l.text === "Song" })
            verify(titles.length > 0, "the mini title")
            compare(String(titles[0].palette.highlightColor), String(song.highlightColor), "the title takes the song's highlight")
        }

        // Silica's pipeline: a live capture of the pages under the bar, Silica's glass
        // filter for the scheme, the theme's pattern tile; the bar out of what it captures.
        function test_glass_is_silica_public_api() {
            let glass = root.findName(root.app, "miniGlass")
            verify(glass !== null, "the glass's FilteredImage")
            let under = glass.sourceItem
            verify(/^QQuickShaderEffectSource/.test(String(under)), "over a ShaderEffectSource: " + under)
            compare(under.sourceItem, root.app.contentItem, "it captures the window's pages")
            verify(under.live, "live while the bar is open")
            verify(under.visible && under.width === 0 && under.height === 0,
                   "drawn but zero-sized, as Fuyō's glass (a visible: false capture stays empty on the phone)")
            verify(under.sourceRect.width > 0 && under.sourceRect.height > 0, "cropped to the bar: " + under.sourceRect)
            let light = Theme.colorScheme === Theme.DarkOnLight
            compare(glass.filters.length, 1)
            verify(glass.filters[0] === (light ? Filters.glassBlurLight : Filters.glassBlurDark),
                   "the glass filter for the scheme (" + (light ? "light" : "dark") + ")")
            let p = glass
            while (p && p !== root.app.contentItem)
                p = p.parent
            verify(p === null, "the bar is out of the pages it captures")
            let grain = root.findType(root.app, /^QQuickImage/, []).filter(function (i) { return String(i.source) === "image://theme/graphic-shader-texture" })
            verify(grain.length > 0, "the theme's pattern tile")
            compare(grain[0].opacity, 0.1)
        }

        // The glass draws the page under it, blurred: its other layers hidden, an opaque
        // black under it (the page cannot show through the bar), a white page makes the
        // glass light, and none without the FilteredImage. A GPU path: xvfb-run with
        // QT_QPA_PLATFORM=xcb; skipped on the software scene graph.
        function test_glass_shows_the_page_under_it() {
            if (GraphicsInfo.api !== GraphicsInfo.OpenGL && GraphicsInfo.api !== GraphicsInfo.Vulkan)
                skip("no GPU scene graph: " + GraphicsInfo.api)
            let glass = root.findName(root.app, "miniGlass")
            let bar = glass.parent
            tryVerify(function () { return bar.mapToItem(root.app, 0, bar.height).y <= root.app.height + 0.5 }, 3000, "the bar opened")
            for (let i = 0; i < bar.children.length; ++i)
                if (bar.children[i] !== glass && bar.children[i] !== glass.sourceItem)
                    bar.children[i].visible = false
            let black = Qt.createQmlObject("import QtQuick; Rectangle { color: 'black'; z: -1; anchors.fill: parent }", bar)
            let page = root.app.pageStack.currentPage
            let white = Qt.createQmlObject("import QtQuick; Rectangle { color: 'white'; z: 1000; anchors.fill: parent }", page)
            let at = bar.mapToItem(root.app, Theme.paddingSmall, bar.height / 2) // over the empty cover
            function level() {
                let img = grabImage(root.app)
                let c = img.pixel(Math.round(at.x), Math.round(at.y))
                verify(c !== undefined, "a pixel at " + at.x + "," + at.y + " of " + img.width + "x" + img.height)
                return c.r + c.g + c.b
            }
            tryVerify(function () { return level() > 1.5 }, 3000, "the page's white through the glass: " + level())
            glass.visible = false
            tryVerify(function () { return level() < 0.1 }, 3000, "black without the glass: " + level())
            white.destroy()
            black.destroy()
        }

        // The song's cover is Lipstick's wallpaper, in another window: the pages are clear,
        // so the bar draws the same picture under its glass, lined up with the screen's
        // square, and the page under the bar never shows through (the phone's sharp bar).
        function test_cover_under_the_glass() {
            let wall = root.findName(root.app, "miniWall")
            verify(wall !== null, "the cover's base")
            verify(!wall.visible, "none without a cover")
            R.Theme.coverFile = Qt.resolvedUrl("../../art/icon.png")
            tryVerify(function () { return wall.visible }, 2000, "the cover under the glass")
            let img = wall.children[0]
            verify(/^FilteredImage/.test(String(img)), "a FilteredImage: " + img)
            compare(String(img.source), "image://silica-square/" + encodeURIComponent(String(root.app.background.image)))
            let light = Theme.colorScheme === Theme.DarkOnLight
            verify(img.filters[0] === (light ? Filters.glassBlurLight : Filters.glassBlurDark), "Silica's glass filter")
            compare(wall.width, Screen.height, "the screen's square")
            let top = wall.mapToItem(root.app.contentItem, 0, 0)
            fuzzyCompare(top.x, (root.app.contentItem.width - Screen.height) / 2, 0.5, "centred on the screen")
            fuzzyCompare(top.y, 0, 0.5, "from the screen's top")
            if (GraphicsInfo.api !== GraphicsInfo.OpenGL && GraphicsInfo.api !== GraphicsInfo.Vulkan)
                return
            let glass = root.findName(root.app, "miniGlass")
            let bar = glass.parent
            tryVerify(function () { return bar.mapToItem(root.app, 0, bar.height).y <= root.app.height + 0.5 }, 3000, "the bar opened")
            // A page the glass's own tone never has: white under the dark glass, black under the light.
            let white = Qt.createQmlObject("import QtQuick; Rectangle { color: '" + (light ? "black" : "white") + "'; z: 1000; anchors.fill: parent }", root.app.pageStack.currentPage)
            let at = bar.mapToItem(root.app, bar.width / 2, bar.height / 2)
            tryVerify(function () {
                let c = grabImage(root.app).pixel(Math.round(at.x), Math.round(at.y))
                return c !== undefined && (light ? c.r + c.g + c.b > 0.6 : c.r + c.g + c.b < 2.4)
            }, 3000, "the page does not show through the bar")
            white.destroy()
        }

        // Landscape: the capture is in the screen's frame (a tall strip beside the turned
        // bar); the filtered picture turns with it, never stretched across the bar.
        function test_glass_turns_in_landscape() {
            let page = root.app.pageStack.currentPage
            page.allowedOrientations = Orientation.Landscape
            let glass = root.findName(root.app, "miniGlass")
            let under = glass.sourceItem
            tryVerify(function () { return under.turned }, 3000, "the bar turned: rotation " + under.rotation)
            compare(glass.rotation, under.rotation, "the picture turns as the capture")
            let r = under.sourceRect
            verify(r.height > r.width, "the capture is a strip in the screen's frame: " + r)
            verify(glass.height > glass.width, "drawn as that strip, turned: " + glass.width + "x" + glass.height)
            let box = glass.mapToItem(glass.parent, 0, 0, glass.width, glass.height)
            fuzzyCompare(box.width, glass.parent.width, 1, "turned, it spans the bar")
            page.allowedOrientations = Orientation.Portrait
        }
        // Nothing hand-made from Keel's insides: no MultiEffect, no Backdrop, no Keel file.
        function test_no_keel_internals() {
            let keelWallpaper = root.findName(root.app, "keelAppWallpaper")
            verify(keelWallpaper !== null, "Keel's desktop wallpaper (skipped: Keel's own)")
            let items = root.appItems(root.app, keelWallpaper.parent, [])
            verify(items.length > 50, "walked the app: " + items.length)
            for (let i = 0; i < items.length; ++i) {
                let it = items[i]
                verify(!/MultiEffect|Backdrop/.test(String(it)), "hand-made glass: " + it)
                if (it.source !== undefined)
                    verify(String(it.source).indexOf("qrc:/qt/qml/Sailfish") !== 0, "Keel's file: " + it.source)
            }
        }

        // The song's cover is Silica's root.app wallpaper while the root.app follows its colours.
        function test_wallpaper_follows_the_song() {
            let one = Qt.resolvedUrl("../../art/icon.png")
            let two = Qt.resolvedUrl("../../qml/icon.png")
            verify(String(one).indexOf("file:") === 0, "a file URL: " + one)
            compare(String(root.app.background.image), "", "no cover file yet: the ambience")
            R.Theme.coverFile = one
            compare(String(root.app.background.image), String(one), "the song's cover")
            R.Theme.coverFile = two
            compare(String(root.app.background.image), String(two), "the next song's")
            compare(root.app.background.filter, "glassBlur", "Silica's default filter, untouched")
            tryVerify(function () { return root.findName(root.app, "keelAppWallpaper").item !== null }, 3000, "drawn")
            R.Theme.settings.followCover = false
            compare(String(root.app.background.image), "", "song colours off: the ambience")
            R.Theme.settings.followCover = true
            compare(String(root.app.background.image), String(two), "on again")
            R.Player.queue = []
            R.Player.index = -1
            compare(String(root.app.background.image), "", "no song: the ambience")
        }

        // A song without a cover: Go is not asked, the last song's cover goes.
        function test_wallpaper_coverless_song() {
            R.Theme.coverFile = Qt.resolvedUrl("../../art/icon.png")
            verify(String(root.app.background.image) !== "")
            R.Player.queue = [{ id: "s2", title: "Bare", artist: "", album: "", albumId: "", cover: "", duration: 100, starred: false }]
            R.Player.index = 0
            R.Player.lookCover()
            compare(String(root.app.background.image), "")
        }
    }
}
