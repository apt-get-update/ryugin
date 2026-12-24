pragma Singleton
import QtQuick
import QtCore

// Every colour comes from one tone: the playing cover's dominant colour (like SPlayer's
// "follow cover colour"), or warm gold when the cover is grey; or, when following the
// cover is off, from the desktop's palette.
QtObject {
    id: theme
    // Typed (an inline component), so qmllint knows its properties.
    component Prefs: Settings {
        category: "theme"
        property bool followCover: true
        property color lastTone: "#e2b55e" // the last cover's colour: the next start opens in it
    }
    readonly property Prefs settings: Prefs {}
    property color seed: settings.lastTone
    onSeedChanged: settings.lastTone = seed
    property string flow: "" // the moving backdrop: the cover's 32x32 AMLL texture (a PNG from Go)
    property string wash: "" // the still backdrop: the cover blurred for the window (a PNG from Go)
    property string coverFile: "" // the cover as the relay's cached file (Go): Sailfish's wallpaper
    readonly property color fallback: "#e2b55e"
    // The album colour, held while following it is off: the switch then fades to the
    // desktop's colours alone, not through a hue walk to gold as well.
    readonly property color tone: seed.hslSaturation >= 0.12 ? seed : fallback
    // A new tone fades over 800 ms from where the colour is (fh, fs) to the tone (th, ts),
    // never through an RGB mix: that passes by grey, whose hue is red, and the UI blinked.
    // A near hue walks the short way round; a far one (over 120°) would show the rainbow
    // between, so the colour fades out to ink, turns there unseen, and fades back in.
    property real fh: fallback.hslHue
    property real fs: fallback.hslSaturation
    property real th: fh
    property real ts: fs
    property real t: 1
    readonly property NumberAnimation fade: NumberAnimation { target: theme; property: "t"; from: 0; to: 1; duration: 800 }
    property bool ready: false
    Component.onCompleted: ready = true
    onToneChanged: {
        if (!ready) { // the saved colour at start: shown at once, no fade from gold
            fh = th = tone.hslHue >= 0 ? tone.hslHue : fh;
            fs = ts = Math.max(0, tone.hslSaturation);
            return;
        }
        fh = h;
        fs = s;
        th = tone.hslHue >= 0 ? tone.hslHue : h;
        ts = Math.max(0, tone.hslSaturation);
        fade.restart();
    }
    function ease(x) { return x * x * (3 - 2 * x); }
    // Motion: one source for timing, like the colours. ms: press feedback, md: hover and
    // colour, xl: entrances; QT_NO_ANIMATION (or a compositor's reduce-motion) kills them all.
    readonly property int ms: 150
    readonly property int md: 260
    readonly property int xl: 520
    readonly property int curve: Easing.OutCubic
    readonly property real dh: {
        const d = th - fh;
        return d > 0.5 ? d - 1 : d < -0.5 ? d + 1 : d;
    }
    readonly property bool far: Math.abs(dh) > 1 / 3
    readonly property real h: {
        const v = far ? (t < 0.5 ? fh : th) : fh + dh * ease(t);
        return v - Math.floor(v);
    }
    readonly property real s: fs + (ts - fs) * ease(t)
    readonly property real ink: far ? ease(Math.abs(1 - 2 * t)) : 1 // 0: grey, the turn
    readonly property real ss: Math.min(s, 0.45)
    function c(sat, light, alpha) { return Qt.hsla(h, sat * ink, light, alpha === undefined ? 1 : alpha); }

    // Follow album colours off: the desktop's own colours (qt6ct, KDE: the system palette).
    // A switch fades over 800 ms, like a new song's tone.
    readonly property SystemPalette sys: SystemPalette {}
    property real k: settings.followCover ? 1 : 0 // 0: system, 1: cover
    Behavior on k { NumberAnimation { duration: 800; easing.type: Easing.InOutQuad } }
    function mix(a, b, t) { return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t); }
    function pick(system, cover) { return mix(system, cover, k); }
    function alpha(col, a) { return Qt.rgba(col.r, col.g, col.b, a); }
    function lit(on, hover) { return alpha(text, on ? 0.11 : hover ? 0.05 : 0); }
    // See-through like the desktop's other apps (Kvantum's reduce_window_opacity=30), so
    // the compositor's blur shows behind the window, in both modes; panels and cards lie
    // over it, half see-through.
    readonly property real glass: 0.7

    // Lightness ladder measured on SPlayer-Next's screen (page, panels, buttons, text).
    readonly property color bg: alpha(pick(sys.window, c(ss * 0.72, 0.18)), glass)
    readonly property color popup: alpha(pick(sys.window, c(ss * 0.72, 0.18)), 0.8) // over the blurred page
    readonly property color panel: alpha(pick(sys.base, c(ss * 0.9, 0.145)), 0.5)
    readonly property color card: alpha(pick(sys.button, c(ss * 0.6, 0.22)), 0.5)
    readonly property color cardHover: alpha(pick(Qt.lighter(sys.button, 1.2), c(ss * 0.55, 0.26)), 0.6)
    readonly property color bright: alpha(pick(Qt.lighter(sys.button, 1.4), c(ss * 0.55, 0.29)), 0.7)
    readonly property color field: alpha(pick(sys.base, c(ss * 0.65, 0.2)), 0.5)
    readonly property color border: alpha(pick(Qt.lighter(sys.button, 1.15), c(ss * 0.58, 0.23)), 0.6)
    readonly property color track: alpha(pick(sys.windowText, c(0.4, 0.85, 0.12)), 0.12)
    readonly property color text: pick(sys.windowText, c(0.55, 0.88))
    readonly property color dim: pick(mix(sys.windowText, sys.window, 0.3), c(0.17, 0.665))
    readonly property color faint: pick(mix(sys.windowText, sys.window, 0.5), c(0.13, 0.52))
    readonly property color gold: pick(sys.highlight, c(0.6, 0.8))
    readonly property color goldSoft: alpha(pick(sys.highlight, c(0.6, 0.8, 0.13)), 0.13)
    readonly property color goldInk: pick(sys.highlightedText, c(0.4, 0.12))
    readonly property int radius: 4 // as the desktop's (Breeze, Kvantum)
    readonly property int radiusXl: 6

    function size(bytes) {
        return bytes < 1 << 30 ? /*% "%1 MB" */ qsTrId("ryugin-la-mb").arg(Math.round(bytes / (1 << 20))) : /*% "%1 GB" */ qsTrId("ryugin-la-gb").arg((bytes / (1 << 30)).toFixed(1));
    }
    function time(seconds) {
        const t = Math.max(0, Math.floor(seconds));
        const hh = Math.floor(t / 3600), m = Math.floor(t % 3600 / 60), r = t % 60;
        return (hh ? hh + ":" + String(m).padStart(2, "0") : m) + ":" + String(r).padStart(2, "0");
    }
}
