import QtQuick
import QtTest
import Sailfish.Silica
import "../../qml" as R

// Against a Keel build, as tst_miniplayer.qml. Home's order: Rediscover never passes for the
// song playing (below the library, its title in the plain colour, never the album playing).
Item {
    id: root
    width: 540; height: 1200
    property var app: null
    property var page: null

    function labels(item, out) {
        if (!item || !item.visible)
            return out
        if (/^(Label|SectionHeader)/.test(String(item)) && item.text !== "")
            out.push(item)
        for (let i = 0; i < item.children.length; ++i)
            labels(item.children[i], out)
        return out
    }
    function find(id) {
        return labels(page, []).filter(function (l) { return l.text === id })[0]
    }
    function at(id) {
        let l = find(id)
        return l ? l.mapToItem(page, 0, 0) : null
    }
    function albums(n, from) {
        let out = []
        for (let i = 0; i < n; ++i)
            out.push({ id: from + i, title: from + " " + i, artist: "Artist", cover: "", year: 2019 })
        return out
    }

    TestCase {
        name: "Home"
        when: windowShown

        function init() {
            R.Api.settings.url = "http://127.0.0.1:9" // nothing answers: the lists are the test's
            R.Api.settings.user = "test"
            R.Api.settings.token = "test"
            R.Player.queue = []
            R.Player.index = -1
            let c = Qt.createComponent(Qt.resolvedUrl("../../qml-sailfish/ryugin.qml"))
            compare(c.status, Component.Ready, c.errorString())
            root.app = c.createObject(root, { width: root.width, height: root.height })
            tryVerify(function () { return root.app.pageStack.currentPage !== null })
            root.page = root.app.pageStack.currentPage
            wait(300) // the refused calls come back first
            root.page.recent = root.albums(5, "recent")
            root.page.newest = root.albums(6, "newest")
            root.page.pick = { id: "pick", title: "Picked", artist: "Artist", cover: "", year: 2019 }
        }
        function cleanup() {
            R.Player.queue = []
            R.Player.index = -1
            if (root.app)
                root.app.destroy()
            root.app = null
            root.page = null
            R.Api.settings.url = R.Api.settings.user = R.Api.settings.token = ""
            wait(0)
        }

        function test_portrait_order() {
            root.page.allowedOrientations = Orientation.Portrait
            tryVerify(function () { return root.page.isPortrait })
            let order = ["ryugin-he-resume", "ryugin-he-play", "ryugin-he-library", "ryugin-he-rediscover", "ryugin-he-new"]
            tryVerify(function () { return root.at("ryugin-he-new") !== null })
            for (let i = 1; i < order.length; ++i)
                tryVerify(function () { return root.at(order[i - 1]).y < root.at(order[i]).y }, 1000, order[i - 1] + " above " + order[i])
        }

        // Play | Library, Rediscover | New, Resume under them; no hole without Rediscover.
        function test_landscape_blocks() {
            root.page.allowedOrientations = Orientation.Landscape
            tryVerify(function () { return root.page.isLandscape && root.at("ryugin-he-new") !== null })
            wait(300)
            compare(root.at("ryugin-he-play").y, root.at("ryugin-he-library").y)
            compare(root.at("ryugin-he-rediscover").y, root.at("ryugin-he-new").y)
            verify(root.at("ryugin-he-play").y < root.at("ryugin-he-rediscover").y)
            verify(root.at("ryugin-he-new").y < root.at("ryugin-he-resume").y)
            let left = root.at("ryugin-he-rediscover").x
            verify(left < root.at("ryugin-he-new").x)
            root.page.pick = null
            tryVerify(function () { return root.at("ryugin-he-new").x === left }, 1000, "New takes its place")
        }

        // The highlight marks the song playing in the lists: not this title.
        function test_title_is_plain() {
            let title = root.find("Picked")
            verify(title !== undefined)
            compare(String(title.color), String(title.palette.primaryColor))
            verify(String(title.color) !== String(title.palette.highlightColor))
        }

        // A title on two lines stays between its header and the next one.
        function test_long_title_fits() {
            root.page.allowedOrientations = Orientation.Portrait
            let long = "A very long album title that needs two whole lines"
            root.page.pick = { id: "long", title: long, artist: "Artist", cover: "", year: 2019 }
            tryVerify(function () { return root.find(long) !== undefined })
            wait(300)
            let header = root.find("ryugin-he-rediscover")
            verify(root.at(long).y >= root.at("ryugin-he-rediscover").y + header.height - 1, "under its header")
            let play = root.find("ryugin-me-play_album")
            verify(play !== undefined)
            verify(root.at("ryugin-me-play_album").y + play.height <= root.at("ryugin-he-new").y + 1, "above the next one")
        }

        function test_playing_it_picks_another() {
            R.Api.known.nextPick = JSON.stringify({ id: "other", title: "Other", artist: "Artist", cover: "", year: 2020 })
            R.Player.queue = [{ id: "s", title: "Song", artist: "Artist", album: "Picked", albumId: "pick", cover: "", duration: 100, starred: false }]
            R.Player.index = 0
            tryVerify(function () { return root.page.pick && root.page.pick.id === "other" }, 2000, "another album")
            R.Api.known.nextPick = ""
        }
    }
}
