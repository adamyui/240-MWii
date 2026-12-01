import QtQuick
import Components

// Season landing — season context + episode list. Reached from ItemShow;
// selecting an episode opens Item.qml.
FocusScope {
    id: seasonRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var item: navParams.item || {}                 // the season
    property string seriesId: navParams.seriesId || item.seriesId || ""
    property string showTitle: navParams.showTitle || item.grandparentTitle || ""
    property string libraryName: navParams.libraryName || ""

    property var episodes: []
    property bool isLoading: false

    // Focus rows: 0 = play button, 1 = episode list
    property int focusRow: 0

    // 240-MWii: poster beside the details (and, on show/season pages, a
    // horizontal strip of tiles moved with Left/Right).
    readonly property bool tiled: root.tilesUI

    Connections {
        target: jellyfinBackend

        function onEpisodesLoaded(loadedItems) {
            seasonRoot.isLoading = false
            seasonRoot.episodes = loadedItems
            if (loadedItems.length > 0) {
                var restore = (navListState.currentIndex !== undefined) ? navListState.currentIndex : 0
                episodeList.currentIndex = Math.min(restore, loadedItems.length - 1)
                if (navListState.focusRow === 1) focusRow = 1
                episodeList.positionViewAtIndex(episodeList.currentIndex, ListView.Contain)
            }
        }

        function onErrorOccurred(msg) {
            seasonRoot.isLoading = false
            console.log("[Jellyfin Season] Error: " + msg)
        }
    }

    Component.onCompleted: {
        isLoading = true
        focusRow = 0
        if (seriesId && item.itemId) jellyfinBackend.load_episodes(seriesId, item.itemId)
    }

    focus: true

    // Resume in-progress → first unwatched → first.
    function playBestEpisode() {
        if (episodes.length === 0) return
        var target = null
        for (var i = 0; i < episodes.length; i++) {
            if (episodes[i].viewOffset > 0) { target = episodes[i]; break }
        }
        if (!target) {
            for (var j = 0; j < episodes.length; j++) {
                if (!episodes[j].played) { target = episodes[j]; break }
            }
        }
        if (!target) target = episodes[0]
        seasonRoot.navigateTo("Item.qml", { item: target, libraryName: libraryName }, {})
    }

    Keys.onUpPressed: {
        if (focusRow === 0) {
            if (!tiled) episodeList.currentIndex = episodes.length-1
            focusRow = 1
        } else {
            if (episodes.length === 0) return
            if (focusRow === 1) {
                if (!tiled && episodeList.currentIndex > 0) episodeList.currentIndex--
                else focusRow = 0
            }
        }
        episodeList.positionViewAtIndex(episodeList.currentIndex, ListView.Contain)
    }
    Keys.onDownPressed: {
        if (focusRow === 0) {
            episodeList.currentIndex = 0
            if (episodes.length > 0) focusRow = 1
        } else {
            if (episodes.length === 0) return
            if (tiled) focusRow = 0
            else if (episodeList.currentIndex < episodes.length - 1) episodeList.currentIndex++
            else episodeList.currentIndex = focusRow = 0
        }
        episodeList.positionViewAtIndex(episodeList.currentIndex, ListView.Contain)
    }
    Keys.onLeftPressed: {
        if (!tiled || focusRow !== 1 || episodeList.currentIndex <= 0) return
        episodeList.currentIndex--
        episodeList.positionViewAtIndex(episodeList.currentIndex, ListView.Contain)
    }
    Keys.onRightPressed: {
        if (!tiled || focusRow !== 1 || episodeList.currentIndex >= episodes.length - 1) return
        episodeList.currentIndex++
        episodeList.positionViewAtIndex(episodeList.currentIndex, ListView.Contain)
    }
    Keys.onReturnPressed: {
        if (focusRow === 0) {
            playBestEpisode()
        } else {
            var ep = episodes[episodeList.currentIndex]
            if (!ep) return
            seasonRoot.navigateTo("Item.qml", {
                item: ep,
                libraryName: libraryName
            }, { currentIndex: episodeList.currentIndex, focusRow: 1 })
        }
    }
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        }
    }

    // ---
    // UI
    // ---

    AppBar {
        iconSource: moduleRoot.moduleIcon
        title: moduleRoot.moduleName
        subtitle: libraryName
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    Text {
        visible: isLoading
        text: "LOADING..."
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.centerIn: parent
        font.pixelSize: root.sh * 0.05 //24
    }

    Item {
        visible: !isLoading
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: seasonRoot.tiled ? root.sh * 0.2 : root.sh * 0.25 //120
        anchors.leftMargin: seasonRoot.tiled ? root.sw * 0.1 : root.sw * 0.115625 //74
        width: seasonRoot.tiled ? root.sw * 0.8 : root.sw * 0.76875 //492
        height: seasonRoot.tiled ? root.sh * 0.64 : root.sh * 0.525 //252
        clip: true

        Row {
            id: seasonDetails
            height: root.sh * 0.175 //84
            spacing: root.sw * 0.0375 //24

            // 240-MWii poster
            Rectangle {
                visible: seasonRoot.tiled
                height: parent.height
                width: height / 1.5
                color: Qt.rgba(0, 0, 0, 0.35)
                border.width: Math.max(2, root.sh * 0.004)
                border.color: root.tertiaryColor
                Image {
                    anchors.fill: parent
                    anchors.margins: parent.border.width
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: Math.max(1, Math.round(width))
                    sourceSize.height: Math.max(1, Math.round(height))
                    // jellyfinBackend is a context property: guard it, it's null during teardown.
                    source: (jellyfinBackend && seasonRoot.tiled && item.posterId)
                            ? jellyfinBackend.image_url(item.posterId, item.posterTag || "", 200, 300) : ""
                }
            }

            // PLAY / RSUM button
            Rectangle {
                id: playButton
                function pointerHover() { seasonRoot.focusRow = 0 }
                function pointerActivate() { seasonRoot.focusRow = 0; inputManager.triggerAction("select") }
                color: focusRow === 0 ? root.accentColor : root.surfaceColor
                border.color: focusRow === 0 ? root.accentColor : root.tertiaryColor
                width: root.sw * 0.1875 //120
                height: root.sh * 0.1166667 //56
                border.width: root.sh * 0.003125 //2

                Text {
                    anchors.centerIn: parent
                    text: {
                        for (var i = 0; i < seasonRoot.episodes.length; i++) {
                            if (seasonRoot.episodes[i].viewOffset > 0) return "RSUM ►"
                        }
                        return "PLAY ►"
                    }
                    color: focusRow === 0 ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.05 //24
                }
            }

            Column {
                topPadding: root.sh * 0.0083333 //4
                width: seasonRoot.tiled
                       ? seasonDetails.parent.width - root.sw * 0.1875 - 2 * seasonDetails.spacing
                         - seasonDetails.height / 1.5
                       : root.sw * 0.54375 //348
                spacing: root.sh * 0.0166667 //8

                Text {
                    text: showTitle
                    color: root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    elide: Text.ElideRight
                    width: parent.width
                    font.pixelSize: root.sh * 0.05 //24
                }

                Text {
                    text: {
                        var parts = []
                        if (item.index === 0) parts.push("Specials")
                        else if (item.index) parts.push("SEASON " + item.index)
                        if (item.year) parts.push(String(item.year))
                        return parts.join(" - ")
                    }
                    color: root.secondaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    elide: Text.ElideRight
                    width: parent.width
                    font.pixelSize: root.sh * 0.0333333 //16
                }
            }
        }

        // Episodes
        Text {
            id: episodeListLabel
            anchors.top: seasonDetails.bottom
            text: "Episodes:"
            color: root.secondaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            anchors.topMargin: root.sh * 0.0145833 //7
            leftPadding: root.sw * 0.009375 //6
            rightPadding: root.sw * 0.009375 //6
            font.pixelSize: root.sh * 0.0291667 //14
        }

        ListView {
            id: episodeList
            model: episodes
            orientation: seasonRoot.tiled ? ListView.Horizontal : ListView.Vertical
            // Width of one strip tile, from the strip height and artwork shape.
            readonly property real tileWidth:
                (height - root.sh * 0.098) / 0.5625 + root.sh * 0.024 + root.sh * 0.016
            // The page owns the keys, so the pointer picks rows through these.
            function pointerHover(i) { seasonRoot.focusRow = 1; currentIndex = i }
            function pointerClick(i) { pointerHover(i); inputManager.triggerAction("select") }
            anchors.top: episodeListLabel.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: root.sh * 0.0145833 //7
            height: seasonRoot.tiled ? root.sh * 0.36 : root.sh * 0.2916667 //140
            clip: true

            delegate: Item {
                width: seasonRoot.tiled ? episodeList.tileWidth : episodeList.width
                height: seasonRoot.tiled ? episodeList.height : root.sh * 0.0583333 //28

                PosterTile {
                    visible: seasonRoot.tiled
                    anchors.fill: parent
                    current: episodeList.currentIndex === index && focusRow === 1
                    title: (modelData.index ? "E" + modelData.index + ": " : "") + (modelData.title || "")
                    dimmed: modelData.played === true
                    progress: (modelData.duration > 0 && modelData.viewOffset > 0) ? modelData.viewOffset / modelData.duration : 0
                    imageSource: (jellyfinBackend && seasonRoot.tiled && modelData.thumbId) ? jellyfinBackend.image_url(modelData.thumbId, modelData.thumbTag || "", 320, 180) : ""
                }

                Item {
                    id: textClip
                    visible: !seasonRoot.tiled
                    width: Math.min(rowText.implicitWidth, episodeList.width)
                    height: parent.height
                    clip: true

                    Rectangle {
                        color: root.accentColor
                        anchors.fill: rowText
                        visible: episodeList.currentIndex === index && focusRow === 1
                    }

                    Text {
                        id: rowText
                        text: {
                            var s = (modelData.parentIndex != null) ? ("S" + modelData.parentIndex) : ""
                            var e = modelData.index ? ("E" + modelData.index) : ""
                            var prefix = (s || e) ? (s + e + ": ") : ""
                            return prefix + (modelData.title || "")
                        }
                        color: (episodeList.currentIndex === index && focusRow === 1)
                               ? root.surfaceColor : root.primaryColor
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
                        running: !seasonRoot.tiled && (episodeList.currentIndex === index) &&
                                 (focusRow === 1) &&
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
