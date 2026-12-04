import QtQuick

// Drawn once in white and tinted by icon.frag: a new colour (a new song) never reloads it,
// so nothing blinks.
Item {
    id: icon
    property string name
    property color color: Theme.dim
    property int size: 20
    property bool thin: false // Lucide's drawn as Silica's (a thinner line, room around it), as on a phone
    readonly property int px: Math.round(size * (Screen.devicePixelRatio || 1))
    readonly property Image image: themed.status === Image.Ready ? themed : img
    width: size
    height: size
    // Keep the old picture while a new one loads: no blink (Qt 6.8+; Qt 6.7 skips it).
    Binding { target: img; property: "retainWhileLoading"; value: true; when: "retainWhileLoading" in img }
    // Go drew it at each size: nothing to draw or resize.
    Image {
        id: themed
        anchors.fill: parent
        visible: false
        smooth: true
        source: Icons.dir && Icons.have[Icons.theme[icon.name]] ? Icons.dir + Icons.theme[icon.name] + "@" + Math.max(10, Math.min(64, icon.px)) + ".png" : ""
    }
    Image {
        id: img
        anchors.fill: parent
        visible: false
        smooth: true // nearest sampling breaks strokes when the icon sits on a half pixel
        source: themed.status !== Image.Ready ? (icon.thin ? Icons.silica(icon.name, icon.px) : Icons.url(icon.name, icon.px)) : ""
    }
    ShaderEffect {
        anchors.fill: parent
        property var source: icon.image
        property color tint: icon.color
        fragmentShader: "icon.frag.qsb"
    }
}
