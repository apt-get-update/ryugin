pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

// The pages as KDE apps list their places. Folded to an icon rail, names show on hover.
Rectangle {
    id: side
    property var pages: []
    property string current: ""
    property bool searching: false
    signal selected(string key)
    readonly property bool wide: !Nav.layout.folded && !Nav.phone && (Window.width || 1280) >= 900
    property var counts: ({}) // page key -> its count, as Navidrome answers
    function load() {
        if (!Api.configured)
            return;
        const add = function (more) { if (side) side.counts = Object.assign({}, side.counts, more); }; // not closed meanwhile
        Api.counts(add);
        Api.albumList("starred", 500, 0, function (l) { add({ favorites: l.length }); });
    }
    Component.onCompleted: load()
    Connections {
        target: Api
        function onLibraryChanged() { side.load(); }
        function onPlaylistsChanged() { side.load(); }
        function onConfiguredChanged() { side.load(); }
    }
    width: !Nav.rail ? 0 : wide ? Nav.layout.sideWidth : 52 // a phone upright has tabs at the bottom instead
    visible: width > 0
    clip: true
    color: Theme.panel
    Behavior on width { enabled: !edge.pressed; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.border }

    component Entry: Rectangle {
        id: e
        property string icon
        property string label
        property string count: ""
        property bool active: false
        signal clicked()
        x: 6
        width: side.width - 12
        height: 30
        radius: 4
        color: Theme.lit(active, area.containsMouse)
        Icon {
            x: side.wide ? 8 : (parent.width - width) / 2
            anchors.verticalCenter: parent.verticalCenter
            name: e.icon
            size: 16
            color: e.active ? Theme.gold : Theme.dim
            visible: e.icon !== ""
        }
        Text {
            visible: side.wide
            x: 34
            width: parent.width - x - countText.width - 12
            anchors.verticalCenter: parent.verticalCenter
            text: e.label
            color: e.active ? Theme.text : Theme.dim
            font.pixelSize: 12
            elide: Text.ElideRight
        }
        Text {
            id: countText
            visible: side.wide && e.count !== ""
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: e.count
            color: Theme.faint
            font.pixelSize: 10
        }
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: e.clicked() }
        ToolTip.visible: !side.wide && area.containsMouse
        ToolTip.text: e.label
        ToolTip.delay: 300
    }
    component Section: Text {
        visible: side.wide
        x: 14
        height: visible ? 30 : 0
        verticalAlignment: Text.AlignBottom
        bottomPadding: 4
        color: Theme.faint
        font.pixelSize: 10
        font.letterSpacing: 1.2
        font.capitalization: Font.AllUppercase
    }

    Flickable {
        anchors.top: parent.top
        anchors.topMargin: 8
        anchors.bottom: footer.top
        width: parent.width
        clip: true
        contentHeight: places.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: places
            width: parent.width
            spacing: 2
            Entry { objectName: "sideSearch"; icon: "search"; label: /*% "Search" */ qsTrId("ryugin-he-search"); active: side.searching; onClicked: Nav.openSearch() }
            Section { text: /*% "Library" */ qsTrId("ryugin-la-library") }
            Repeater {
                model: side.pages.filter(function (p) { return !p.bottom; })
                delegate: Entry {
                    required property var modelData
                    icon: modelData.icon
                    label: modelData.label
                    count: side.counts[modelData.key] || ""
                    active: side.current === modelData.key
                    onClicked: side.selected(modelData.key)
                }
            }
        }
    }

    Column {
        id: footer
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 8
        width: parent.width
        spacing: 2
        Entry {
            objectName: "sideQueue"
            icon: "list-ordered"
            label: /*% "Queue" */ qsTrId("ryugin-me-queue")
            count: Player.queue.length || ""
            active: Nav.queue
            onClicked: Nav.queue = !Nav.queue
        }
        Repeater {
            model: side.pages.filter(function (p) { return p.bottom; })
            delegate: Entry {
                required property var modelData
                icon: modelData.icon
                label: modelData.label
                active: side.current === modelData.key
                onClicked: side.selected(modelData.key)
            }
        }
        Entry {
            visible: !Nav.phone
            objectName: "sidebarFold"
            icon: "panel-left"
            label: side.wide ? /*% "Fold sidebar" */ qsTrId("ryugin-la-fold_sidebar") : /*% "Unfold sidebar (F9)" */ qsTrId("ryugin-la-unfold_sidebar_f9")
            onClicked: Nav.layout.folded = !Nav.layout.folded
        }
    }

    // Its edge: drag to resize; narrower than 120 px, it folds to the rail.
    MouseArea {
        id: edge
        visible: !Nav.phone
        anchors.right: parent.right
        width: 6
        height: parent.height
        cursorShape: Qt.SizeHorCursor
        onPositionChanged: function (mouse) {
            const w = mapToItem(side, mouse.x, 0).x;
            Nav.layout.folded = w < 120;
            if (!Nav.layout.folded)
                Nav.layout.sideWidth = Math.max(160, Math.min(360, w));
        }
    }
}
