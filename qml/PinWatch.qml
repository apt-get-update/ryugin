import QtQuick

// In a page showing pins (view): while it is in sight, Go is asked each second how far the
// pins downloading got (Api.pinWatch); out of sight, not at all.
QtObject {
    property Item view: null
    readonly property bool watching: view !== null && view.visible
    onWatchingChanged: Api.watchers += watching ? 1 : -1
    Component.onCompleted: if (watching) Api.watchers++
    Component.onDestruction: if (watching) Api.watchers--
}
