import QtQuick 2.0
import Sailfish.Silica 1.0
import "../../qml" as R
import "../components"

Page {
    id: page

    property var albums: []
    property bool loaded
    property string filter
    property bool keptOnly // Show downloaded: the albums pinned only
    readonly property var shown: {
        var f = filter.toLowerCase()
        return albums.filter(function (a) {
            return (!keptOnly || R.Api.isPinned(a.id)) && (!f || (a.title + " " + a.artist).toLowerCase().indexOf(f) >= 0)
        })
    }

    // A ListModel, filled anew as one types: a new JS array as the model made its first
    // cell current, which took the field's focus (the keyboard closed at each letter).
    onShownChanged: {
        rows.clear()
        grid.currentIndex = -1 // no cell current as it fills
        rows.append(shown)
    }

    function load() {
        R.Api.allAlbums(function (list) {
            if (!page)
                return // gone before Navidrome answered
            page.albums = list
            page.loaded = true
        })
    }

    Component.onCompleted: load()

    R.PinWatch {
        view: page
    }

    Connections {
        target: R.Api

        function onLibraryChanged() { page.load() } // a scan done, an album hidden
    }

    SilicaGridView {
        id: grid

        anchors.fill: parent
        cacheBuffer: 3000 // the off-screen items stay built: scrolling back is instant
        cellWidth: width / Math.max(2, Math.round(width / (Theme.itemSizeHuge * 1.5)))
        cellHeight: cellWidth + Theme.itemSizeSmall
        model: ListModel {
            id: rows
        }
        quickScroll: true
        // The keyboard stays while one types and scrolls; its Enter key closes it.

        PullDownMenu {
            visible: R.Api.configured // no server: nothing to search
            MenuItem {
                text: page.keptOnly
                      //% "Show all"
                      ? qsTrId("ryugin-me-show_all")
                      //% "Show downloaded"
                      : qsTrId("ryugin-me-show_kept")
                onClicked: page.keptOnly = !page.keptOnly
            }
            MenuItem {
                text: qsTrId("ryugin-me-search")
                onClicked: grid.headerItem.search()
            }
        }

        header: Column {
            property alias field: field

            function search() {
                field.active = true
                field.forceActiveFocus()
            }

            width: grid.width

            PageHeader {
                //% "Albums"
                title: qsTrId("ryugin-he-albums")
            }
            SearchField {
                id: field

                width: parent.width
                active: false
                canHide: text.length === 0
                //% "Search albums"
                placeholderText: qsTrId("ryugin-ph-search_albums")
                inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhPreferLowercase | Qt.ImhNoPredictiveText
                onTextChanged: page.filter = text
                onHideClicked: active = false
                EnterKey.iconSource: "image://theme/icon-m-enter-close"
                EnterKey.onClicked: focus = false
            }
        }
        // Room for the player docked over its end (the pull-down menu owns bottomMargin).
        footer: Item {
            width: 1
            height: R.Nav.playerRoom
        }

        // A long press: Download, or Unpin (after a remorse).
        delegate: GridItem {
            id: cell

            menu: Component {
                ContextMenu {
                    MenuItem {
                        text: R.Api.isPinned(model.id)
                              //% "Unpin"
                              ? qsTrId("ryugin-me-unpin")
                              : qsTrId("ryugin-me-download")
                        onClicked: {
                            var id = model.id
                            if (R.Api.isPinned(id)) {
                                cell.remorseAction(qsTrId("ryugin-la-unpinning"), function () { R.Api.unpin(id) })
                            } else {
                                R.Api.pinById("album", id)
                            }
                        }
                    }
                }
            }

            AlbumTile {
                width: cell.width
                album: model
                menuOpen: cell.menuOpen
                onCloseMenu: cell.closeMenu()
                onPressAndHold: cell.openMenu()
            }
        }

        PageBusyIndicator {
            running: !page.loaded && R.Api.configured
        }

        // Nothing pinned (or offline with no list): an empty grid, not an error.
        ViewPlaceholder {
            readonly property bool none: page.keptOnly || (R.Api.offline && page.albums.length === 0)

            enabled: page.loaded && page.shown.length === 0
            text: page.filter
                  ? qsTrId("ryugin-la-no_results")
                  : none
                    //% "Nothing kept yet"
                    ? qsTrId("ryugin-la-nothing_kept")
                    //% "No albums"
                    : qsTrId("ryugin-la-no_albums")
            hintText: page.filter ? ""
                      //% "Pin an album to keep it"
                      : none ? qsTrId("ryugin-la-pin_hint") : R.Api.error
        }

        VerticalScrollDecorator {}
    }
}
