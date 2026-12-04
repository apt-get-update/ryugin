import QtQuick
import QtQuick.Controls as C
import QtQuick.Controls

Flickable {
    id: page
    property string title: ""
    property bool searchable: false
    property alias searchHint: titleBox.hint
    readonly property string filter: titleBox.filter
    function startSearch() { titleBox.start(); }
    default property alias content: body.data
    property alias heading: heading.data // beside the title
    contentHeight: body.implicitHeight + 80
    clip: true
    boundsBehavior: Nav.phone ? Flickable.DragOverBounds : Flickable.StopAtBounds
    C.ScrollBar.vertical: Scroller {}

    Column {
        id: body
        x: 28
        y: 8
        width: page.width - 56
        spacing: 26
        Row {
            spacing: 6
            visible: page.title !== "" || back.visible || heading.children.length > 0 || titleBox.searching
            IconButton { id: back; visible: !Nav.phone && page.StackView.index > 0; icon: "chevron-left"; iconSize: 18; tip: /*% "Back (Alt+Left)" */ qsTrId("ryugin-la-back_alt_left"); anchors.verticalCenter: parent.verticalCenter; onClicked: Nav.back() }
            TitleSearch { id: titleBox; title: page.title; visible: page.title !== "" || searching; anchors.verticalCenter: parent.verticalCenter }
            Item { id: heading; width: childrenRect.width; height: childrenRect.height; anchors.verticalCenter: parent.verticalCenter }
        }
    }
}
