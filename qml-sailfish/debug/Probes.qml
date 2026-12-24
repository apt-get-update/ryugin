import QtQuick 6.4
import Sailfish.Silica 1.0

// Debug probes for tests/silica.sh, loaded by ryugin.qml only when asked; not in the
// package unless built with PROBES=1 (packaging/sailfish/ryugin.spec).
// SCROLL=1: the page's view, where it is each frame it moves (60 s), while someone scrolls
// it, and every page drawn (a page left drawn once the stack settles is a STRAY).
Item {
    id: probes

    property Item pageStack

    onPageStackChanged: {
        if (!pageStack)
            return
        if (typeof goScroll !== "undefined") // qmllint disable unqualified
            _scroll.start()
        if (typeof goPerf !== "undefined") // qmllint disable unqualified
            _perf.running = true
    }

    // tests/silica.sh, PERF=1: a page pushed and popped every 1.2 s for 20 s; the frames
    // that took long logged ("perf:"), then a sum. PERF=Page:fling: the page stays, its
    // list flung down and up every 1.2 s.
    FrameAnimation {
        id: _perf

        property int flung
        property int frames
        property int slow
        property real worst
        property real total

        onTriggered: {
            if (elapsedTime < 2) return
            if (elapsedTime > 22) {
                running = false
                console.log("perf: frames", frames, "slow(>20ms)", slow, "worst", Math.round(worst * 1000), "ms", "fps", Math.round(frames / total))
                return
            }
            frames++
            total += frameTime
            worst = Math.max(worst, frameTime)
            if (frameTime > 0.02) {
                slow++
                console.log("perf: slow", Math.round(frameTime * 1000), "ms at +" + Math.round((elapsedTime % 1.2) * 1000), "depth", pageStack.depth)
            }
            if (Math.floor((elapsedTime - frameTime) / 1.2) !== Math.floor(elapsedTime / 1.2)) {
                var page = goPerf.split(":")[0] // qmllint disable unqualified
                var view = pageStack.depth > 1 && goPerf.split(":")[1] === "fling" ? _scroll.find(pageStack.currentPage) : null // qmllint disable unqualified
                if (view) view.flick(0, (++flung % 2 ? -1 : 1) * 6000)
                else if (pageStack.depth > 1) pageStack.pop()
                else pageStack.animatorPush(Qt.resolvedUrl("../pages/" + (page === "1" ? "AlbumsPage" : page) + ".qml"))
            }
        }
    }
    Timer {
        id: _scroll

        property var view
        property var page
        property real last: -1e9
        property int ticks
        property string panes

        // Every page drawn (the stack's containers that are visible), as "name x,y op":
        // a page drawn while the stack has settled, other than the current one, is a STRAY
        // (two panes mixed together).
        function drawn() {
            var cur = pageStack._currentContainer
            var all = cur && cur.parent ? cur.parent.children : []
            var out = []
            for (var i = 0; i < all.length; i++) {
                var c = all[i]
                if (c.page === undefined || !c.visible || c.opacity === 0)
                    continue
                var stray = c !== cur && !pageStack.busy && !pageStack.dragInProgress
                out.push((stray ? "STRAY " : "") + (c.page ? c.page.objectName || String(c.source).split("/").pop() : "?")
                         + " " + Math.round(c.x) + "," + Math.round(c.y) + " " + c.opacity.toFixed(2))
            }
            return out.join(" | ")
        }

        function find(item) {
            for (var i = 0; item.children && i < item.children.length; i++) {
                var c = item.children[i]
                if (c.flick !== undefined && c.pullDownMenu !== undefined) {
                    return c
                }
                var f = find(c)
                if (f) {
                    return f
                }
            }
            return null
        }

        interval: 16
        repeat: true
        onTriggered: {
            if (++ticks > 3750) {
                stop()
            }
            var p = drawn()
            if (p !== panes) {
                panes = p
                var cur = pageStack._currentContainer
                var name = function (c) { return !c ? "-" : c.page ? c.page.objectName || String(c.source).split("/").pop() : "?" }
                console.log("panes:", Date.now() % 100000, "busy", pageStack.busy, "drag", pageStack.dragInProgress,
                            "dir", pageStack.dragDirection, "fwd", pageStack.forwardNavigation,
                            "att", name(cur && cur.attachedContainer), "pend", name(pageStack._pendingContainer),
                            "partner", name(cur && cur.transitionPartner), "|", p)
            }
            if (pageStack.currentPage && (page !== pageStack.currentPage || !view)) {
                page = pageStack.currentPage
                view = find(page)
                console.log("scroll: view", page.objectName, view, view ? view.contentHeight + " in " + view.height : "")
            }
            if (view && view.contentY + view.contentItem.opacity !== last) {
                last = view.contentY + view.contentItem.opacity
                var m = view.pullDownMenu
                console.log("scroll:", Date.now() % 100000, view.contentY.toFixed(1), view.originY.toFixed(1),
                            view.height, view.dragging, view.flicking, view.boundsBehavior,
                            view.contentItem.opacity.toFixed(2),
                            m ? [m._inactivePosition, m.active, m._activationInhibited, m._activationPermitted].join(" ") : "")
            }
        }
    }
}
