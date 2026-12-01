import QtQuick
import QtQuick.Effects
import Components

FocusScope { 
    id: appRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    // Home screen layout, from Settings > Interface: icon tiles for
    // "240-MWII", the original text menu for "ORIGINAL".
    property bool tiles: true
    property var menuModel: []
    readonly property Item activeView: tiles ? tileGrid : menuList

    Component.onCompleted: {
        var cfg = appCore.get_settings()
        tiles = !(cfg.app && cfg.app.ui_style === "ORIGINAL")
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

    // ── Rearranging tiles (240-MWii) ─────────────────────────────────────────
    // X / Y on a pad (Move → Key_Menu) or M on a keyboard picks up the
    // highlighted tile. Moving the highlight opens a gap: the tile under it
    // slides right. Select (or X again) drops the picked tile in front of it;
    // Back cancels. An extra END slot allows moving a tile to the very end.
    // The order is saved as app setting "home_order" (JSON list of row ids).
    property bool moving: false
    property int moveFrom: -1
    readonly property var gridModel: moving
        ? menuModel.concat([{ __endSlot: true, name: "" }]) : menuModel

    // Stable identity for a row: modules by entry point, backend rows (e.g. a
    // favourite script) by entry point + params.
    function rowId(row) {
        return (row.entry_point || "") + "|" + JSON.stringify(row.params || {})
    }

    function applySavedOrder(rows) {
        var cfg = appCore.get_settings()
        var saved = []
        try { saved = JSON.parse((cfg.app && cfg.app.home_order) || "[]") } catch (e) { saved = [] }
        if (!saved.length) return rows
        var rank = {}
        for (var i = 0; i < saved.length; i++) rank[saved[i]] = i
        // Saved rows in saved order; new rows keep their place after them.
        var decorated = rows.map(function(r, i) {
            var id = rowId(r)
            return { row: r, key: rank[id] !== undefined ? rank[id] : saved.length + i }
        })
        decorated.sort(function(a, b) { return a.key - b.key })
        return decorated.map(function(d) { return d.row })
    }

    function saveOrder() {
        appCore.save_setting("", "home_order", JSON.stringify(menuModel.map(rowId)))
    }

    function startMove() {
        if (!tiles || menuModel.length < 2) return
        var i = tileGrid.currentIndex
        moveFrom = i
        moving = true
        tileGrid.currentIndex = i          // the model grew by the END slot
    }

    function dropMove() {
        var target = tileGrid.currentIndex   // tile to insert in front of (or END)
        var newIndex = moveFrom
        if (target !== moveFrom && target !== moveFrom + 1) {
            var rows = menuModel.slice()
            var picked = rows.splice(moveFrom, 1)[0]
            newIndex = target > moveFrom ? target - 1 : target
            rows.splice(newIndex, 0, picked)
            menuModel = rows
            saveOrder()
        }
        moving = false
        tileGrid.currentIndex = newIndex
    }

    function cancelMove() {
        var i = moveFrom
        moving = false
        tileGrid.currentIndex = i
    }

    Connections {
        target: appCore;
        function onModulesLoaded(moduleData) {
            appRoot.moving = false
            appRoot.menuModel = appRoot.applySavedOrder(moduleData)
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
        model: appRoot.tiles ? appRoot.gridModel : []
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
            readonly property bool endSlot: modelData.__endSlot === true
            // Move mode: the picked-up tile, and the tile it would land in front of.
            readonly property bool picked: appRoot.moving && index === appRoot.moveFrom
            readonly property bool dropTarget: appRoot.moving && current && !picked
            // Normal highlight (filled) only outside move mode.
            readonly property bool lit: current && !appRoot.moving
            z: current ? 1 : 0

            // Insertion marker: where the picked tile will go.
            Rectangle {
                visible: tile.dropTarget
                x: root.sh * 0.004
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(3, root.sw * 0.008)
                height: parent.height * 0.8
                radius: width / 2
                color: root.accentColor
            }

            // END slot (move mode only): drop here to move a tile to the end.
            Rectangle {
                visible: tile.endSlot
                anchors.fill: parent
                anchors.margins: root.sh * 0.018
                radius: root.sh * 0.03
                color: "transparent"
                border.width: Math.max(2, root.sh * (tile.current ? 0.008 : 0.004))
                border.color: tile.current ? root.accentColor : root.tertiaryColor
                opacity: tile.current ? 1.0 : 0.6
                Text {
                    anchors.centerIn: parent
                    text: "END"
                    color: tile.current ? root.accentColor : root.tertiaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.042
                }
            }

            Rectangle {
                id: card
                visible: !tile.endSlot
                anchors.fill: parent
                anchors.margins: root.sh * 0.018
                radius: root.sh * 0.03
                color: tile.lit ? root.accentColor : "transparent"
                border.width: Math.max(2, root.sh * ((tile.lit || tile.dropTarget || tile.picked) ? 0.008 : 0.005))
                border.color: (tile.lit || tile.dropTarget || tile.picked) ? root.accentColor : root.tertiaryColor
                // Picked: shrinks back and fades, like it's been lifted out.
                scale: tile.picked ? 0.88 : (tile.lit ? 1.06 : 1.0)
                opacity: tile.picked ? 0.45 : 1.0
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
                Behavior on opacity { NumberAnimation { duration: 120 } }
                // Drop target slides right to open a gap in front of it.
                transform: Translate {
                    x: tile.dropTarget ? tileGrid.cellWidth * 0.16 : 0
                    Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutQuad } }
                }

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
                        colorizationColor: tile.lit ? root.surfaceColor : root.primaryColor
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
                    color: tile.lit ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: root.sh * 0.042
                }
            }
        }

        Keys.onReturnPressed: {
            if (appRoot.moving) appRoot.dropMove()
            else appRoot.openRow(tileGrid.currentIndex)
        }

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                if (appRoot.moving) appRoot.cancelMove()
                else appRoot.openSettings()
                event.accepted = true
            } else if (event.key === Qt.Key_Menu || event.key === Qt.Key_M) {
                if (appRoot.moving) appRoot.dropMove()
                else appRoot.startMove()
                event.accepted = true
            }
        }
    }

    // Settings button (tiles only), clickable with the pointer. Keyboard and
    // gamepad users keep using Back, as the footer says.
    Rectangle {
        id: settingsButton
        visible: appRoot.tiles && !appRoot.moving
        // Top right, level with the 240-MP title, so the footer hints have
        // the whole bottom line to themselves.
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.rightMargin: root.sw * 0.11
        anchors.topMargin: root.sh * 0.115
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
        text: appRoot.moving
              ? "MOVING " + ((appRoot.menuModel[appRoot.moveFrom] || {}).name || "").toUpperCase() + "  "
                + root.hints.select + ":DROP " + root.hints.back + ":CANCEL"
              : root.hints.back + ":SETTINGS " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
                + (appRoot.tiles ? " " + (root.hints.move || "[M]") + ":MOVE" : "")
        color: root.tertiaryColor;
        font.family: root.globalFont;
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}