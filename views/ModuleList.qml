import QtQuick
import QtQuick.Effects
import Components

FocusScope { 
    id: appRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    // Home screen layout (Settings > Home Screen): "TILES" (icon grid, made
    // for pointer use) or "LIST" (the original text menu).
    property bool tiles: true
    property var menuModel: []
    readonly property Item activeView: tiles ? tileGrid : menuList

    Component.onCompleted: {
        var cfg = appCore.get_settings()
        tiles = !(cfg.app && cfg.app.home_layout === "LIST")
        appCore.scan_for_modules()
    }

    // A row is {name, entry_point, params, icon}. Module rows carry no params;
    // rows contributed by a backend (see AppCore::menuEntriesForModule) use
    // them to tell the module's router what was picked. This view stays
    // ignorant of what any of them mean.
    function openRow(i) {
        var row = appRoot.menuModel[i]
        if (!row) return
        console.log("Routing to: " + row.entry_point)
        appRoot.navigateTo(row.entry_point, row.params || {}, { currentIndex: i })
    }

    function openSettings() {
        appRoot.navigateTo("views/Settings.qml", {}, { currentIndex: activeView.currentIndex })
    }

    Connections {
        target: appCore;
        function onModulesLoaded(moduleData) {
            appRoot.menuModel = moduleData
            if (moduleData.length > 0) {
                var restore = (navListState.currentIndex !== undefined) ? navListState.currentIndex : 0
                var v = appRoot.activeView
                v.currentIndex = Math.min(restore, moduleData.length - 1)
                v.positionViewAtIndex(v.currentIndex, appRoot.tiles ? GridView.Contain : ListView.Contain)
            }
        }
    }

    // Header
    AppBar {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    // Empty state
    Column {
        anchors.centerIn: parent
        spacing: root.sh * 0.0333333 //16
        visible: appRoot.menuModel.length === 0
        Text {
            text: "No modules enabled"
            color: root.secondaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            horizontalAlignment: Text.AlignHCenter
            anchors.horizontalCenter: parent.horizontalCenter
            font.pixelSize: root.sh * 0.05 //24
        }
        Text {
            text: "Please enable one in settings"
            color: root.tertiaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            horizontalAlignment: Text.AlignHCenter
            anchors.horizontalCenter: parent.horizontalCenter
            font.pixelSize: root.sh * 0.0333333 //16
        }
    }

    ListView {
        id: menuList;
        model: appRoot.tiles ? [] : appRoot.menuModel;
        visible: !appRoot.tiles
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.25 //120
        anchors.leftMargin: root.sw * 0.115625 //74
        width: root.sw * 0.76875 //492
        height: root.sh * 0.525 //252
        clip: true;
        focus: !appRoot.tiles;

        delegate: Item {
            width: menuList.width;
            height: root.sh * 0.0583333 //28

            Item {
                id: textClipContainer;
                width: Math.min(rowText.implicitWidth, menuList.width);
                height: parent.height;
                clip: true;

                Rectangle {
                    color: root.accentColor;
                    anchors.fill: rowText;
                    visible: menuList.currentIndex === index;
                }

                Text {
                    id: rowText;
                    text: modelData.name;
                    color: menuList.currentIndex === index ? root.surfaceColor : root.primaryColor;
                    font.family: root.globalFont;
                    font.capitalization: Font.AllUppercase;
                    anchors.verticalCenter: parent.verticalCenter
                    x: 0
                    topPadding: root.sh * 0.0041667 //2
                    leftPadding: root.sw * 0.009375 //6
                    rightPadding: root.sw * 0.009375 //6
                    bottomPadding: root.sh * 0.00625 //3
                    font.pixelSize: root.sh * 0.05 //24
                }

                SequentialAnimation {
                    id: marqueeAnim;
                    running: (menuList.currentIndex === index) && (rowText.implicitWidth > textClipContainer.width);
                    loops: Animation.Infinite;

                    onRunningChanged: {
                        if (!running) rowText.x = 0;
                    }

                    PauseAnimation { 
                        duration: 1500;
                    }
                    
                    NumberAnimation {
                        target: rowText;
                        property: "x";
                        to: textClipContainer.width - rowText.implicitWidth;
                        duration: Math.abs(to) * 20;
                    }

                    PauseAnimation { 
                        duration: 2000;
                    }

                    PropertyAction { 
                        target: rowText; 
                        property: "x"; 
                        value: 0;
                    }
                }
            }
        }

        Keys.onUpPressed: {
            if (count === 0) return
            if (currentIndex > 0) currentIndex--
            else                  currentIndex = count - 1
            menuList.positionViewAtIndex(menuList.currentIndex, ListView.Contain)
        }
        Keys.onDownPressed: {
            if (count === 0) return
            if (currentIndex < count - 1) currentIndex++
            else                          currentIndex = 0
            menuList.positionViewAtIndex(menuList.currentIndex, ListView.Contain)
        }


        Keys.onReturnPressed: appRoot.openRow(menuList.currentIndex)

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                appRoot.openSettings()
                event.accepted = true
            }
        }
    }

    // --- TILE HOME SCREEN ---
    // Wii-style grid of module icons. Arrow keys / d-pad move between tiles
    // (GridView's built-in key navigation); the pointer layer highlights the
    // tile under the cursor and a click opens it.
    GridView {
        id: tileGrid
        visible: appRoot.tiles
        focus: appRoot.tiles
        model: appRoot.tiles ? appRoot.menuModel : []
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.topMargin: root.sh * 0.23
        width: root.sw * 0.78
        height: root.sh * 0.6
        cellWidth: width / 3
        cellHeight: height / 2
        clip: true
        keyNavigationWraps: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: false
        // keyNavigationEnabled defaults to `interactive`; keep the d-pad working.
        keyNavigationEnabled: true
        // Keep the current tile on screen when the d-pad moves past row 2.
        onCurrentIndexChanged: positionViewAtIndex(currentIndex, GridView.Contain)

        delegate: Item {
            id: tile
            width: tileGrid.cellWidth
            height: tileGrid.cellHeight
            readonly property bool current: tileGrid.currentIndex === index

            Rectangle {
                id: card
                anchors.fill: parent
                anchors.margins: root.sh * 0.018
                radius: root.sh * 0.03
                color: tile.current ? root.accentColor : "transparent"
                border.width: Math.max(2, root.sh * (tile.current ? 0.008 : 0.005))
                border.color: tile.current ? root.accentColor : root.tertiaryColor
                scale: tile.current ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }

                Item {
                    id: iconBox
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: parent.height * 0.12
                    width: parent.width * 0.5
                    height: parent.height * 0.5

                    Image {
                        id: tileIcon
                        visible: false
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectFit
                        sourceSize.height: height
                        source: modelData.icon || "../assets/images/logo.svg"
                    }
                    MultiEffect {
                        anchors.fill: tileIcon
                        source: tileIcon
                        colorization: 1.0
                        colorizationColor: tile.current ? root.surfaceColor : root.primaryColor
                    }
                }

                Text {
                    anchors.top: iconBox.bottom
                    anchors.topMargin: parent.height * 0.06
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width * 0.9
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: modelData.name
                    color: tile.current ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: root.sh * 0.042
                }
            }
        }

        Keys.onReturnPressed: appRoot.openRow(tileGrid.currentIndex)

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                appRoot.openSettings()
                event.accepted = true
            }
        }
    }

    // Settings button (tiles only), clickable with the pointer. Keyboard and
    // gamepad users keep using Back, as the footer says.
    Rectangle {
        id: settingsButton
        visible: appRoot.tiles
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: root.sw * 0.125
        anchors.bottomMargin: root.sh * 0.09
        width: settingsRow.width + root.sw * 0.03
        height: root.sh * 0.07
        radius: height / 2
        readonly property bool hovered: root.pointerHoverItem === settingsButton
        color: hovered ? root.accentColor : "transparent"
        border.width: Math.max(2, root.sh * 0.005)
        border.color: hovered ? root.accentColor : root.tertiaryColor

        function pointerActivate() { appRoot.openSettings() }

        Row {
            id: settingsRow
            anchors.centerIn: parent
            spacing: root.sw * 0.012
            Item {
                width: height
                height: root.sh * 0.04
                anchors.verticalCenter: parent.verticalCenter
                Image {
                    id: gearImg
                    visible: false
                    anchors.fill: parent
                    sourceSize.height: height
                    fillMode: Image.PreserveAspectFit
                    source: "../assets/images/settings.svg"
                }
                MultiEffect {
                    anchors.fill: gearImg
                    source: gearImg
                    colorization: 1.0
                    colorizationColor: settingsButton.hovered ? root.surfaceColor : root.primaryColor
                }
            }
            Text {
                text: "SETTINGS"
                anchors.verticalCenter: parent.verticalCenter
                color: settingsButton.hovered ? root.surfaceColor : root.primaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.0333333
            }
        }
    }

    // --- FOOTER ---
    Text {
        id: footer
        text: root.hints.back + ":SETTINGS " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
        color: root.tertiaryColor;
        font.family: root.globalFont;
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}