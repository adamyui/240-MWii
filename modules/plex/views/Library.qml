import QtQuick
import Components

// Sub-menu for a single library: Recommended, Library, Collections, Playlists, Categories, Folders
FocusScope {
    id: subMenuRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property string libraryName: navParams.libraryName || ""
    property string sectionId: navParams.sectionId || ""
    property string sectionType: navParams.sectionType || ""

    property var menuItems: []

    Connections {
        target: plexBackend

        function onCapabilitiesLoaded(caps) {
            var items = []
            if (caps.recommended) items.push({ label: "RECOMMENDED", action: "hubs" })
            items.push({ label: "LIBRARY", action: "library_all" })
            items.push({ label: "COLLECTIONS", action: "collections" })
            items.push({ label: "PLAYLISTS", action: "playlists" })
            items.push({ label: "CATEGORIES", action: "categories" })
            items.push({ label: "FOLDERS", action: "folders" })
            subMenuRoot.menuItems = items
            if (items.length > 0) {
                var restore = (navListState.currentIndex !== undefined) ? navListState.currentIndex : 0
                menuList.currentIndex = Math.min(restore, items.length - 1)
                menuList.positionViewAtIndex(menuList.currentIndex, ListView.Contain)
            }
        }
    }

    Component.onCompleted: {
        plexBackend.check_section_capabilities(sectionId)
    }

    focus: true
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        }
    }

    // ---
    // UI
    // ---

    // Header
    AppBar {
        iconSource: moduleRoot.moduleIcon
        title: moduleRoot.moduleName
        subtitle: libraryName
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    // Loading Indicator
    Text {
        visible: menuItems.length === 0
        text: "LOADING..."
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.centerIn: parent
        font.pixelSize: root.sh * 0.05 //24
    }

    // Body
    TileGrid {
        id: menuList
        // Text tiles: these are menu choices, not media.
        tileColumns: 3
        tileImageAspect: 0
        textTileAspect: 0.75   // 4:3
        model: menuItems
        anchors.top: parent.top
        anchors.left: parent.left
        // Tiles use a taller, wider area than the original row list.
        anchors.topMargin: menuList.tiled ? root.sh * 0.2 : root.sh * 0.25 //120
        anchors.leftMargin: menuList.tiled ? root.sw * 0.1 : root.sw * 0.115625 //74
        width: menuList.tiled ? root.sw * 0.8 : root.sw * 0.76875 //492
        height: menuList.tiled ? root.sh * 0.64 : root.sh * 0.525 //252
        clip: true
        focus: true

        Keys.onUpPressed: {
            if (count === 0 || gridUp()) return
            if (currentIndex > 0) currentIndex--
            else currentIndex = count - 1
            menuList.positionViewAtIndex(menuList.currentIndex, ListView.Contain)
        }
        Keys.onDownPressed: {
            if (count === 0 || gridDown()) return
            if (currentIndex < count - 1) currentIndex++
            else currentIndex = 0
            menuList.positionViewAtIndex(menuList.currentIndex, ListView.Contain)
        }

        Keys.onLeftPressed: gridLeft()
        Keys.onRightPressed: gridRight()

        Keys.onReturnPressed: {
            var item = menuItems[currentIndex]
            if (!item) return

            var params = {
                listType: item.action,
                title: item.label,
                sectionId: sectionId,
                libraryName: libraryName
            }

            subMenuRoot.navigateTo("Items.qml", params, { currentIndex: menuList.currentIndex })
        }

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace) {
                subMenuRoot.goBack()
                event.accepted = true
            }
        }

        delegate: Item {
            width: menuList.cellWidth
            height: menuList.cellHeight

            PosterTile {
                visible: menuList.tiled
                anchors.fill: parent
                current: menuList.currentIndex === index
                title: modelData.label || ""
            }

            Item {
                id: textClip
                visible: !menuList.tiled
                width: Math.min(rowText.implicitWidth, menuList.width)
                height: parent.height
                clip: true

                Rectangle {
                    color: root.accentColor
                    anchors.fill: rowText
                    visible: menuList.currentIndex === index
                }

                Text {
                    id: rowText
                    text: modelData.label || ""
                    color: menuList.currentIndex === index ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    anchors.verticalCenter: parent.verticalCenter
                    x: 0
                    topPadding: root.sh * 0.0041667 //2
                    leftPadding: root.sw * 0.009375 //6
                    rightPadding: root.sw * 0.009375 //6
                    bottomPadding: root.sh * 0.00625 //3
                    font.pixelSize: root.sh * 0.05 //24
                }
            }
        }
    }

    // Footer
    Text {
        id: footer
        text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}
