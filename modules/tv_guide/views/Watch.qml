import QtQuick
import Components

// A TV Guide channel, live: joins whatever is airing at the point it would be
// at, stops it at its slot end (mpv --end), then carries on with the schedule.
// Blank time (a program shorter than its slot) shows a STAND BY card with a
// countdown. Back returns to the guide.
// CH+/CH- on a remote (or PageUp/PageDown), LB/RB on a pad: change channel,
// with the channel number top-right for a second, like a cable box, over
// black until the new channel's picture comes in. Left: back to the last
// channel. Up: the program info card (with CROP). Down: the mini guide.
// Live TV: no pause, seek or stop; Back returns to the guide.
FocusScope {
    id: watchRoot

    property var navParams: ({})
    signal goBack()

    property int channel: navParams.channel || 0
    property string channelName: navParams.channelName || ""
    property bool announce: true        // show the channel number on the next start
    property int lastChannel: -1        // Left flips back to it

    property var airing: ({})
    property bool playing: false
    property bool standby: false
    // A short gap before the next program (the bumpers that fit didn't fill
    // the break to the second): just a black screen, like the station's
    // dead air, rather than the STAND BY card.
    readonly property bool blackGap: standby && airing.valid === true && airing.blank === true
                                     && (airing.gapMs || 0) <= 300000
    // Waiting for a video to start (no notice, not standing by).
    readonly property bool tuning: !standby && notice === ""
    // …after a channel change: the channel number and name stay up over
    // black until mpv takes over.
    readonly property bool tuningChannel: tuning && announce
    property double now: Date.now()
    property double lastPlayEnd: 0     // never re-air the tail of what just ended
    property int failures: 0
    property string notice: ""

    focus: true

    function fmtTime(ms) {
        var d = new Date(ms)
        var h = d.getHours(), m = d.getMinutes()
        var ap = h >= 12 ? "PM" : "AM"
        h = h % 12
        if (h === 0) h = 12
        return h + ":" + (m < 10 ? "0" : "") + m + " " + ap
    }
    function fmtCountdown(ms) {
        var s = Math.max(0, Math.round(ms / 1000))
        var m = Math.floor(s / 60)
        s = s % 60
        return m + ":" + (s < 10 ? "0" : "") + s
    }

    // Work out what's on now and play it (or stand by until it starts).
    function tune() {
        var t = Math.max(Date.now(), lastPlayEnd)
        var a = tvGuideBackend.airingAt(channel, t)
        airing = a
        if (!a.valid) {
            standby = true
            notice = "NOTHING SCHEDULED"
            retuneTimer.interval = 5000
            retuneTimer.restart()
            return
        }
        if (a.blank) {
            standby = true
            notice = ""
            retuneTimer.interval = Math.max(500, a.slotEnd - Date.now() + 250)
            retuneTimer.restart()
            return
        }
        standby = false
        notice = ""
        // With an EDL the rest of the program (and its bumpers) is one run.
        startTimer.asRun = useEdl && (a.edl || "") !== ""
        // The run's end, not the slot's: blank time left at the end of the
        // slot then shows as black until the next program.
        lastPlayEnd = startTimer.asRun ? a.runEnd : a.playEnd
        startTimer.pending = a
        startTimer.restart()
    }

    // Start again with whatever is on now (a new quality or schedule).
    function retune() {
        var wasPlaying = playing
        playing = false                  // the old player's end is ignored
        retuneTimer.stop()
        startTimer.stop()
        lastPlayEnd = 0
        failures = 0
        tune()
        if (wasPlaying && !startTimer.running) mpvController.stop()
    }
    Connections {   // re-rolled from the phone app
        target: tvGuideBackend
        function onScheduleChanged() { watchRoot.retune() }
    }

    // CH+ / CH-: retune to the next / previous channel (wraps around).
    function changeChannel(delta) {
        var n = tvGuideBackend.channels().length
        if (n < 2) return
        tuneChannel((channel + delta + n) % n)
    }

    function tuneChannel(index) {
        var list = tvGuideBackend.channels()
        if (index < 0 || index >= list.length) return
        if (miniOpen) closeMini()
        var wasPlaying = playing
        playing = false                 // the old player's end is ignored
        retuneTimer.stop()
        startTimer.stop()
        if (index !== channel) lastChannel = channel
        channel = index
        channelName = list[channel].name
        lastPlayEnd = 0
        failures = 0
        announce = true
        channelBadge.flash()
        tune()
        // Nothing to start (stand by): stop the old channel's video.
        // (Starting a new one replaces it by itself.)
        if (wasPlaying && !startTimer.running) mpvController.stop()
    }

    // ── Program info card (Up while watching) ───────────────────────────────
    // Drawn by mpv-status.lua over the video, with AUDIO, SUBTITLE, CROP,
    // QUALITY (a Jellyfin program) and SLEEP buttons: Left / Right pick one,
    // Select presses it. Up / Back
    // close it, and it closes by itself 8 s after the last key.
    property bool infoOpen: false
    property bool infoMenu: false       // its QUALITY menu is open too
    onInfoOpenChanged: if (!infoOpen) infoMenu = false
    readonly property var streamQualities: [
        { id: "480p",  label: "480P" },  { id: "576p", label: "576P" },
        { id: "720p",  label: "720P" },  { id: "1080p", label: "1080P" },
        { id: "auto",  label: "ORIGINAL" } ]

    function showInfo() {
        if (!playing) return
        var a = airing
        var episode = a.bumper ? "" : (a.episode || "")
        if (episode !== "" && episode.toUpperCase() === (a.programTitle || "").toUpperCase()) episode = ""
        mpvController.scriptMessage([ "tvguide-info", JSON.stringify({
            num: "CH " + (channel + 1), name: channelName,
            title: a.programTitle || a.title || "", subtitle: episode,
            start: a.programStart || 0, end: a.programEnd || 0,
            next: a.nextTitle || "", nextTime: a.nextStart ? fmtTime(a.nextStart) : "",
            crop: !mpvController.cropButtonHidden(),
            quality: a.remoteProgram ? tvGuideBackend.streamQualityLabel() : "",
            qualities: streamQualities,
            hint: root.hints.select + ":PRESS  " + root.hints.back + ":CLOSE",
            colors: { bg: String(root.surfaceColor), acc: String(root.accentColor),
                      text: String(root.primaryColor), sec: String(root.secondaryColor),
                      dim: String(root.tertiaryColor) } }) ])
        infoTimer.restart()
    }
    function openInfo() {
        if (!playing) return
        if (miniOpen) closeMini()
        infoOpen = true
        showInfo()
    }
    function closeInfo() {
        if (!infoOpen) return
        infoOpen = false
        infoTimer.stop()
        if (playing) mpvController.scriptMessage([ "tvguide-info-hide" ])
    }
    Timer { id: infoTimer; interval: 8000; onTriggered: watchRoot.closeInfo() }

    // The knob (Main.qml's knobStep asks first): while the card is open a
    // turn steps through its buttons instead of acting as Up / Down; a turn
    // past the first or last button closes it (mpv-status.lua says so with
    // tvguide-info-closed).
    function knobTurn(dir: int): bool {
        if (!infoOpen) return false
        mpvController.scriptMessage([ "tvguide-info-key", dir > 0 ? "knob-right" : "knob-left" ])
        infoTimer.restart()
        return true
    }

    // While open: Left / Right / Select work the buttons, Up / Back close it;
    // other keys close it and carry on as usual.
    function infoKey(event) {
        var k = event.key
        var key = (k === Qt.Key_Left) ? "left" : (k === Qt.Key_Right) ? "right"
                : (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) ? "enter" : ""
        // The QUALITY menu takes Up / Down as well, and Back closes only it.
        if (infoMenu && key === "") {
            key = (k === Qt.Key_Up) ? "up" : (k === Qt.Key_Down) ? "down"
                : (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) ? "back" : ""
            if (key === "back" && event.isAutoRepeat) return true
        }
        if (key !== "") {
            if (!(key === "enter" && event.isAutoRepeat))
                mpvController.scriptMessage([ "tvguide-info-key", key ])
            infoTimer.restart()
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) {
            if (!event.isAutoRepeat) closeInfo()
            return true
        }
        closeInfo()
        return false
    }

    // ── Mini guide (Down while watching) ────────────────────────────────────
    // A strip at the bottom: the channel above, the selected one and the one
    // below, with what's on each. Up / Down move through every channel
    // (wrapping), Select tunes, Back closes. mpv draws it over the video
    // (mpv-status.lua); the QML copy below covers stand by / tuning.
    property bool miniOpen: false
    property int miniSel: 0
    property var miniRows: []
    property double miniNow: Date.now()   // the QML copy's clock
    property bool miniSent: false       // the current mpv has been sent it

    // Same as the guide's grid: the current half hour plus the next two.
    readonly property double miniSlotMs: 30 * 60 * 1000
    property double miniWindowStart: 0
    property var miniSlots: []           // the three column headings

    function fmtClock(ms) {
        var d = new Date(ms)
        var h = d.getHours() % 12
        if (h === 0) h = 12
        var m = d.getMinutes(), s = d.getSeconds()
        return h + ":" + (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

    function buildMiniRows() {
        var list = tvGuideBackend.channels()
        var n = list.length
        if (n === 0) return []
        var idx = n <= 2 ? (n === 1 ? [0] : [0, 1])
                         : [(miniSel - 1 + n) % n, miniSel, (miniSel + 1) % n]
        var t = Date.now()
        var ws = Math.floor(t / miniSlotMs) * miniSlotMs
        var we = ws + 3 * miniSlotMs
        miniWindowStart = ws
        miniSlots = [fmtTime(ws), fmtTime(ws + miniSlotMs), fmtTime(ws + 2 * miniSlotMs)]
        var rows = []
        for (var k = 0; k < idx.length; k++) {
            var i = idx[k]
            var progs = tvGuideBackend.programs(i, ws, we)
            var cells = []
            for (var j = 0; j < progs.length; j++) {
                var p = progs[j]
                var s0 = Math.max(p.start, ws), e0 = Math.min(p.end, we)
                if (e0 <= s0) continue
                cells.push({ l: (s0 - ws) / (we - ws), r: (e0 - ws) / (we - ws),
                             // "<" marks a program that started before this window.
                             title: (p.start < ws ? "< " : "") + (p.title || ""),
                             subtitle: p.subtitle || "",
                             airing: p.start <= t && t < p.end })
            }
            rows.push({ num: String(i + 1), name: list[i].name, cells: cells,
                        sel: i === miniSel, watching: i === channel })
        }
        return rows
    }

    function showMini() {
        miniRows = buildMiniRows()
        if (!playing) return
        miniSent = true
        mpvController.scriptMessage([ "tvguide-mini", JSON.stringify({
            slots: miniSlots,
            hint: root.hints.navigate + ":CHANNEL  " + root.hints.select + ":WATCH  "
                  + root.hints.back + ":CLOSE",
            colors: { bg: String(root.surfaceColor), acc: String(root.accentColor),
                      text: String(root.primaryColor), sec: String(root.secondaryColor),
                      dim: String(root.tertiaryColor) },
            rows: miniRows }) ])
    }

    function openMini() {
        if (tvGuideBackend.channels().length === 0) return
        closeInfo()
        miniSel = channel
        miniOpen = true
        showMini()
    }

    function closeMini() {
        miniOpen = false
        if (playing) mpvController.scriptMessage([ "tvguide-mini-hide" ])
    }

    function moveMini(delta) {
        var n = tvGuideBackend.channels().length
        if (n === 0) return
        miniSel = (miniSel + delta + n) % n
        showMini()
    }

    // While open: Up / Down / Select / Back belong to the mini guide.
    function miniKey(event) {
        var k = event.key
        if (k === Qt.Key_Up) { moveMini(-1); return true }
        if (k === Qt.Key_Down) { moveMini(1); return true }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
            if (event.isAutoRepeat) return true
            var sel = miniSel
            closeMini()
            if (sel !== channel) tuneChannel(sel)
            return true
        }
        if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) {
            if (!event.isAutoRepeat) closeMini()
            return true
        }
        if (k === Qt.Key_Left || k === Qt.Key_Right) return true
        return false                    // CH+/CH- etc. carry on as usual
    }

    Timer {   // keep the clock / what's-on current while it's up
        interval: 20000; repeat: true; running: watchRoot.miniOpen
        onTriggered: watchRoot.showMini()
    }

    function channelDelta(key) {
        if (key === Qt.Key_ChannelUp || key === Qt.Key_PageUp) return 1
        if (key === Qt.Key_ChannelDown || key === Qt.Key_PageDown) return -1
        return 0
    }

    // Play a program + its bumpers as one mpv EDL timeline (no black gap per
    // bumper). If mpv can't play it, fall back to one file at a time.
    property bool useEdl: true

    Component.onCompleted: { channelBadge.flash(); tune() }

    Timer {   // stand-by countdown / clock
        interval: 1000; running: watchRoot.standby; repeat: true
        onTriggered: watchRoot.now = Date.now()
    }
    Timer {   // re-tune when the blank time ends
        id: retuneTimer
        onTriggered: watchRoot.tune()
    }
    // Starting mpv hands over the display immediately on the Pi; let the
    // TUNING frame paint first (same trick as the YouTube player).
    Timer {
        id: startTimer
        interval: 60
        property var pending: ({})
        property bool asRun: false
        onTriggered: {
            var a = pending
            watchRoot.playing = true
            watchRoot.infoOpen = false     // a new mpv starts without the card
            watchRoot.miniSent = false   // a new mpv: the mini guide goes again once it's up
            // mpv-status.lua shows the number top-right and the name top-left
            // for 1 s instead of LOADING.
            var badge = watchRoot.announce
                        ? [ "--script-opts-append=channel-osd=" + (watchRoot.channel + 1),
                            "--script-opts-append=channel-osd-name=" + watchRoot.channelName ] : []
            watchRoot.announce = false
            // Jellyfin streams need the token (local files ignore it).
            var jfToken = a.remote ? tvGuideBackend.jellyfinToken() : ""
            // Volume Leveling (TV Guide setting): even out loud / quiet videos.
            var level = tvGuideBackend.volumeLevelingArgs()
            if (a.remote) level = level.concat(tvGuideBackend.streamArgs())
            if (asRun) {
                // The EDL already starts at the live offset and ends at the
                // program's last bumper.
                mpvController.loadAndPlay(a.edl, 0, 0, -2, [], [], false, -1, 0.0, "",
                                          false, "tvguide", false, [], 0.0, false,
                                          [ "--force-media-title=" + (a.programTitle || a.title),
                                            "--script-opts-append=osc-show-title=yes" ].concat(badge)
                                                                                      .concat(a.cropArgs || [])
                                                                                      .concat(level),
                                          jfToken)
            } else {
                mpvController.loadAndPlay(a.file, a.offsetSec, 0, -2, [], [], false, -1, 0.0, "",
                                          false, "tvguide", false, [], 0.0, false,
                                          [ "--end=" + a.playSec.toFixed(1),
                                            "--force-media-title=" + a.title,
                                            "--script-opts-append=osc-show-title=yes" ].concat(badge)
                                                                                      .concat(a.cropArgsFile || [])
                                                                                      .concat(level),
                                          jfToken)
            }
        }
    }

    Connections {
        target: mpvController
        // The first position report means mpv is listening: (re)send an open
        // mini guide to a player that started after it was opened.
        function onTvguideInfoClosed() {
            watchRoot.infoOpen = false
            infoTimer.stop()
        }
        function onTvguideInfoMenuChanged(open) { watchRoot.infoMenu = open && watchRoot.infoOpen }
        // 240-MWii: a pick in the card's QUALITY menu ("" = the next one, from
        // the phone app). Switch the Jellyfin stream quality and tune in again
        // at the live spot, as a channel change does.
        function onQualityRequested(id) {
            if (!watchRoot.playing || !watchRoot.airing.remoteProgram) return
            if (id === "") tvGuideBackend.cycleStreamQuality()
            else tvGuideBackend.setStreamQuality(id)
            watchRoot.retune()
        }
        function onPositionChanged(ms) {
            if (watchRoot.miniOpen && watchRoot.playing && !watchRoot.miniSent)
                watchRoot.showMini()
        }
        function onPlaybackEnded(finalPositionMs, finalDurationMs, reason) {
            if (!watchRoot.playing) return
            watchRoot.playing = false
            if (reason === "eof") {
                // Reached its slot end (or the end of the file): next program.
                watchRoot.failures = 0
                watchRoot.tune()
            } else if (reason === "failed" && startTimer.asRun) {
                // mpv couldn't play the joined-up run: one file at a time from now on.
                watchRoot.useEdl = false
                watchRoot.lastPlayEnd = 0
                watchRoot.tune()
            } else if (reason === "failed") {
                // Skip a file mpv can't play; give up after a few in a row.
                if (++watchRoot.failures > 3) { watchRoot.goBack(); return }
                watchRoot.lastPlayEnd = watchRoot.airing.slotEnd
                watchRoot.standby = true
                watchRoot.notice = "COULD NOT PLAY THIS PROGRAM"
                retuneTimer.interval = 2500
                retuneTimer.restart()
            } else {
                watchRoot.goBack()       // Back / quit in the player
            }
        }
    }

    // Keys reach mpv through the app on the Pi (same as the other players).
    Keys.onPressed: function(event) {
        if (watchRoot.miniOpen && watchRoot.miniKey(event)) {
            event.accepted = true
            return
        }
        if (watchRoot.infoOpen && watchRoot.infoKey(event)) {
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Up && !event.isAutoRepeat && watchRoot.playing) {
            watchRoot.openInfo()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Left) {
            if (!event.isAutoRepeat && watchRoot.lastChannel >= 0
                    && watchRoot.lastChannel < tvGuideBackend.channels().length)
                watchRoot.tuneChannel(watchRoot.lastChannel)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Down && !watchRoot.miniOpen) {
            if (!event.isAutoRepeat) watchRoot.openMini()
            event.accepted = true
            return
        }
        var delta = watchRoot.channelDelta(event.key)
        if (delta !== 0) {
            if (!event.isAutoRepeat) watchRoot.changeChannel(delta)
            event.accepted = true
            return
        }
        if (!watchRoot.playing) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                retuneTimer.stop()
                startTimer.stop()
                goBack()
                event.accepted = true
            }
            return
        }
        // Live TV: no pause / seek / stop. Back leaves for the guide.
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Back || event.key === Qt.Key_Backspace) {
            if (!event.isAutoRepeat) {
                retuneTimer.stop()
                startTimer.stop()
                watchRoot.playing = false
                mpvController.stop()
                goBack()
            }
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Right || event.key === Qt.Key_Space
                || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
            event.accepted = true
    }

    // ── Stand by / tuning card ──────────────────────────────────────────────
    Rectangle {
        anchors.fill: parent
        color: (watchRoot.blackGap || watchRoot.tuning) ? "black" : root.surfaceColor

        Column {
            visible: (!watchRoot.blackGap && !watchRoot.tuning) || watchRoot.miniOpen
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            // Up out of the way while the mini guide is open.
            anchors.verticalCenterOffset: watchRoot.miniOpen ? -root.sh * 0.2 : 0
            width: root.sw * 0.7
            spacing: root.sh * 0.025

            ScrollText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "CH " + (watchRoot.channel + 1) + "  " + watchRoot.channelName
                color: root.accentColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.04
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: watchRoot.notice !== "" || watchRoot.standby
                text: watchRoot.notice !== "" ? watchRoot.notice : "STAND BY"
                color: root.primaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.07
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: watchRoot.standby && watchRoot.airing.valid === true && watchRoot.airing.blank === true
                text: "UP NEXT AT " + watchRoot.fmtTime(watchRoot.airing.slotEnd || 0) + "\n"
                      + (watchRoot.airing.nextTitle || "") + "\n\n"
                      + watchRoot.fmtCountdown((watchRoot.airing.slotEnd || 0) - watchRoot.now)
                color: root.secondaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.035
            }
        }

        // Channel number top-right and name top-left for a second (mpv draws
        // its own while video is up; these cover tuning and stand by).
        Text {
            id: channelNameBadge
            visible: channelBadge.visible
            text: watchRoot.channelName
            color: "white"
            style: Text.Outline
            styleColor: "black"
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            font.pixelSize: root.sh * 0.065
            elide: Text.ElideRight
            anchors.verticalCenter: channelBadge.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: root.sw * 0.10
            anchors.right: channelBadge.left
            anchors.rightMargin: root.sw * 0.04
        }
        Text {
            id: channelBadge
            // Up for a second after a change, and while the channel tunes in.
            property bool flashing: false
            function flash() { flashing = true; badgeTimer.restart() }
            visible: flashing || (watchRoot.tuningChannel && !watchRoot.miniOpen)
            text: String(watchRoot.channel + 1)
            color: "white"
            style: Text.Outline
            styleColor: "black"
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.12
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: root.sh * 0.09
            anchors.rightMargin: root.sw * 0.10
            Timer { id: badgeTimer; interval: 1000; onTriggered: channelBadge.flashing = false }
        }

        Text {
            visible: !watchRoot.miniOpen && !watchRoot.blackGap && !watchRoot.tuning
            text: root.hints.back + ":GUIDE  DOWN:CHANNELS  LEFT:LAST CH  CH+/CH-:CHANNEL"
            color: root.tertiaryColor
            font.family: root.globalFont
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.bottomMargin: root.sh * 0.1041667
            anchors.leftMargin: root.sw * 0.125
            font.pixelSize: root.sh * 0.0333333
        }

        // Mini guide while nothing is playing (mpv draws it over video):
        // three rows of the guide's grid with its clock and time columns.
        Timer {
            interval: 1000; repeat: true; running: miniGuide.visible
            onTriggered: watchRoot.miniNow = Date.now()
        }
        Rectangle {
            id: miniGuide
            visible: watchRoot.miniOpen && !watchRoot.playing
            readonly property real gridW: root.sw * 0.84
            readonly property real chW: gridW * 0.2
            readonly property real progW: gridW - chW
            readonly property real rowH: root.sh * 0.095
            readonly property real line: Math.max(1, root.sh * 0.003)
            x: root.sw * 0.08
            width: gridW
            height: miniHead.height + miniList.height + miniHint.height
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.sh * 0.07
            color: root.surfaceColor

            Row {
                id: miniHead
                height: root.sh * 0.06
                Rectangle {
                    width: miniGuide.chW; height: miniHead.height
                    color: root.accentColor
                    Text {
                        anchors.centerIn: parent
                        text: watchRoot.fmtClock(watchRoot.miniNow)
                        color: root.surfaceColor
                        font.family: root.globalFont
                        font.pixelSize: root.sh * 0.032
                    }
                }
                Repeater {
                    model: watchRoot.miniSlots
                    delegate: Rectangle {
                        width: miniGuide.progW / 3; height: miniHead.height
                        color: "transparent"
                        border.width: miniGuide.line
                        border.color: root.tertiaryColor
                        Text {
                            anchors.centerIn: parent
                            text: modelData
                            color: root.primaryColor
                            font.family: root.globalFont
                            font.pixelSize: root.sh * 0.032
                        }
                    }
                }
            }

            Column {
                id: miniList
                y: miniHead.height
                Repeater {
                    model: watchRoot.miniRows
                    delegate: Item {
                        id: miniRow
                        width: miniGuide.gridW
                        height: miniGuide.rowH
                        readonly property bool lit: modelData.sel

                        // Channel cell
                        Rectangle {
                            width: miniGuide.chW; height: parent.height
                            color: miniRow.lit ? root.accentColor : "transparent"
                            border.width: miniGuide.line
                            border.color: miniRow.lit ? root.accentColor : root.tertiaryColor
                            Column {
                                anchors.centerIn: parent
                                width: parent.width * 0.9
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData.num
                                    color: miniRow.lit ? root.surfaceColor
                                           : (modelData.watching ? root.accentColor : root.primaryColor)
                                    font.family: root.globalFont
                                    font.pixelSize: root.sh * 0.035
                                }
                                ScrollText {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: modelData.name
                                    color: miniRow.lit ? root.surfaceColor : root.secondaryColor
                                    font.family: root.globalFont
                                    font.capitalization: Font.AllUppercase
                                    font.pixelSize: root.sh * 0.024
                                }
                            }
                        }

                        // Program cells across the 90 minutes
                        Repeater {
                            model: modelData.cells
                            delegate: Rectangle {
                                x: miniGuide.chW + modelData.l * miniGuide.progW
                                width: (modelData.r - modelData.l) * miniGuide.progW
                                height: miniRow.height
                                color: "transparent"
                                border.width: (miniRow.lit && modelData.airing)
                                              ? Math.max(2, root.sh * 0.007) : miniGuide.line
                                border.color: (miniRow.lit && modelData.airing)
                                              ? root.accentColor : root.tertiaryColor
                                clip: true
                                Column {
                                    anchors.fill: parent
                                    anchors.margins: root.sh * 0.01
                                    Text {   // show title: still (episode titles scroll)
                                        elide: Text.ElideRight
                                        width: parent.width
                                        text: modelData.title
                                        color: root.primaryColor
                                        font.family: root.globalFont
                                        font.capitalization: Font.AllUppercase
                                        font.pixelSize: root.sh * 0.03
                                    }
                                    ScrollText {
                                        width: parent.width
                                        visible: modelData.subtitle !== ""
                                        text: modelData.subtitle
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

            Text {
                id: miniHint
                y: miniHead.height + miniList.height
                height: root.sh * 0.05
                verticalAlignment: Text.AlignVCenter
                text: root.hints.navigate + ":CHANNEL  " + root.hints.select + ":WATCH  "
                      + root.hints.back + ":CLOSE"
                color: root.tertiaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.0333333
            }
        }
    }
}
