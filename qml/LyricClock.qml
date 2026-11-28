import QtQuick

// The song's time at each frame (the player reports it only now and then), so sung words
// light up smoothly: sung() colours a line's words as far as they are sung.
Item {
    id: clock
    property bool running: true // on screen
    property real ms
    property double _stamp

    // A word goes from dim to lit over the time it is sung (StyledText: the line still
    // wraps and centres as one text).
    function sung(words, dim, lit) {
        return words.map(function (w) {
            const end = w.end > w.time ? w.end : w.time + 500;
            const f = Math.max(0, Math.min(1, (clock.ms - w.time) / (end - w.time)));
            const c = Qt.rgba(dim.r + (lit.r - dim.r) * f, dim.g + (lit.g - dim.g) * f, dim.b + (lit.b - dim.b) * f, dim.a + (lit.a - dim.a) * f);
            const text = w.text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
            return '<font color="' + c + '">' + text + "</font>";
        }).join("");
    }

    Connections {
        target: Player
        function onPositionChanged() { clock._stamp = Date.now(); clock.ms = Player.position; }
    }
    FrameAnimation {
        // Only for a line lit word by word: nothing else moves between positions.
        running: clock.running && Player.playing && Qt.application.active
                 && ((Player.lyrics[Player.lyricIndex] || {}).words || []).length > 0
        onTriggered: clock.ms = Player.position + Math.min(1000, Date.now() - clock._stamp)
    }
}
