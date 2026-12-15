pragma ComponentBehavior: Bound
import QtQuick

// Nothing twice on the screen, never the album playing (the bar shows it).
Page {
    id: home
    objectName: "home"
    property var recent: []
    property var newest: []
    property bool allNew: false // "and n more" clicked: the whole list
    readonly property var pick: Nav.homePick // one a session: kept when Home comes back, changed by its button

    function load() {
        Api.albumList("recent", 20, 0, function (l) { if (home) home.recent = l; });
        Api.albumList("newest", 20, 0, function (l) { if (home) home.newest = l; });
        if (!pick)
            reroll();
    }
    function reroll() {
        Api.randomAlbum(function (a) { Nav.homePick = a; });
    }
    Component.onCompleted: load()
    Connections {
        target: Player
        // Scrobbles change "recently played": refresh after a track starts.
        function onIndexChanged() { refresh.restart(); }
    }
    Timer { id: refresh; interval: 4000; onTriggered: home.load() }
    Connections {
        target: Api
        function onLibraryChanged() { home.load(); }
        function onOnlineChanged() { if (Api.online) home.load(); }
    }
    // Offline (started with the session, before the network): try again until Navidrome answers.
    Timer { interval: 5000; repeat: true; running: !Api.online; onTriggered: home.load() }

    // One entry per album, in this order: the one playing (never shown), the pick, the
    // albums of the songs played lately, then the recent ones, then the new.
    readonly property var rows: {
        const seen = {};
        const take = function (l) { return l.filter(function (a) { const ok = a.id && !seen[a.id]; seen[a.id] = true; return ok; }); };
        if (Player.current)
            take([{ id: Player.current.albumId }]);
        take(pick ? [pick] : []);
        const played = Player.history.map(function (s) { return { id: s.albumId, title: s.album, artist: s.artist, cover: s.cover }; });
        return { resume: take(played.concat(recent)).slice(0, 5), news: take(newest) };
    }

    component Heading: Text { color: Theme.dim; font.pixelSize: 12; font.letterSpacing: 3; font.capitalization: Font.AllUppercase }
    component Part: Icon { anchors.fill: parent; size: 26; thin: true }
    // Coup de foudre's burst: a small heart flies from (sx, sy) to (ex, ey) (Lucide units u,
    // its centre), fading as it goes.
    component Spark: Part {
        id: spark
        property real u
        property real sx
        property real sy
        property real ex
        property real ey
        property real t: 0 // 0 at the strike, 1 out
        name: "heart-top"
        opacity: t > 0 && t < 1 ? (1 - t) * (1 - t) : 0
        transform: [
            Scale { origin.x: 22.6 * spark.u; origin.y: 6.8 * spark.u; xScale: 0.6 + 0.2 * spark.t; yScale: xScale },
            Translate { x: (spark.sx + (spark.ex - spark.sx) * spark.t - 20.1) * spark.u; y: (spark.sy + (spark.ey - spark.sy) * spark.t - 4) * spark.u }
        ]
    }

    // Drawn as on a phone (larger, a thinner line); on hover its parts move as the thing would.
    component Glyph: Item {
        id: g
        property string kind
        property color color
        property bool on
        // Lucide's unit u at pixels, in Silica's box (-2.5 to 26.5): a part's pivot.
        function at(u) { return (u + 2.5) * width / 29; }
        width: 26
        height: 26

        // A throw: two dice jump, each turning a quarter the same way; the face changes once,
        // hidden in the turn at the top, and they land softly on it (kept until the next throw).
        Item {
            id: dice
            anchors.fill: parent
            visible: g.kind === "dices"
            opacity: 0
            Behavior on opacity { NumberAnimation { duration: Theme.md; easing.type: Theme.curve } }
            property int face: 2 // the lower die's, 1 to 6
            property int upperFace: 3
            property real leftTo: 0
            property real rightTo: 0
            readonly property real u: g.width / 29
            Part { color: g.color; name: "die-" + dice.face; transform: [Rotation { id: leftTurn; origin.x: g.at(6.25); origin.y: g.at(14.75) }, Translate { id: leftHop }] }
            Part { color: g.color; name: "die-" + dice.upperFace; transform: [Rotation { id: rightTurn; origin.x: g.at(6.25); origin.y: g.at(14.75) }, Translate { x: 11 * dice.u; y: -5.5 * dice.u }, Translate { id: rightHop }] }
            SequentialAnimation {
                id: roll
                ParallelAnimation {
                    SequentialAnimation {
                        ParallelAnimation {
                            NumberAnimation { target: leftHop; property: "y"; to: -6 * dice.u; duration: Theme.md; easing.type: Theme.curve }
                            NumberAnimation { target: leftTurn; property: "angle"; to: dice.leftTo; duration: Theme.md; easing.type: Theme.curve }
                            SequentialAnimation {
                                PauseAnimation { duration: Theme.ms }
                                ScriptAction { script: dice.face = 1 + Math.floor(Math.random() * 6) }
                            }
                        }
                        NumberAnimation { target: leftHop; property: "y"; to: 0; duration: Theme.xl; easing.type: Easing.OutBack; easing.overshoot: 1.2 }
                    }
                    SequentialAnimation {
                        PauseAnimation { duration: Theme.ms }
                        ParallelAnimation {
                            NumberAnimation { target: rightHop; property: "y"; to: -6 * dice.u; duration: Theme.md; easing.type: Theme.curve }
                            NumberAnimation { target: rightTurn; property: "angle"; to: dice.rightTo; duration: Theme.md; easing.type: Theme.curve }
                            SequentialAnimation {
                                PauseAnimation { duration: Theme.ms }
                                ScriptAction { script: dice.upperFace = 1 + Math.floor(Math.random() * 6) }
                            }
                        }
                        NumberAnimation { target: rightHop; property: "y"; to: 0; duration: Theme.xl; easing.type: Easing.OutBack; easing.overshoot: 1.2 }
                    }
                }
            }
        }

        // The radio: the dot pulses, the near waves, then the far ones go out; again while hovered.
        Item {
            id: radio
            anchors.fill: parent
            visible: g.kind === "radio"
            opacity: 0
            Behavior on opacity { NumberAnimation { duration: Theme.md; easing.type: Theme.curve } }
            Part { color: g.color; id: dot; name: "radio-dot" }
            Part { color: g.color; id: near; name: "radio-in" }
            Part { color: g.color; id: far; name: "radio-out" }
            SequentialAnimation {
                id: broadcast
                loops: Animation.Infinite
                PropertyAction { targets: [near, far]; property: "opacity"; value: 0.2 }
                NumberAnimation { target: dot; property: "scale"; to: 1.4; duration: Theme.ms }
                NumberAnimation { target: dot; property: "scale"; to: 1; duration: Theme.ms }
                NumberAnimation { target: near; property: "opacity"; to: 1; duration: Theme.ms }
                NumberAnimation { target: far; property: "opacity"; to: 1; duration: Theme.ms }
                PauseAnimation { duration: Theme.md }
                ParallelAnimation {
                    NumberAnimation { target: near; property: "opacity"; to: 0.2; duration: Theme.md }
                    NumberAnimation { target: far; property: "opacity"; to: 0.2; duration: Theme.xl }
                }
            }
        }

        // Zeus throws the bolt: it drops from above along its slant and strikes (the glyph
        // jolts down, the circle flashes); the hearts spring out one after the other and two
        // small ones fly into the empty corners.
        Item {
            id: foudre
            anchors.fill: parent
            visible: g.kind === "heartbeat"
            readonly property real u: g.width / 29
            opacity: 0
            Behavior on opacity { NumberAnimation { duration: Theme.md; easing.type: Theme.curve } }
            transform: Translate { id: shake }
            Rectangle {
                id: flash
                anchors.centerIn: parent
                width: g.width * 36 / 26 // the action's circle
                height: width
                radius: width / 2
                color: "white"
                opacity: 0
            }
            Part { color: g.color; id: bolt; name: "bolt"; transform: Translate { id: boltFly } }
            Part { color: g.color; name: "heart-top"; transform: Scale { id: topBeat; origin.x: g.at(20.1); origin.y: g.at(4.3) } }
            Part { color: g.color; name: "heart-bottom"; transform: Scale { id: bottomBeat; origin.x: g.at(4.1); origin.y: g.at(19.8) } }
            Spark { id: spark1; color: g.color; u: foudre.u; sx: 6.5; sy: 6.5; ex: 2.3; ey: 2.3 }
            Spark { id: spark2; color: g.color; u: foudre.u; sx: 17.5; sy: 17.5; ex: 21.7; ey: 21.7 }
            SequentialAnimation {
                id: strike
                PropertyAction { target: boltFly; property: "x"; value: 3 * foudre.u }
                PropertyAction { target: boltFly; property: "y"; value: -8 * foudre.u }
                PropertyAction { targets: [topBeat, bottomBeat]; properties: "xScale,yScale"; value: 0 }
                NumberAnimation { target: boltFly; properties: "x,y"; to: 0; duration: Theme.ms; easing.type: Easing.InCubic }
                ParallelAnimation {
                    SequentialAnimation {
                        NumberAnimation { target: shake; property: "y"; to: foudre.u; duration: 40 }
                        NumberAnimation { target: shake; property: "y"; to: 0; duration: 80 }
                    }
                    SequentialAnimation {
                        NumberAnimation { target: flash; property: "opacity"; to: 0.3; duration: 20 }
                        NumberAnimation { target: flash; property: "opacity"; to: 0; duration: 60 }
                    }
                    SequentialAnimation {
                        PauseAnimation { duration: 40 }
                        NumberAnimation { target: topBeat; properties: "xScale,yScale"; to: 1.15; duration: Theme.md; easing.type: Theme.curve }
                        NumberAnimation { target: topBeat; properties: "xScale,yScale"; to: 1; duration: Theme.md; easing.type: Easing.InOutQuad }
                    }
                    SequentialAnimation {
                        PauseAnimation { duration: Theme.ms }
                        NumberAnimation { target: bottomBeat; properties: "xScale,yScale"; to: 1.15; duration: Theme.md; easing.type: Theme.curve }
                        NumberAnimation { target: bottomBeat; properties: "xScale,yScale"; to: 1; duration: Theme.md; easing.type: Easing.InOutQuad }
                    }
                    SequentialAnimation {
                        PauseAnimation { duration: 40 }
                        ParallelAnimation {
                            NumberAnimation { targets: [spark1, spark2]; property: "t"; from: 0.01; to: 1; duration: Theme.xl; easing.type: Theme.curve }
                        }
                    }
                }
            }
        }

        // The microphone stays still; its note drifts up and away, tilting, and fades; a new one
        // comes back from beside it; twice.
        Item {
            id: karaoke
            anchors.fill: parent
            visible: g.kind === "karaoke"
            opacity: 0
            Behavior on opacity { NumberAnimation { duration: Theme.md; easing.type: Theme.curve } }
            readonly property real u: g.width / 29
            Part { color: g.color; name: "karaoke-mic" }
            Part { color: g.color; id: note; name: "note"; transform: [Rotation { id: noteTilt; origin.x: g.at(20.5); origin.y: g.at(6) }, Translate { id: noteRise }] }
            SequentialAnimation {
                id: sing
                loops: 2
                ParallelAnimation {
                    NumberAnimation { target: noteRise; property: "y"; to: -6 * g.width / 29; duration: Theme.xl; easing.type: Easing.OutSine }
                    NumberAnimation { target: noteRise; property: "x"; to: 2 * g.width / 29; duration: Theme.xl; easing.type: Easing.OutSine }
                    NumberAnimation { target: noteTilt; property: "angle"; to: 12; duration: Theme.xl; easing.type: Easing.OutSine }
                    SequentialAnimation {
                        PauseAnimation { duration: Theme.md }
                        NumberAnimation { target: note; property: "opacity"; to: 0; duration: Theme.xl; easing.type: Easing.InCubic }
                    }
                }
                PropertyAction { target: noteRise; property: "x"; value: 2 * g.width / 29 }
                PropertyAction { target: noteRise; property: "y"; value: g.width / 29 }
                PropertyAction { target: noteTilt; property: "angle"; value: 0 }
                ParallelAnimation {
                    NumberAnimation { target: noteRise; properties: "x,y"; to: 0; duration: Theme.md; easing.type: Theme.curve }
                    NumberAnimation { target: note; property: "opacity"; to: 1; duration: Theme.md; easing.type: Theme.curve }
                }
            }
        }

        onOnChanged: {
            if (kind === "dices" && on && !roll.running) {
                dice.leftTo = leftTurn.angle + 90;
                dice.rightTo = rightTurn.angle + 90;
                dice.opacity = 1;
                roll.start();
            }
            if (!on && kind === "dices") dice.opacity = 0;
            if (kind === "heartbeat" && on && !strike.running) { foudre.opacity = 1; strike.start(); }
            if (!on && kind === "heartbeat") foudre.opacity = 0;
            if (kind === "karaoke" && on && !sing.running) { karaoke.opacity = 1; sing.start(); }
            if (!on && kind === "karaoke") karaoke.opacity = 0;
            if (kind === "radio") {
                broadcast.running = on;
                if (on) radio.opacity = 1;
                else { radio.opacity = 0; near.opacity = 1; far.opacity = 1; dot.scale = 1; }
            }
        }
    }

    component Action: Item {
        id: act
        property string icon
        property string label
        property string hint
        property bool busy: false // its songs asked for: the glyph moves until they play
        property int order: 0 // entrance stagger: its place in the column
        property bool entered: false
        signal clicked()
        width: 300
        height: 52
        opacity: entered ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.md; easing.type: Theme.curve } }
        // A hover slides the row a breath to its medallion; the entrance rises into place.
        transform: Translate {
            id: slide
            x: actArea.containsMouse ? 3 : 0
            y: 14
            Behavior on x { NumberAnimation { duration: Theme.md; easing.type: Theme.curve } }
        }
        SequentialAnimation {
            running: true
            PauseAnimation { duration: 90 + act.order * (Theme.md / 3) }
            ScriptAction { script: act.entered = true }
            NumberAnimation { target: slide; property: "y"; to: 0; duration: Theme.xl; easing.type: Theme.curve }
        }
        Rectangle {
            id: medallion
            width: 36
            height: 36
            radius: 18
            anchors.verticalCenter: parent.verticalCenter
            scale: actArea.pressed ? 0.92 : actArea.containsMouse ? 1.06 : 1
            Behavior on scale { NumberAnimation { duration: Theme.ms; easing.type: Theme.curve } }
            color: actArea.containsMouse ? Theme.gold : "transparent"
            border.width: 1.5
            border.color: Theme.alpha(Theme.gold, actArea.containsMouse ? 1 : 0.6)
            Behavior on color { ColorAnimation { duration: Theme.md; easing.type: Theme.curve } }
            Behavior on border.color { ColorAnimation { duration: Theme.md; easing.type: Theme.curve } }
            // Busy: a ring breathes out from the medallion, seamless (it starts and ends unseen).
            Rectangle {
                id: ring
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: 1.5
                border.color: Theme.gold
                opacity: 0
                SequentialAnimation {
                    running: act.busy
                    loops: Animation.Infinite
                    onStopped: ring.opacity = 0
                    ParallelAnimation {
                        SequentialAnimation {
                            NumberAnimation { target: ring; property: "opacity"; to: 0.5; duration: 250 }
                            NumberAnimation { target: ring; property: "opacity"; to: 0; duration: 1350; easing.type: Easing.OutQuad }
                        }
                        NumberAnimation { target: ring; property: "scale"; from: 1; to: 1.5; duration: 1600; easing.type: Easing.OutQuad }
                    }
                }
            }
            Glyph { anchors.centerIn: parent; kind: act.icon; on: actArea.containsMouse || act.busy; color: actArea.containsMouse ? Theme.goldInk : Theme.gold }
        }
        Column {
            x: 52
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Text {
                text: act.label
                color: actArea.containsMouse ? Theme.text : Theme.dim
                font.pixelSize: 14
                Behavior on color { ColorAnimation { duration: Theme.md; easing.type: Theme.curve } }
            }
            Text {
                text: act.hint
                color: Theme.dim
                font.pixelSize: 11
                Behavior on color { ColorAnimation { duration: Theme.md; easing.type: Theme.curve } }
            }
        }
        MouseArea { id: actArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: act.clicked() }
    }

    Item {
        id: stage
        width: parent.width
        height: news.y + news.height
        // The actions beside the pick when its title keeps 200 px, under it when not.
        readonly property bool side: home.pick !== null && width - pickRow.x - art.width - pickRow.spacing - actions.width - 96 >= 200

        Row {
            id: pickRow
            x: 28
            y: 32
            spacing: 40
            visible: home.pick !== null
            Cover {
                id: art
                objectName: "pick"
                width: 136 // as Reprendre's: not louder than what was chosen
                height: width
                size: Api.albumCover // the size fetched ahead, on disk: at once (a 512 waited for Navidrome to resize it)
                coverId: home.pick ? home.pick.cover : ""
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Nav.openAlbum(home.pick.id) }
            }
            Column {
                anchors.verticalCenter: art.verticalCenter
                // A long title wraps on two lines, not across the page.
                width: Math.min(stage.side ? 320 : 640, stage.width - pickRow.x - art.width - pickRow.spacing - 40 - (stage.side ? actions.width + 56 : 0))
                spacing: 10
                Heading { text: /*% "Rediscover" */ qsTrId("ryugin-he-rediscover") }
                Text { width: parent.width; text: home.pick ? home.pick.title : ""; color: Theme.text; font.pixelSize: 20; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight }
                Text { width: parent.width; text: home.pick ? home.pick.artist + (home.pick.year ? "  ·  " + home.pick.year : "") : ""; color: Theme.dim; font.pixelSize: 15; elide: Text.ElideRight }
                Item { width: 1; height: 16 }
                Row {
                    spacing: 10
                    TextButton { icon: "play"; text: qsTrId("ryugin-me-play_album"); primary: true; onClicked: Player.playAlbum(home.pick) }
                    IconButton { objectName: "reroll"; icon: "refresh-cw"; iconSize: 18; tip: /*% "Another album" */ qsTrId("ryugin-la-another_album"); anchors.verticalCenter: parent.verticalCenter; onClicked: home.reroll() }
                }
            }
        }
        Column {
            id: actions
            x: stage.side ? pickRow.x + pickRow.width + 56 : pickRow.x
            y: stage.side ? pickRow.y : pickRow.y + pickRow.height + 40
            spacing: 6
            Action { objectName: "lucky"; order: 0; busy: Player.starting === "lucky"; icon: "dices"; label: qsTrId("ryugin-la-roll_the_dice"); hint: qsTrId("ryugin-de-n_random_songs", 50); onClicked: Player.lucky() }
            Action { objectName: "radio"; order: 1; busy: Player.starting === "radio"; icon: "radio"; label: qsTrId("ryugin-la-library_radio"); hint: qsTrId("ryugin-de-n_random_songs", 500); onClicked: Player.radio() }
            Action { objectName: "playFavorites"; order: 2; busy: Player.starting === "favorites"; icon: "heartbeat"; label: qsTrId("ryugin-la-heartbeat"); hint: qsTrId("ryugin-de-favorites_at_random"); onClicked: Player.favorites() }
            Action { objectName: "karaoke"; order: 3; busy: Player.starting === "karaoke"; icon: "karaoke"; label: qsTrId("ryugin-la-karaoke"); hint: qsTrId("ryugin-de-songs_to_sing"); onClicked: Player.sing(function () { Nav.lyrics = true; }) }
            // A play that found nothing says so, for a while.
            Text {
                id: nothingNote
                objectName: "nothingNote"
                x: 52
                visible: text !== ""
                color: Theme.gold
                font.pixelSize: 12
                Timer { id: nothingFor; interval: 4000; onTriggered: nothingNote.text = "" }
                Connections {
                    target: Player
                    function onNothing(what) {
                        nothingNote.text = what === "favorites" ? /*% "No favorites yet" */ qsTrId("ryugin-la-no_favorites_yet") : /*% "Nothing to play" */ qsTrId("ryugin-la-nothing_to_play");
                        nothingFor.restart();
                    }
                }
            }
        }

        Column {
            id: resume
            objectName: "resume"
            x: pickRow.x
            y: Math.max(actions.y + actions.height, pickRow.y + pickRow.height) + 40
            spacing: 16
            visible: home.rows.resume.length > 0
            Heading { text: /*% "Resume" */ qsTrId("ryugin-he-resume") }
            Row {
                spacing: 24
                Repeater {
                    model: home.rows.resume.slice(0, Math.max(1, Math.floor((stage.width - resume.x) / 160)))
                    AlbumCard { required property var modelData; width: 136; album: modelData }
                }
            }
        }
        Column {
            id: news
            objectName: "news"
            x: pickRow.x
            y: resume.y + (resume.visible ? resume.height + 40 : 0)
            spacing: 16
            visible: home.rows.news.length > 0
            Heading { text: /*% "New" */ qsTrId("ryugin-he-new") }
            Column {
                spacing: 10
                Repeater {
                    model: home.allNew ? home.rows.news : home.rows.news.slice(0, 4)
                    Item {
                        id: entry
                        required property var modelData
                        width: 340
                        height: 36
                        Cover {
                            id: thumb
                            width: 36
                            height: 36
                            radius: 4
                            size: 120
                            coverId: entry.modelData.cover
                        }
                        Column {
                            x: thumb.width + 12
                            width: parent.width - x
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                width: parent.width
                                text: entry.modelData.title
                                color: entryArea.containsMouse ? Theme.text : Theme.dim
                                font.pixelSize: 14
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                text: entry.modelData.artist
                                color: Theme.faint
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }
                        MouseArea { id: entryArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Nav.openAlbum(entry.modelData.id) }
                    }
                }
                Text {
                    readonly property int more: home.rows.news.length - 4
                    objectName: "moreNew"
                    visible: more > 0 && !home.allNew
                    text: /*% "and %n more" */ qsTrId("ryugin-la-and_n_more", more)
                    color: moreArea.containsMouse ? Theme.text : Theme.dim
                    font.pixelSize: 12
                    leftPadding: 48
                    MouseArea { id: moreArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: home.allNew = true }
                }
            }
        }
    }
}
