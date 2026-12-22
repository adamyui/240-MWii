import QtQuick
import Components

// 240-MWii TV Guide: preview of what's airing on the highlighted channel, a
// time header for the next 90 minutes, and channel rows that scroll slowly
// and endlessly. Up/Down pick a channel (scrolling pauses), Select watches it.
// Left/Right look ahead in time (half an hour per press, up to 24 hours);
// Move pressed twice re-rolls every channel's schedule; the other Move
// button (Y after X, N after M) re-rolls one with no commercials.
FocusScope {
    id: guideRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var channels: []
    property int highlighted: 0
    property bool loading: true
    property string errorMessage: ""
    property string scanText: ""

    property double now: Date.now()
    // The current half hour plus the next two, moved ahead by timeOffset
    // half hours when the user looks ahead.
    readonly property double slotMs: 30 * 60 * 1000
    readonly property int maxTimeOffset: 48
    property int timeOffset: 0
    readonly property double windowStart: Math.floor(now / slotMs) * slotMs + timeOffset * slotMs
    readonly property double windowEnd: windowStart + 3 * slotMs
    onWindowStartChanged: refreshPrograms()

    property var programsByChannel: []
    property var nowInfo: ({})
    property string previewUrl: ""

    // Scrolling rows
    readonly property real rowH: root.sh * 0.11
    readonly property int visibleRows: 3
    property real scrollY: 0
    property bool scrollPaused: false

    focus: true

    // ── helpers ─────────────────────────────────────────────────────────────
    function fmtTime(ms) {
        var d = new Date(ms)
        var h = d.getHours(), m = d.getMinutes()
        var ap = h >= 12 ? "PM" : "AM"
        h = h % 12
        if (h === 0) h = 12
        return h + ":" + (m < 10 ? "0" : "") + m + " " + ap
    }
    function fmtClock(ms) {
        var d = new Date(ms)
        var h = d.getHours() % 12
        if (h === 0) h = 12
        var m = d.getMinutes(), s = d.getSeconds()
        return h + ":" + (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

    function refreshPrograms() {
        if (loading || channels.length === 0) return
        var list = []
        for (var i = 0; i < channels.length; i++)
            list.push(fitWindow(tvGuideBackend.programs(i, windowStart, windowEnd)))
        programsByChannel = list
        refreshNow()
    }
    // The programs as boxes in the window: ds/de where each box is drawn,
    // as/ae when it counts as airing. Without commercials programs end at
    // any minute, so a box with only a minute or two in the window (the end
    // of one at the left edge, say) would be a sliver: it's folded into the
    // box next to it instead.
    function fitWindow(progs) {
        var out = []
        for (var i = 0; i < progs.length; i++) {
            var p = progs[i]
            var s = Math.max(p.start, windowStart), e = Math.min(p.end, windowEnd)
            if (e <= s) continue
            out.push({ start: p.start, end: p.end, title: p.title, subtitle: p.subtitle,
                       block: p.block, ds: s, de: e, as: p.start, ae: p.end })
        }
        var minMs = 4 * 60 * 1000
        for (var k = 0; k < out.length && out.length > 1; ) {
            var b = out[k]
            if (b.de - b.ds >= minMs) { k++; continue }
            var n = k + 1 < out.length ? out[k + 1] : out[k - 1]
            n.ds = Math.min(n.ds, b.ds); n.de = Math.max(n.de, b.de)
            n.as = Math.min(n.as, b.as); n.ae = Math.max(n.ae, b.ae)
            out.splice(k, 1)
        }
        return out
    }
    function refreshNow() {
        if (loading || channels.length === 0) return
        nowInfo = tvGuideBackend.airingAt(highlighted, Date.now())
    }

    function onGuideReady() {
        loading = false
        errorMessage = ""
        channels = tvGuideBackend.channels()
        highlighted = Math.max(0, Math.min(highlighted, channels.length - 1))
        refreshPrograms()
        previewUrl = ""
        previewDelay.restart()
    }

    function highlight(i) {
        if (channels.length === 0) return
        highlighted = (i + channels.length) % channels.length
        pauseScroll()
        refreshNow()
        previewUrl = ""
        previewDelay.restart()
    }

    function pauseScroll() {
        scrollPaused = true
        resumeScroll.restart()
    }

    // Bring the highlighted channel's row to the top of the list.
    function showHighlighted() {
        var cycle = channels.length * rowH
        if (cycle <= 0) return
        var target = highlighted * rowH
        // Go the short way round the loop.
        if (target - scrollY > cycle / 2) target -= cycle
        if (scrollY - target > cycle / 2) target += cycle
        scrollAnim.to = target
        scrollAnim.restart()
    }

    function shiftTime(delta) {
        var t = Math.max(0, Math.min(maxTimeOffset, timeOffset + delta))
        if (t === timeOffset) return
        timeOffset = t
        pauseScroll()
    }

    // First press asks. Within 5 s, the same button again re-rolls; the other
    // Move button (Y after X, X after Y; N after M) re-rolls with no
    // commercials: each channel's videos back to back. `label` is the button
    // pressed, as "[X]".
    property bool rerollArmed: false
    property string rerollLabel: ""
    property string banner: ""
    function rerollPressed(label) {
        if (loading || channels.length === 0) return
        if (!rerollArmed) {
            if (label === "[N]") return          // N only answers the prompt
            var alt = label === "[M]" ? "[N]"
                    : label === root.hints.move ? root.hints.move_alt : root.hints.move
            rerollArmed = true
            rerollLabel = label
            banner = "PRESS " + label + " AGAIN FOR A NEW SCHEDULE\n"
                   + "PRESS " + alt + " FOR ONE WITH NO COMMERCIALS"
            bannerTimer.interval = 5000
            bannerTimer.restart()
            return
        }
        rerollArmed = false
        var noAds = label !== rerollLabel
        tvGuideBackend.reroll(noAds)
        refreshPrograms()
        previewUrl = ""
        previewDelay.restart()
        banner = noAds ? "NEW SCHEDULE - NO COMMERCIALS!" : "NEW SCHEDULE!"
        bannerTimer.interval = 2000
        bannerTimer.restart()
    }
    function dayLabel(ms) {
        var d = new Date(ms), t = new Date(now)
        if (d.toDateString() === t.toDateString()) return "TODAY"
        t.setDate(t.getDate() + 1)
        if (d.toDateString() === t.toDateString()) return "TMRW"
        return ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"][d.getDay()]
    }

    function openChannel(i) {
        if (i < 0 || i >= channels.length) return
        navigateTo("Watch.qml", { channel: i, channelName: channels[i].name },
                   { highlighted: i })
    }

    // ── backend ─────────────────────────────────────────────────────────────
    Component.onCompleted: {
        if (navListState.highlighted !== undefined) highlighted = navListState.highlighted
        tvGuideBackend.start()   // rescans; only new files get measured
        tvGuideBackend.startMusic()
    }
    // Stopped before a channel plays (or the guide closes): one player at a
    // time can have the sound card.
    Component.onDestruction: tvGuideBackend.stopMusic()

    // Guide music: a short note on screen for a volume change (only when the
    // re-roll prompt isn't up).
    function musicNote(text, ms) {
        if (rerollArmed) return
        banner = text
        bannerTimer.interval = ms
        bannerTimer.restart()
    }
    function musicVolume(delta) {
        musicNote("MUSIC VOLUME " + tvGuideBackend.musicVolumeStep(delta), 1500)
    }
    // Remote volume / next / previous keys and LT / RT arrive as mpv keys
    // (no video is playing here, so they're the music's).
    Connections {
        target: inputManager
        ignoreUnknownSignals: true
        function onMpvKeyRequested(key) {
            if (key === "VOLUME_UP") guideRoot.musicVolume(5)
            else if (key === "VOLUME_DOWN") guideRoot.musicVolume(-5)
            else if (key === "NEXT") tvGuideBackend.musicSkip(1)
            else if (key === "PREV") tvGuideBackend.musicSkip(-1)
        }
    }

    Connections {
        target: tvGuideBackend
        function onReadyChanged() { if (tvGuideBackend.ready) guideRoot.onGuideReady() }
        function onScheduleChanged() { guideRoot.refreshPrograms() }   // re-rolled from the phone app
        function onScanProgress(done, total) {
            guideRoot.scanText = "READING VIDEO LENGTHS " + done + " / " + total
        }
        function onErrorOccurred(message) {
            guideRoot.loading = false
            guideRoot.errorMessage = message
        }
        function onPreviewReady(channel, url) {
            if (channel === guideRoot.highlighted) guideRoot.previewUrl = url
        }
    }

    // ── timers ──────────────────────────────────────────────────────────────
    Timer {   // clock + "now" info
        interval: 1000; running: true; repeat: true
        property int ticks: 0
        onTriggered: {
            guideRoot.now = Date.now()
            if (++ticks % 5 === 0) guideRoot.refreshNow()
        }
    }
    Timer {   // a new frame of what's airing, every 10 s
        interval: 10000; running: !guideRoot.loading && guideRoot.errorMessage === ""; repeat: true
        onTriggered: tvGuideBackend.requestPreview(guideRoot.highlighted)
    }
    Timer {   // after a channel change, wait for the highlight to settle
        id: previewDelay
        interval: 600
        onTriggered: tvGuideBackend.requestPreview(guideRoot.highlighted)
    }
    Timer {   // slow endless scroll: one row every ~5 s
        interval: 40; repeat: true
        running: !guideRoot.loading && guideRoot.channels.length > 0 && !guideRoot.scrollPaused
                 && !scrollAnim.running
        onTriggered: {
            var cycle = guideRoot.channels.length * guideRoot.rowH
            var y = guideRoot.scrollY + guideRoot.rowH * 0.008
            guideRoot.scrollY = y >= cycle ? y - cycle : y
        }
    }
    Timer {
        id: bannerTimer
        onTriggered: { guideRoot.banner = ""; guideRoot.rerollArmed = false }
    }
    Timer {
        id: resumeScroll
        interval: 10000
        onTriggered: guideRoot.scrollPaused = false
    }
    NumberAnimation {
        id: scrollAnim
        target: guideRoot; property: "scrollY"
        duration: 300; easing.type: Easing.OutQuad
        onFinished: {
            var cycle = guideRoot.channels.length * guideRoot.rowH
            if (cycle > 0) guideRoot.scrollY = ((guideRoot.scrollY % cycle) + cycle) % cycle
        }
    }

    // ── keys ────────────────────────────────────────────────────────────────
    Keys.onUpPressed:   { highlight(highlighted - 1); showHighlighted() }
    Keys.onDownPressed: { highlight(highlighted + 1); showHighlighted() }
    Keys.onReturnPressed: openChannel(highlighted)
    Keys.onLeftPressed:  shiftTime(-1)
    Keys.onRightPressed: shiftTime(1)
    Keys.onPressed: function(event) {
        // RB / LB (and a remote's CH+ / CH-): next / previous guide-music song.
        if (event.key === Qt.Key_ChannelUp || event.key === Qt.Key_ChannelDown) {
            if (!event.isAutoRepeat) tvGuideBackend.musicSkip(event.key === Qt.Key_ChannelUp ? 1 : -1)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Menu || event.key === Qt.Key_M || event.key === Qt.Key_N) {
            // A pad's Move press carries its button's printed label as text
            // ("X" / "Y"); a remote's Menu key has none.
            var label = event.key === Qt.Key_M ? "[M]"
                      : event.key === Qt.Key_N ? "[N]"
                      : event.text !== "" ? "[" + event.text.toUpperCase() + "]"
                      : root.hints.move
            if (!event.isAutoRepeat) rerollPressed(label)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        }
    }

    // ── layout ──────────────────────────────────────────────────────────────
    readonly property real marginLeft: root.sw * 0.08
    readonly property real gridW: root.sw * 0.84
    readonly property real chW: gridW * 0.2
    readonly property real progW: gridW - chW

    AppBar {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
        iconSource: moduleRoot.moduleIcon
        title: moduleRoot.moduleName
    }

    // Loading / error
    Text {
        visible: guideRoot.loading || guideRoot.errorMessage !== ""
        anchors.centerIn: parent
        width: root.sw * 0.76
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: guideRoot.errorMessage !== "" ? guideRoot.errorMessage
              : (guideRoot.scanText !== "" ? guideRoot.scanText : "LOADING...")
        color: guideRoot.errorMessage !== "" ? root.secondaryColor : root.tertiaryColor
        font.family: root.globalFont
        font.capitalization: Font.AllUppercase
        font.pixelSize: root.sh * 0.04
    }

    Item {
        id: body
        visible: !guideRoot.loading && guideRoot.errorMessage === ""
        anchors.fill: parent

        // ── preview + now playing ──────────────────────────────────────────
        Rectangle {
            id: preview
            x: guideRoot.marginLeft
            y: root.sh * 0.19
            height: root.sh * 0.26
            width: height * 4 / 3
            color: Qt.rgba(0, 0, 0, 0.5)
            border.width: Math.max(2, root.sh * 0.005)
            border.color: root.accentColor

            Image {
                id: previewImg
                anchors.fill: parent
                anchors.margins: parent.border.width
                source: guideRoot.previewUrl
                visible: status === Image.Ready
                cache: false
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
            }
            Text {
                visible: !previewImg.visible
                anchors.centerIn: parent
                width: parent.width * 0.9
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: guideRoot.nowInfo.blank ? "STAND BY" : "TUNING..."
                color: root.tertiaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.035
            }
        }

        Column {
            x: preview.x + preview.width + root.sw * 0.03
            y: preview.y
            width: guideRoot.marginLeft + guideRoot.gridW - x
            spacing: root.sh * 0.01

            ScrollText {
                width: parent.width
                text: guideRoot.channels.length > 0
                      ? "CH " + (guideRoot.highlighted + 1) + "  " + guideRoot.channels[guideRoot.highlighted].name
                      : ""
                color: root.accentColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.033
            }
            Text {   // show title: still (episode titles scroll)
                elide: Text.ElideRight
                width: parent.width
                text: guideRoot.nowInfo.valid
                      ? (guideRoot.nowInfo.blank ? "STAND BY" : guideRoot.nowInfo.show) : ""
                color: root.primaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.045
            }
            ScrollText {
                width: parent.width
                visible: guideRoot.nowInfo.valid && !guideRoot.nowInfo.blank
                         && guideRoot.nowInfo.episode !== guideRoot.nowInfo.show
                text: guideRoot.nowInfo.episode || ""
                color: root.secondaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.03
            }
            Text {
                visible: guideRoot.nowInfo.valid === true
                text: guideRoot.nowInfo.valid
                      ? guideRoot.fmtTime(guideRoot.nowInfo.programStart) + " - " + guideRoot.fmtTime(guideRoot.nowInfo.programEnd) : ""
                color: root.secondaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.03
            }
            // How far into the program we are
            Rectangle {
                visible: guideRoot.nowInfo.valid === true
                width: parent.width
                height: Math.max(4, root.sh * 0.012)
                color: "transparent"
                border.width: 1
                border.color: root.tertiaryColor
                Rectangle {
                    height: parent.height
                    color: root.accentColor
                    width: !guideRoot.nowInfo.valid ? 0 : parent.width * Math.max(0, Math.min(1,
                           (guideRoot.now - guideRoot.nowInfo.programStart)
                           / Math.max(1, guideRoot.nowInfo.programEnd - guideRoot.nowInfo.programStart)))
                }
            }
            ScrollText {
                width: parent.width
                visible: guideRoot.nowInfo.valid === true && (guideRoot.nowInfo.nextTitle || "") !== ""
                text: "NEXT " + (guideRoot.nowInfo.valid ? guideRoot.fmtTime(guideRoot.nowInfo.nextStart) : "")
                      + ": " + (guideRoot.nowInfo.nextTitle || "")
                color: root.tertiaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.028
            }
        }

        // ── time header ────────────────────────────────────────────────────
        Row {
            id: header
            x: guideRoot.marginLeft
            y: root.sh * 0.475
            height: root.sh * 0.06

            Rectangle {
                width: guideRoot.chW; height: header.height
                color: root.accentColor
                Text {
                    anchors.centerIn: parent
                    // Looking ahead: which day the window is on instead of the clock.
                    text: guideRoot.timeOffset > 0 ? "< " + guideRoot.dayLabel(guideRoot.windowStart)
                                                   : guideRoot.fmtClock(guideRoot.now)
                    color: root.surfaceColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.032
                }
            }
            Repeater {
                model: 3
                delegate: Rectangle {
                    width: guideRoot.progW / 3; height: header.height
                    color: "transparent"
                    border.width: Math.max(1, root.sh * 0.003)
                    border.color: root.tertiaryColor
                    Text {
                        anchors.centerIn: parent
                        text: guideRoot.fmtTime(guideRoot.windowStart + index * guideRoot.slotMs)
                        color: root.primaryColor
                        font.family: root.globalFont
                        font.pixelSize: root.sh * 0.032
                    }
                }
            }
        }

        // ── channel rows (endless slow scroll) ────────────────────────────
        Item {
            id: rowsArea
            x: guideRoot.marginLeft
            y: header.y + header.height
            width: guideRoot.gridW
            height: guideRoot.rowH * guideRoot.visibleRows
            clip: true

            Repeater {
                // Enough copies of the channel list to loop seamlessly.
                model: guideRoot.channels.length === 0 ? 0
                       : guideRoot.channels.length
                         * (Math.ceil(guideRoot.visibleRows / guideRoot.channels.length) + 1)
                delegate: Item {
                    id: row
                    readonly property int ch: index % guideRoot.channels.length
                    readonly property bool lit: ch === guideRoot.highlighted
                    readonly property var progs: guideRoot.programsByChannel[ch] || []
                    width: rowsArea.width
                    height: guideRoot.rowH
                    y: index * guideRoot.rowH - guideRoot.scrollY

                    // Pointer: hovering a row picks it, clicking watches it.
                    function pointerHover() { if (!row.lit) guideRoot.highlight(row.ch) }
                    function pointerActivate() { guideRoot.openChannel(row.ch) }

                    // Channel cell
                    Rectangle {
                        width: guideRoot.chW; height: parent.height
                        color: row.lit ? root.accentColor : "transparent"
                        border.width: Math.max(1, root.sh * 0.003)
                        border.color: row.lit ? root.accentColor : root.tertiaryColor
                        Column {
                            anchors.centerIn: parent
                            width: parent.width * 0.9
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: String(row.ch + 1)
                                color: row.lit ? root.surfaceColor : root.primaryColor
                                font.family: root.globalFont
                                font.pixelSize: root.sh * 0.035
                            }
                            ScrollText {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: guideRoot.channels[row.ch] ? guideRoot.channels[row.ch].name : ""
                                color: row.lit ? root.surfaceColor : root.secondaryColor
                                font.family: root.globalFont
                                font.capitalization: Font.AllUppercase
                                font.pixelSize: root.sh * 0.024
                            }
                        }
                    }

                    // Program cells across the 90-minute window
                    Repeater {
                        model: row.progs
                        delegate: Rectangle {
                            readonly property double s: modelData.ds
                            readonly property double e: modelData.de
                            readonly property bool airing: modelData.as <= guideRoot.now
                                                           && guideRoot.now < modelData.ae
                            visible: e > s
                            x: guideRoot.chW + (s - guideRoot.windowStart)
                               / (guideRoot.windowEnd - guideRoot.windowStart) * guideRoot.progW
                            width: Math.max(0, (e - s) / (guideRoot.windowEnd - guideRoot.windowStart) * guideRoot.progW)
                            height: row.height
                            color: "transparent"
                            border.width: (row.lit && airing) ? Math.max(2, root.sh * 0.007)
                                                              : Math.max(1, root.sh * 0.003)
                            border.color: (row.lit && airing) ? root.accentColor : root.tertiaryColor
                            clip: true
                            Column {
                                anchors.fill: parent
                                anchors.margins: root.sh * 0.01
                                Text {   // show title: still (episode titles scroll)
                                    elide: Text.ElideRight
                                    width: parent.width
                                    // "<" marks a program that started before this window.
                                    text: (modelData.start < guideRoot.windowStart ? "< " : "") + modelData.title
                                    color: root.primaryColor
                                    font.family: root.globalFont
                                    font.capitalization: Font.AllUppercase
                                    font.pixelSize: root.sh * 0.03
                                }
                                ScrollText {
                                    width: parent.width
                                    visible: (modelData.subtitle || "") !== ""
                                    text: modelData.subtitle || ""
                                    color: root.secondaryColor
                                    font.family: root.globalFont
                                    font.capitalization: Font.AllUppercase
                                    font.pixelSize: root.sh * 0.022
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Re-roll prompt / confirmation, over the channel rows.
    Rectangle {
        visible: guideRoot.banner !== ""
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.sh * 0.64
        width: bannerText.implicitWidth + root.sw * 0.06
        height: bannerText.implicitHeight + root.sh * 0.04
        color: root.surfaceColor
        border.width: Math.max(2, root.sh * 0.005)
        border.color: root.accentColor
        Text {
            id: bannerText
            anchors.centerIn: parent
            horizontalAlignment: Text.AlignHCenter
            text: guideRoot.banner
            color: root.primaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            font.pixelSize: root.sh * 0.035
        }
    }

    Text {
        text: root.hints.back + ":BACK " + root.hints.navigate + ":CH " + root.hints.change + ":TIME "
              + root.hints.select + ":WATCH " + root.hints.move + ":RE-ROLL"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}
