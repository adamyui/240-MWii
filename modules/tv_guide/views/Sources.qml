import QtQuick
import Components

// Settings > TV Guide > TV Guide Sources (opened from ModuleSettings).
// Pick a channel, then switch its SCHEDULE between the half-hour grid and
// cable-style (programs + ~25% ads, starting at any 5 minutes), or add Jellyfin playlists / libraries / folders /
// collections / series / seasons to it (as programs, or as bumpers: filler
// like <Channel>/bumpers/), or remove ones it has. Saved by
// tvGuideBackend (tv_guide_sources.json); the guide rescans next time it opens.
FocusScope {
    id: sourcesRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    // "channels" → "channel" → "browse"
    property string mode: "channels"
    property string channelName: ""
    property var crumbs: []          // browse path: [{ id, type, name }]
    property var rows: []            // what the list shows
    property string status: ""       // loading / error / empty text
    property string toast: ""
    property int armedRemove: -1     // source row waiting for a second press
    property bool addingBumpers: false   // browsing to add bumpers, not programs
    property var savedIndex: ({})    // mode → list index to come back to

    // ── building the rows ───────────────────────────────────────────────────
    function showChannels() {
        mode = "channels"
        status = ""
        var list = tvGuideBackend.channelFolders()
        var r = []
        for (var i = 0; i < list.length; i++) {
            var n = list[i].sources
            var v = n === 0 ? "" : (n + (n === 1 ? " SOURCE" : " SOURCES"))
            if (list[i].cable) v = v === "" ? "CABLE" : v + " · CABLE"
            r.push({ kind: "channel", label: list[i].name, value: v })
        }
        if (r.length === 0)
            status = "NO CHANNELS YET\n\nMAKE ONE FOLDER PER CHANNEL IN THE\nTV GUIDE FOLDER (CHANNELS FOLDER SETTING)"
        setRows(r, savedIndex.channels || 0)
    }

    function showChannel() {
        mode = "channel"
        status = ""
        armedRemove = -1
        var cable = tvGuideBackend.channelStyle(channelName) === "cable"
        var r = [{ kind: "style", label: "SCHEDULE", value: cable ? "CABLE-STYLE" : "HALF-HOUR GRID" },
                 { kind: "add", label: "+ ADD JELLYFIN SOURCE", value: "" },
                 { kind: "addbumpers", label: "+ ADD JELLYFIN BUMPERS", value: "" }]
        var src = tvGuideBackend.sourcesFor(channelName)
        for (var i = 0; i < src.length; i++)
            r.push({ kind: "source", label: src[i].name,
                     value: (src[i].bumpers ? "BUMPERS · " : "") + typeLabel(src[i].type), index: i })
        setRows(r, savedIndex.channel || 0)
    }

    function browse() {
        mode = "browse"
        rows = []
        status = "LOADING..."
        var top = crumbs.length > 0 ? crumbs[crumbs.length - 1] : null
        tvGuideBackend.jellyfinBrowse(top ? top.id : "", top ? top.type : "")
    }

    function setRows(r, index) {
        rows = r
        list.currentIndex = Math.max(0, Math.min(index, r.length - 1))
        list.positionViewAtIndex(list.currentIndex, ListView.Contain)
    }

    function typeLabel(t) {
        switch (t) {
        case "Playlist": return "PLAYLIST"
        case "Series": return "SERIES"
        case "Season": return "SEASON"
        case "BoxSet": return "COLLECTION"
        case "CollectionFolder": case "UserView": return "LIBRARY"
        case "Folder": return "FOLDER"
        case "Episode": return "EPISODE"
        case "Movie": return "MOVIE"
        case "Video": case "MusicVideo": return "VIDEO"
        default: return (t || "").toUpperCase()
        }
    }

    function flash(text) { toast = text; toastTimer.restart() }

    // Ids already on this channel in the list being added to (programs or
    // bumpers), so single episodes / movies show as ADDED while browsing.
    function addedIds() {
        var out = {}
        var src = tvGuideBackend.sourcesFor(channelName)
        for (var i = 0; i < src.length; i++)
            if (!!src[i].bumpers === addingBumpers) out[src[i].id] = true
        return out
    }

    // A single video's source name: episodes keep their series in front.
    function leafName(it) {
        return (it.type === "Episode" && it.info) ? it.info + " · " + it.name : it.name
    }

    Connections {
        target: tvGuideBackend
        function onJellyfinBrowseReady(parentId, items) {
            if (sourcesRoot.mode !== "browse") return
            var top = sourcesRoot.crumbs.length > 0 ? sourcesRoot.crumbs[sourcesRoot.crumbs.length - 1] : null
            if ((top ? top.id : "") !== parentId) return          // an older request
            var r = []
            var added = sourcesRoot.addedIds()
            if (top)
                r.push({ kind: "addhere",
                         label: "+ ADD “" + top.name + "”" + (sourcesRoot.addingBumpers ? " AS BUMPERS" : ""),
                         value: "" })
            for (var i = 0; i < items.length; i++) {
                var it = items[i]
                r.push({ kind: it.isFolder ? "open" : "leaf", label: it.name,
                         value: it.isFolder ? (it.info || sourcesRoot.typeLabel(it.type))
                              : added[it.id] ? "ADDED"
                              : (it.info || sourcesRoot.typeLabel(it.type)),
                         item: it })
            }
            sourcesRoot.status = r.length === 0 ? "NOTHING IN HERE" : ""
            sourcesRoot.setRows(r, top ? 0 : 0)
        }
        function onJellyfinBrowseFailed(parentId, message) {
            if (sourcesRoot.mode !== "browse") return
            sourcesRoot.rows = []
            sourcesRoot.status = message
        }
    }

    Component.onCompleted: showChannels()

    // ── actions ─────────────────────────────────────────────────────────────
    function select() {
        var row = rows[list.currentIndex]
        if (!row) return
        if (mode === "channels") {
            savedIndex.channels = list.currentIndex
            channelName = row.label
            savedIndex.channel = 0
            showChannel()
        } else if (mode === "channel") {
            savedIndex.channel = list.currentIndex
            if (row.kind === "style") {
                var toCable = tvGuideBackend.channelStyle(channelName) !== "cable"
                tvGuideBackend.setChannelStyle(channelName, toCable ? "cable" : "grid")
                flash(toCable ? "CABLE-STYLE: PROGRAMS + ~25% ADS, ANY 5 MIN"
                              : "HALF-HOUR GRID: PROGRAMS START ON :00 / :30")
                showChannel()
            } else if (row.kind === "add" || row.kind === "addbumpers") {
                addingBumpers = row.kind === "addbumpers"
                crumbs = []
                browse()
            } else if (row.kind === "source") {
                if (armedRemove === row.index) {
                    tvGuideBackend.removeSource(channelName, row.index)
                    flash("REMOVED " + row.label.toUpperCase())
                    showChannel()
                } else {
                    armedRemove = row.index
                }
            }
        } else if (mode === "browse") {
            if (row.kind === "addhere") {
                var top = crumbs[crumbs.length - 1]
                tvGuideBackend.addSource(channelName, top.id, top.name, top.type, addingBumpers)
                flash("ADDED " + top.name.toUpperCase() + (addingBumpers ? " AS BUMPERS" : "")
                      + " TO " + channelName.toUpperCase())
                crumbs = []
                savedIndex.channel = 0
                showChannel()
            } else if (row.kind === "leaf") {
                // A single episode / movie: add it and stay here, so several
                // can be picked in a row. Select again on an added one is a no-op.
                if (addedIds()[row.item.id]) {
                    flash("ALREADY ON " + channelName.toUpperCase())
                    return
                }
                tvGuideBackend.addSource(channelName, row.item.id, leafName(row.item),
                                         row.item.type, addingBumpers)
                flash("ADDED " + row.label.toUpperCase() + (addingBumpers ? " AS BUMPER" : "")
                      + " TO " + channelName.toUpperCase())
                var upd = rows.slice()
                var keep = list.currentIndex
                upd[keep] = Object.assign({}, row, { value: "ADDED" })
                setRows(upd, keep)
            } else if (row.kind === "open") {
                var c = crumbs.slice()
                c.push({ id: row.item.id, type: row.item.type, name: row.item.name })
                crumbs = c
                browse()
            }
        }
    }

    function back() {
        if (mode === "browse") {
            if (crumbs.length > 0) {
                var c = crumbs.slice()
                c.pop()
                crumbs = c
                browse()            // up one level (the library list at the top)
                return
            }
            showChannel()
        } else if (mode === "channel") {
            showChannels()
        } else {
            sourcesRoot.goBack()
        }
    }

    // ── layout ──────────────────────────────────────────────────────────────
    AppBar {
        iconSource: "../../../assets/images/settings.svg"
        title: "Settings"
        subtitle: sourcesRoot.mode === "channels" ? "TV GUIDE SOURCES"
                : sourcesRoot.mode === "channel" ? "SOURCES / " + sourcesRoot.channelName.toUpperCase()
                // Browsing Jellyfin: name the channel being added to (the
                // "+ ADD “folder”" row already names the current folder).
                : sourcesRoot.channelName.toUpperCase()
                  + (sourcesRoot.addingBumpers ? " / ADD BUMPERS" : " / ADD SOURCE")
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
    }

    ListView {
        id: list
        model: sourcesRoot.rows
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.25
        anchors.leftMargin: root.sw * 0.115625
        width: root.sw * 0.76875
        height: root.sh * 0.525
        clip: true
        focus: true

        onCurrentIndexChanged: sourcesRoot.armedRemove = -1

        Keys.onUpPressed: {
            if (count === 0) return
            currentIndex = currentIndex > 0 ? currentIndex - 1 : count - 1
            positionViewAtIndex(currentIndex, ListView.Contain)
        }
        Keys.onDownPressed: {
            if (count === 0) return
            currentIndex = currentIndex < count - 1 ? currentIndex + 1 : 0
            positionViewAtIndex(currentIndex, ListView.Contain)
        }
        Keys.onReturnPressed: sourcesRoot.select()
        Keys.onRightPressed: {
            // Right opens folders / channels too (not add or remove).
            var row = sourcesRoot.rows[currentIndex]
            if (row && (row.kind === "open" || row.kind === "channel" || row.kind === "style")) sourcesRoot.select()
        }
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace
                || event.key === Qt.Key_Back || event.key === Qt.Key_Left) {
                sourcesRoot.back()
                event.accepted = true
            }
        }

        delegate: Item {
            width: list.width
            height: root.sh * 0.0583333
            property bool sel: list.currentIndex === index
            property bool armed: modelData.kind === "source" && sourcesRoot.armedRemove === modelData.index

            Rectangle {
                anchors.fill: parent
                color: parent.sel ? root.accentColor : "transparent"
            }
            Text {
                id: labelText
                text: parent.armed ? "PRESS AGAIN TO REMOVE" : modelData.label
                color: parent.sel ? root.surfaceColor
                       : (modelData.kind === "leaf" ? root.tertiaryColor : root.primaryColor)
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.05
                elide: Text.ElideRight
                width: parent.width - valueText.width - root.sw * 0.03
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: root.sw * 0.009375
                topPadding: root.sh * 0.0041667
                bottomPadding: root.sh * 0.00625
            }
            Text {
                id: valueText
                text: (modelData.value || "")
                      + ((modelData.kind === "open" || modelData.kind === "channel") ? "  ►" : "")
                color: parent.sel ? root.surfaceColor : root.tertiaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.0333333
                anchors.right: parent.right
                anchors.rightMargin: root.sw * 0.009375
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    // Loading / error / empty message
    Text {
        visible: sourcesRoot.status !== ""
        text: sourcesRoot.status
        color: root.secondaryColor
        font.family: root.globalFont
        font.pixelSize: root.sh * 0.0375
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        width: root.sw * 0.7
        anchors.horizontalCenter: parent.horizontalCenter
        y: sourcesRoot.rows.length > 0 ? root.sh * 0.62 : root.sh * 0.42
    }

    // "ADDED …" / "REMOVED …" confirmation
    Rectangle {
        visible: sourcesRoot.toast !== ""
        color: root.accentColor
        width: toastText.implicitWidth + root.sw * 0.04
        height: toastText.implicitHeight + root.sh * 0.02
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.sh * 0.16
        Text {
            id: toastText
            anchors.centerIn: parent
            text: sourcesRoot.toast
            color: root.surfaceColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.0333333
        }
        Timer { id: toastTimer; interval: 2500; onTriggered: sourcesRoot.toast = "" }
    }

    Text {
        text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select
              + (sourcesRoot.mode === "browse" ? ":OPEN / ADD" : sourcesRoot.mode === "channel" ? ":ADD / REMOVE" : ":SELECT")
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667
        anchors.leftMargin: root.sw * 0.125
        font.pixelSize: root.sh * 0.0333333
    }
}
