import QtQuick
import "../../qml"

// Points Api at the mock Navidrome (tests/mocknavidrome) and reads back its call log.
QtObject {
    readonly property string url: "http://127.0.0.1:4533"
    function connect() {
        Api.settings.url = url;
        Api.settings.user = "u";
        Api.settings.token = "t";
        Api.settings.salt = "s";
        Api.lrclibUrl = url + "/lrclib/";
        Api.mbUrl = url + "/mb/";
    }
    // The calls made since the last reset, e.g. ["scrobble?u=...&id=s0&submission=true"].
    function calls(reset) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", url + "/calls" + (reset ? "?reset=1" : ""), false);
        xhr.send();
        return JSON.parse(xhr.responseText) || [];
    }
    // Navidrome scans the library again (a new lastScan); running: a scan not ended yet.
    function scan(running) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", url + "/scan" + (running ? "?running=1" : ""), false);
        xhr.send();
    }
    // Go's relay says the network is mobile data (on), or not.
    function meter(on) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", url + "/meter" + (on ? "?on=1" : ""), false);
        xhr.send();
    }
    // Navidrome's play queue: cleared, and the OpenSubsonic extensions off (e.g. "formPost,indexBasedQueue"; "": all on).
    function resetQueue(off) {
        for (const path of ["/queue", "/features?off=" + (off || "")]) {
            const xhr = new XMLHttpRequest();
            xhr.open("GET", url + path, false);
            xhr.send();
        }
        Api.extensions = null; // asked again
    }
    // Another device (client) saves its queue: ids, the song at index, position in ms.
    function saveQueueAs(client, ids, index, position) {
        const xhr = new XMLHttpRequest();
        xhr.open("POST", url + "/rest/savePlayQueueByIndex", false);
        xhr.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");
        xhr.send("u=u&t=t&s=s&v=1.16.1&f=json&c=" + encodeURIComponent(client) + "&currentIndex=" + index + "&position=" + position
                 + ids.map(function (id) { return "&id=" + id; }).join(""));
    }
    function called(method, part) {
        return calls(false).some(function (c) { return c.startsWith(method + "?") && (!part || c.indexOf(part) >= 0); });
    }
}
