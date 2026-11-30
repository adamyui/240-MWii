import QtQuick
import Components

FocusScope {
    id: itemsRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})
    property string folderPath: navParams.folderPath || localFilesBackend.mediaRoot()
    property string folderName: navParams.folderName || ""
    readonly property bool hideExtensions: {
        var v = appCore.get_setting(moduleRoot.moduleId, "hide_extensions")
        return v === true || v === "ON"
    }

    function displayName(item) {
        if (item.isFolder) return item.name + "/"
        if (!hideExtensions) return item.name
        var dot = item.name.lastIndexOf(".")
        return dot > 0 ? item.name.substring(0, dot) : item.name
    }

    signal navigateTo(string path, var params, var listState)
    signal goBack()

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
        subtitle: folderName !== "" ? folderName : ""
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    // Empty state
    Column {
        anchors.centerIn: parent
        spacing: root.sh * 0.0333333 //16
        visible: fileList.count === 0
        Text {
            text: "No items found"
            color: root.secondaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            horizontalAlignment: Text.AlignHCenter
            anchors.horizontalCenter: parent.horizontalCenter
            font.pixelSize: root.sh * 0.05 //24
        }
        Text {
            text: "Please add items in the local files media directory"
            color: root.tertiaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            horizontalAlignment: Text.AlignHCenter
            anchors.horizontalCenter: parent.horizontalCenter
            font.pixelSize: root.sh * 0.0333333 //16
        }
    }

    // 240-MWii tile shape for this folder, from its artwork: mostly posters
    // (Movies, TV Shows) → 2:3 posters; mostly stills (episodes, photos) →
    // 16:9; no artwork at all → text tiles.
    property string artMode: "text"
    function pickArtMode(items) {
        var posters = 0, stills = 0
        for (var i = 0; i < items.length; i++) {
            if (!items[i].thumb) continue
            if (items[i].thumbKind === "poster") posters++
            else stills++
        }
        if (posters === 0 && stills === 0) return "text"
        return posters >= stills ? "poster" : "still"
    }

    // File list
    TileGrid {
        id: fileList
        tileColumns: itemsRoot.artMode === "poster" ? 5 : 3
        tileImageAspect: itemsRoot.artMode === "poster" ? 1.5
                       : itemsRoot.artMode === "still" ? 0.5625 : 0
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: tiled ? root.sh * 0.2 : root.sh * 0.25 //120
        anchors.leftMargin: tiled ? root.sw * 0.1 : root.sw * 0.115625 //74
        width: tiled ? root.sw * 0.8 : root.sw * 0.76875 //492
        height: tiled ? root.sh * 0.64 : root.sh * 0.525 //252
        clip: true
        focus: true

        Keys.onLeftPressed: gridLeft()
        Keys.onRightPressed: gridRight()

        Keys.onReturnPressed: {
            var item = model[currentIndex]
            if (!item) return
            if (item.isFolder) {
                navigateTo("Items.qml",
                    { folderPath: item.path, folderName: item.name },
                    { currentIndex: fileList.currentIndex })
            } else {
                navigateTo("Player.qml",
                    { filePath: item.path, title: item.name },
                    { currentIndex: fileList.currentIndex })
            }
        }

        delegate: Item {
            width: fileList.cellWidth
            height: fileList.cellHeight

            PosterTile {
                visible: fileList.tiled
                anchors.fill: parent
                current: fileList.currentIndex === index
                title: itemsRoot.displayName(modelData)
                imageSource: (fileList.tiled && itemsRoot.artMode !== "text" && modelData.thumb)
                             ? modelData.thumb : ""
            }

            Item {
                id: textClip
                visible: !fileList.tiled
                width: Math.min(rowText.implicitWidth, fileList.width)
                height: parent.height
                clip: true

                Rectangle {
                    color: root.accentColor
                    anchors.fill: rowText
                    visible: fileList.currentIndex === index
                }

                Text {
                    id: rowText
                    text: itemsRoot.displayName(modelData)
                    color: fileList.currentIndex === index ? root.surfaceColor : root.primaryColor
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

                SequentialAnimation {
                    running: !fileList.tiled && (fileList.currentIndex === index) &&
                             (rowText.implicitWidth > textClip.width)
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) rowText.x = 0
                    PauseAnimation { duration: 1500 }
                    NumberAnimation {
                        target: rowText; property: "x"
                        to: textClip.width - rowText.implicitWidth
                        duration: Math.abs(to) * 20
                    }
                    PauseAnimation { duration: 2000 }
                    PropertyAction { target: rowText; property: "x"; value: 0 }
                }
            }
        }

        Keys.onUpPressed: {
            if (count === 0 || gridUp()) return
            if (currentIndex > 0) currentIndex--
            else currentIndex = count - 1
            fileList.positionViewAtIndex(fileList.currentIndex, ListView.Contain)
        }
        Keys.onDownPressed: {
            if (count === 0 || gridDown()) return
            if (currentIndex < count - 1) currentIndex++
            else currentIndex = 0
            fileList.positionViewAtIndex(fileList.currentIndex, ListView.Contain)
        }
    }

    Component.onCompleted: {
        var loaded = localFilesBackend.getItems(folderPath)
        itemsRoot.artMode = itemsRoot.pickArtMode(loaded)
        fileList.model = loaded
        if (loaded.length > 0) {
            var restore = (navListState.currentIndex !== undefined) ? navListState.currentIndex : 0
            fileList.currentIndex = Math.min(restore, loaded.length - 1)
            fileList.positionViewAtIndex(fileList.currentIndex, ListView.Contain)
        }
        fileList.forceActiveFocus()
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
