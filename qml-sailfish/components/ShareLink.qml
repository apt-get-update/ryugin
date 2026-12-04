import QtQuick 2.6
import Sailfish.Silica 1.0
import Sailfish.Share 1.0
import "../../qml" as R

// Sailfish's share sheet (messages, email, other apps) with a song's, an album's or a
// playlist's link (R.Api.share), as the browser shares a page. No link: a notice says why.
ShareAction {
    id: action

    function share(item) {
        R.Api.share(item, function (u, home) {
            if (!u) {
                Notices.show(R.Api.error || qsTrId("ryugin-la-no_link"))
                return
            }
            if (home)
                //% "This link opens on your home network only"
                Notices.show(qsTrId("ryugin-la-home_network_only"))
            action.title = qsTrId("ryugin-me-share")
            action.resources = [{ "type": "text/x-url", "linkTitle": item.name, "status": u }]
            action.mimeType = "text/x-url"
            action.trigger()
        })
    }
}
