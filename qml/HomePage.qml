pragma ComponentBehavior: Bound
import QtQuick

// Home, quiet: one album to rediscover (the largest thing), what plays in one tap as a
// light column (as the phone's Home rows), then what to resume (5 albums at most) and the
// new albums as names. Nothing twice on the screen, never the album playing (the bar shows
// it); the space between is left empty. A narrow window stacks them in one column.
Page {
    id: home
    objectName: "home"
    property var recent: []
    property var newest: []
    property var pick: null
    readonly property bool narrow: width < 980

    function load() {
        Api.albumList("recent", 20, 0, function (l) { if (home) home.recent = l; });
        Api.albumList("newest", 20, 0, function (l) { if (home) home.newest = l; });
    }
    function reroll() {
        Api.albumList("random", 1, 0, function (l) { if (home) home.pick = l[0] || null; });
    }
    Component.onCompleted: { load(); reroll(); }
    Connections {
        target: Player
        // Scrobbles change "recently played": refresh after a track starts.
        function onIndexChanged() { refresh.restart(); }
    }
    Timer { id: refresh; interval: 4000; onTriggered: home.load() }
    Connections { target: Api; function onLibraryChanged() { home.load(); } }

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
    // A one-tap play: a gold ring, its name and what it plays.
    component Action: Item {
        id: act
        property string icon
        property string label
        property string hint
        signal clicked()
        width: 300
        height: 52
        Rectangle {
            width: 36
            height: 36
            radius: 18
            anchors.verticalCenter: parent.verticalCenter
            color: actArea.containsMouse ? Theme.gold : "transparent"
            border.width: 1.5
            border.color: Theme.alpha(Theme.gold, actArea.containsMouse ? 1 : 0.6)
            Icon { anchors.centerIn: parent; name: act.icon; size: 17; color: actArea.containsMouse ? Theme.goldInk : Theme.gold }
        }
        Column {
            x: 52
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Text { text: act.label; color: actArea.containsMouse ? Theme.text : Theme.dim; font.pixelSize: 14 }
            Text { text: act.hint; color: Theme.dim; font.pixelSize: 11 }
        }
        MouseArea { id: actArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: act.clicked() }
    }

    Item {
        id: stage
        width: parent.width
        // Wide: the page's height (it does not scroll); narrow: one column, as tall as it is.
        height: home.narrow ? news.y + news.height : Math.max(home.height - 80, resume.height + pickRow.height + 120)
        readonly property real side: 320 // the light column at the right

        // The one main thing: an album to rediscover.
        Row {
            id: pickRow
            x: 28
            y: 32
            spacing: 40
            visible: home.pick !== null
            Cover {
                id: art
                objectName: "pick"
                width: home.narrow ? 180 : 288
                height: width
                size: 512
                radius: Theme.radiusXl * 2
                coverId: home.pick ? home.pick.cover : ""
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Nav.openAlbum(home.pick.id) }
            }
            Column {
                anchors.verticalCenter: art.verticalCenter
                // A long title wraps on two lines, not across the page.
                width: Math.min(640, (home.narrow ? stage.width : stage.width - stage.side) - pickRow.x - art.width - pickRow.spacing - 40)
                spacing: 10
                Heading { text: /*% "Rediscover" */ qsTrId("ryugin-he-rediscover") }
                Text { width: parent.width; text: home.pick ? home.pick.title : ""; color: Theme.text; font.pixelSize: home.narrow ? 22 : 28; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight }
                Text { width: parent.width; text: home.pick ? home.pick.artist + (home.pick.year ? "  ·  " + home.pick.year : "") : ""; color: Theme.dim; font.pixelSize: 15; elide: Text.ElideRight }
                Item { width: 1; height: 16 }
                Row {
                    spacing: 10
                    TextButton { icon: "play"; text: qsTrId("ryugin-me-play_album"); primary: true; onClicked: Player.playAlbum(home.pick) }
                    IconButton { objectName: "reroll"; icon: "refresh-cw"; iconSize: 18; tip: /*% "Another album" */ qsTrId("ryugin-la-another_album"); anchors.verticalCenter: parent.verticalCenter; onClicked: home.reroll() }
                }
            }
        }
        // The light column: what plays in one tap, as the phone's Home rows.
        Column {
            id: actions
            x: home.narrow ? pickRow.x : stage.width - stage.side
            y: home.narrow ? pickRow.y + pickRow.height + 40 : pickRow.y + (art.height - height) / 2
            spacing: 6
            Action { icon: "dices"; label: qsTrId("ryugin-la-roll_the_dice"); hint: qsTrId("ryugin-de-n_random_songs", 50); onClicked: Player.lucky() }
            Action { icon: "radio"; label: qsTrId("ryugin-la-library_radio"); hint: qsTrId("ryugin-de-n_random_songs", 500); onClicked: Player.radio() }
            Action { icon: "heartbeat"; label: qsTrId("ryugin-la-heartbeat"); hint: qsTrId("ryugin-de-favorites_at_random"); onClicked: Player.favorites() }
            Action { icon: "mic-vocal"; label: qsTrId("ryugin-la-karaoke"); hint: qsTrId("ryugin-de-songs_to_sing"); onClicked: Player.sing(true) }
        }

        // Resume: the albums played lately, once each, 5 at most. Hidden when empty.
        Column {
            id: resume
            objectName: "resume"
            x: pickRow.x
            y: home.narrow ? actions.y + actions.height + 40 : stage.height - height
            spacing: 16
            visible: home.rows.resume.length > 0
            Heading { text: /*% "Resume" */ qsTrId("ryugin-he-resume") }
            Row {
                spacing: 24
                Repeater {
                    // As many as fit, 5 at most.
                    model: home.rows.resume.slice(0, Math.max(1, Math.floor(((home.narrow ? stage.width : stage.width - stage.side) - resume.x) / 160)))
                    AlbumCard { required property var modelData; width: 136; album: modelData }
                }
            }
        }
        // New in the library: names only, the rest in one line.
        Column {
            id: news
            objectName: "news"
            x: home.narrow ? pickRow.x : stage.width - stage.side
            y: home.narrow ? resume.y + (resume.visible ? resume.height + 40 : 0) : resume.y
            spacing: 16
            visible: home.rows.news.length > 0
            Heading { text: /*% "New" */ qsTrId("ryugin-he-new") }
            Column {
                Repeater {
                    model: home.rows.news.slice(0, 4)
                    Text {
                        id: name
                        required property var modelData
                        width: stage.side - 20
                        height: 28 // a CJK fallback line is taller: the rows stay even
                        verticalAlignment: Text.AlignVCenter
                        text: "·  " + modelData.title
                        color: nameArea.containsMouse ? Theme.text : Theme.dim
                        font.pixelSize: 14
                        elide: Text.ElideRight
                        MouseArea { id: nameArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Nav.openAlbum(name.modelData.id) }
                    }
                }
                Text {
                    readonly property int more: home.rows.news.length - 4
                    visible: more > 0
                    text: /*% "and %n more" */ qsTrId("ryugin-la-and_n_more", more)
                    color: Theme.dim
                    font.pixelSize: 12
                    leftPadding: 14
                    height: 28
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }
    }
}
