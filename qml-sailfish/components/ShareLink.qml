import QtQuick 2.6
import Sailfish.Share 1.0
import "../../qml" as R

// Sailfish's share sheet (messages, email, other apps) with a song's or an album's link,
// as the browser shares a page.
ShareAction {
    id: action

    // An album gives its number of songs (Api.share).
    function share(id, name, songs) {
        R.Api.share(id, function (u) {
            if (!u)
                return
            action.title = qsTrId("ryugin-me-share")
            action.resources = [{ "type": "text/x-url", "linkTitle": name, "status": u }]
            action.mimeType = "text/x-url"
            action.trigger()
        }, songs)
    }
}
