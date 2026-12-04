import QtQuick 2.0
import "../../qml" as R

TracksPage {
    id: page

    property string name // playlistId: TracksPage's

    title: name
    //% "Empty playlist"
    empty: qsTrId("ryugin-la-empty_playlist")
    // Loaded again once changed (here or elsewhere); a failed load keeps what is shown.
    function load() {
        R.Api.getPlaylist(playlistId, function (list, e, owner) {
            if (!page)
                return // gone before Navidrome answered
            page.loaded = true
            if (e)
                return
            page.tracks = list
            page.editable = R.Api.mine(owner)
        })
    }

    Component.onCompleted: load()

    Connections {
        target: R.Api

        function onPlaylistsChanged() { page.load() }
    }
}
