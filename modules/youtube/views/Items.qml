import QtQuick
import Components

FocusScope {
    id: itemsRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    focus: true
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        } else if (errorMessage === "" && typedSearchStart(event)) {
            event.accepted = true
        }
    }

    // Type-to-search: a letter or digit from a keyboard (a remote's built-in
    // keyboard or USB) opens Search with it already typed.
    function typedSearchStart(event) {
        if (event.text.length !== 1 || !/[A-Za-z0-9]/.test(event.text)) return false
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return false
        navigateTo("Search.qml", { typed: true, navListState: { query: event.text } },
                   { currentIndex: itemList.currentIndex })
        return true
    }


    property var items: []
    property bool isLoading: false
    property string errorMessage: ""

    // The subscriptions/playlists files and the watch-later/history files are
    // local reads, so this menu builds synchronously — isLoading exists only
    // for pattern parity with the other modules.
    //
    // The module loads when either youtube_subscriptions.txt or
    // youtube_playlists.txt is usable; each file only gates its own entries.
    Component.onCompleted: {
        var subsStatus = youtubeBackend.check_subscriptions()
        var plStatus = youtubeBackend.check_playlists()
        var rec = youtubeBackend.check_recommended()

        // 240-MWii: a signed-in account (cookies file) makes Recommended the
        // first row, and the module opens straight into it. Without one, a
        // Sign In row explains how; the menu no longer needs the
        // subscriptions/playlists files to open.
        if (rec.signedIn || !subsStatus.ok && !plStatus.ok && !subsStatus.fileExists && !plStatus.fileExists) {
            var acct = []
            if (rec.signedIn) acct.push("Recommended")
            acct.push("Search")
            if (subsStatus.ok) acct.push("Subscriptions", "Channels")
            if (plStatus.ok) acct.push("Playlists")
            if (youtubeBackend.getWatchLater().length > 0) acct.push("Watch Later")
            if (youtubeBackend.getHistory().length > 0) acct.push("History")
            acct.push(rec.signedIn ? "Sign In Again" : "Sign In")
            items = acct
            var r = navListState.currentIndex !== undefined ? navListState.currentIndex : 0
            itemList.currentIndex = Math.min(r, Math.max(0, items.length - 1))
            // First entry into the module (no saved list state): go straight to
            // Recommended. Back from there returns to this menu.
            if (rec.signedIn && navListState.currentIndex === undefined)
                Qt.callLater(function() {
                    itemsRoot.navigateTo("Subscriptions.qml", { mode: "recommended" }, { currentIndex: 0 })
                })
            return
        }
        if (!subsStatus.ok && !plStatus.ok) {
            // A file that exists but failed its check has the more actionable
            // error; with no files at all, point at both options.
            if (subsStatus.fileExists)
                errorMessage = subsStatus.error
            else if (plStatus.fileExists)
                errorMessage = plStatus.error
            else
                errorMessage = "REQUIRED FILES NOT FOUND\n\n"
                             + "ADD YOUTUBE_SUBSCRIPTIONS.TXT OR YOUTUBE_PLAYLISTS.TXT\n\n"
                             + "PLEASE SEE THE WIKI FOR DETAILS"
            return
        }
        var list = ["Search"]
        if (subsStatus.ok)
            list.push("Subscriptions", "Channels")
        if (plStatus.ok)
            list.push("Playlists")
        if (youtubeBackend.getWatchLater().length > 0)
            list.push("Watch Later")
        if (youtubeBackend.getHistory().length > 0)
            list.push("History")
        list.push("Sign In")
        items = list
        var restore = navListState.currentIndex !== undefined ? navListState.currentIndex : 0
        itemList.currentIndex = Math.min(restore, Math.max(0, itemList.count - 1))
        itemList.positionViewAtIndex(itemList.currentIndex, ListView.Contain)
    }

    // ---
    // UI
    // ---

    AppBar {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
        iconSource: moduleRoot.moduleIcon
        title: moduleRoot.moduleName
    }

    // Loading / Error states
    Text {
        visible: isLoading
        text: "LOADING..."
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.centerIn: parent
        font.pixelSize: root.sh * 0.05 //24
    }
    Text {
        visible: !isLoading && errorMessage !== ""
        text: errorMessage
        color: root.secondaryColor
        font.family: root.globalFont
        anchors.centerIn: parent
        width: root.sw * 0.76875 //492 — long guidance lines wrap instead of clipping offscreen
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
        font.pixelSize: root.sh * 0.05 //24
    }

    // List
    TileGrid {
        id: itemList
        model: itemsRoot.items
        tileColumns: 3
        tileImageAspect: 0   // text tiles
        visible: !isLoading && errorMessage === ""
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: tiled ? root.sh * 0.2 : root.sh * 0.25
        anchors.leftMargin: tiled ? root.sw * 0.1 : root.sw * 0.115625
        width: tiled ? root.sw * 0.8 : root.sw * 0.76875
        height: tiled ? root.sh * 0.64 : root.sh * 0.525
        clip: true
        focus: true

        delegate: Item {
            width: itemList.cellWidth
            height: itemList.cellHeight

            PosterTile {
                visible: itemList.tiled
                anchors.fill: parent
                current: itemList.currentIndex === index
                title: modelData
            }

            Rectangle {
                color: root.accentColor
                anchors.fill: label
                visible: !itemList.tiled && itemList.currentIndex === index
            }

            Text {
                id: label
                visible: !itemList.tiled
                text: modelData
                color: itemList.currentIndex === index ? root.surfaceColor : root.primaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.05
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: root.sw * 0.009375
                rightPadding: root.sw * 0.009375
                topPadding: root.sh * 0.0041667
                bottomPadding: root.sh * 0.00625
            }
        }

        Keys.onReturnPressed: {
            var selected = itemsRoot.items[itemList.currentIndex]
            if (!selected)
                return
            var state = { currentIndex: itemList.currentIndex }
            if (selected === "Recommended")
                navigateTo("Subscriptions.qml", { mode: "recommended" }, state)
            else if (selected === "Search")
                navigateTo("Search.qml", {}, state)
            else if (selected === "Sign In" || selected === "Sign In Again")
                navigateTo("SignIn.qml", {}, state)
            else if (selected === "Subscriptions")
                navigateTo("Subscriptions.qml", { mode: "feed" }, state)
            else if (selected === "Channels")
                navigateTo("Channels.qml", {}, state)
            else if (selected === "Playlists")
                navigateTo("Playlists.qml", {}, state)
            else if (selected === "Watch Later")
                navigateTo("Subscriptions.qml", { mode: "watchlater" }, state)
            else if (selected === "History")
                navigateTo("Subscriptions.qml", { mode: "history" }, state)
        }
        Keys.onLeftPressed: gridLeft()
        Keys.onRightPressed: gridRight()
        Keys.onUpPressed: {
            if (count === 0 || gridUp()) return
            if (currentIndex > 0) currentIndex--
            else currentIndex = count - 1
        }
        Keys.onDownPressed: {
            if (count === 0 || gridDown()) return
            if (currentIndex < count - 1) currentIndex++
            else currentIndex = 0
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
