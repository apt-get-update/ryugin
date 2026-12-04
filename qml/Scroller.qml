import QtQuick
import QtQuick.Controls

// On a phone only while scrolling, as Sailfish does.
ScrollBar {
    objectName: "scrollbar"
    readonly property bool more: size < 1
    policy: !more ? ScrollBar.AlwaysOff : Nav.phone ? ScrollBar.AsNeeded : ScrollBar.AlwaysOn
}
