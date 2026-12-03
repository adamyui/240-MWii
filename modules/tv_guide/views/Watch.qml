import QtQuick
import Components

// A TV Guide channel, live: joins whatever is airing at the point it would be
// at, stops it at its slot end (mpv --end), then carries on with the schedule.
// Blank time (a program shorter than its slot) shows a STAND BY card with a
// countdown. Back returns to the guide.
// CH+/CH- on a remote (or PageUp/PageDown), LB/RB on a pad: change channel,
// with the channel number top-right for a second, like a cable box.
FocusScope {
    id: watchRoot

    property var navParams: ({})
    signal goBack()

    property int channel: navParams.channel || 0
    property string channelName: navParams.channelName || ""
    property bool announce: true        // show the channel number on the next start

    property var airing: ({})
    property bool playing: false
    property bool standby: false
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
        lastPlayEnd = startTimer.asRun ? a.programEnd : a.playEnd
        startTimer.pending = a
        startTimer.restart()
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

    // ── Mini guide (Down while watching) ────────────────────────────────────
    // A strip at the bottom: the channel above, the selected one and the one
    // below, with what's on each. Up / Down move through every channel
    // (wrapping), Select tunes, Back closes. mpv draws it over the video
    // (mpv-status.lua); the QML copy below covers stand by / tuning.
    property bool miniOpen: false
    property int miniSel: 0
    property var miniRows: []
    property string miniClock: ""
    property bool miniSent: false       // the current mpv has been sent it

    function fmtShort(ms) {
        var d = new Date(ms)
        var h = d.getHours() % 12, m = d.getMinutes()
        return (h === 0 ? 12 : h) + ":" + (m < 10 ? "0" : "") + m
    }

    function buildMiniRows() {
        var list = tvGuideBackend.channels()
        var n = list.length
        if (n === 0) return []
        var idx = n <= 2 ? (n === 1 ? [0] : [0, 1])
                         : [(miniSel - 1 + n) % n, miniSel, (miniSel + 1) % n]
        var t = Date.now(), rows = []
        for (var k = 0; k < idx.length; k++) {
            var i = idx[k]
            var a = tvGuideBackend.airingAt(i, t)
            var title = "", time = ""
            if (!a.valid) {
                title = "NOTHING SCHEDULED"
            } else if (a.blank) {
                title = "STAND BY" + (a.nextTitle ? "  NEXT: " + a.nextTitle : "")
            } else {
                title = a.programTitle || a.title || ""
                time = fmtShort(a.programStart) + "-" + fmtShort(a.programEnd)
            }
            rows.push({ num: String(i + 1), name: list[i].name, title: title, time: time,
                        sel: i === miniSel, watching: i === channel })
        }
        return rows
    }

    function showMini() {
        miniRows = buildMiniRows()
        miniClock = fmtTime(Date.now())
        if (!playing) return
        miniSent = true
        mpvController.scriptMessage([ "tvguide-mini", JSON.stringify({
            header: "TV GUIDE",
            clock: miniClock,
            hint: root.hints.navigate + ":CHANNELS  " + root.hints.select + ":WATCH  "
                  + root.hints.back + ":CLOSE",
            colors: { bg: String(root.surfaceColor), acc: String(root.accentColor),
                      text: String(root.primaryColor), dim: String(root.tertiaryColor) },
            rows: miniRows }) ])
    }

    function openMini() {
        if (tvGuideBackend.channels().length === 0) return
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
            watchRoot.miniSent = false   // a new mpv: the mini guide goes again once it's up
            // mpv-status.lua shows the number top-right and the name top-left
            // for 1 s instead of LOADING.
            var badge = watchRoot.announce
                        ? [ "--script-opts-append=channel-osd=" + (watchRoot.channel + 1),
                            "--script-opts-append=channel-osd-name=" + watchRoot.channelName ] : []
            watchRoot.announce = false
            // Jellyfin streams need the token (local files ignore it).
            var jfToken = a.remote ? tvGuideBackend.jellyfinToken() : ""
            if (asRun) {
                // The EDL already starts at the live offset and ends at the
                // program's last bumper.
                mpvController.loadAndPlay(a.edl, 0, 0, -2, [], [], false, -1, 0.0, "",
                                          false, "", false, [], 0.0, false,
                                          [ "--force-media-title=" + (a.programTitle || a.title),
                                            "--script-opts-append=osc-show-title=yes" ].concat(badge),
                                          jfToken)
            } else {
                mpvController.loadAndPlay(a.file, a.offsetSec, 0, -2, [], [], false, -1, 0.0, "",
                                          false, "", false, [], 0.0, false,
                                          [ "--end=" + a.playSec.toFixed(1),
                                            "--force-media-title=" + a.title,
                                            "--script-opts-append=osc-show-title=yes" ].concat(badge),
                                          jfToken)
            }
        }
    }

    Connections {
        target: mpvController
        // The first position report means mpv is listening: (re)send an open
        // mini guide to a player that started after it was opened.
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
        var map = {}
        map[Qt.Key_Escape] = "ESC"; map[Qt.Key_Back] = "ESC"; map[Qt.Key_Backspace] = "BS"
        map[Qt.Key_Up] = "UP"; map[Qt.Key_Down] = "DOWN"
        map[Qt.Key_Left] = "LEFT"; map[Qt.Key_Right] = "RIGHT"
        map[Qt.Key_Space] = "SPACE"; map[Qt.Key_Return] = "ENTER"; map[Qt.Key_Enter] = "ENTER"
        if (map[event.key] !== undefined) {
            mpvController.sendKey(map[event.key])
            event.accepted = true
        }
    }

    // ── Stand by / tuning card ──────────────────────────────────────────────
    Rectangle {
        anchors.fill: parent
        color: root.surfaceColor

        Column {
            anchors.centerIn: parent
            width: root.sw * 0.7
            spacing: root.sh * 0.025

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: "CH " + (watchRoot.channel + 1) + "  " + watchRoot.channelName
                color: root.accentColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.04
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: watchRoot.notice !== "" ? watchRoot.notice
                      : (watchRoot.standby ? "STAND BY" : "TUNING...")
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
            function flash() { visible = true; badgeTimer.restart() }
            visible: false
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
            Timer { id: badgeTimer; interval: 1000; onTriggered: channelBadge.visible = false }
        }

        Text {
            visible: !watchRoot.miniOpen
            text: root.hints.back + ":GUIDE  DOWN:CHANNELS  CH+/CH-:CHANNEL"
            color: root.tertiaryColor
            font.family: root.globalFont
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.bottomMargin: root.sh * 0.1041667
            anchors.leftMargin: root.sw * 0.125
            font.pixelSize: root.sh * 0.0333333
        }

        // Mini guide while nothing is playing (mpv draws it over video).
        Rectangle {
            id: miniGuide
            visible: watchRoot.miniOpen && !watchRoot.playing
            x: root.sw * 0.08
            width: root.sw * 0.84
            height: miniHeader.height + miniList.height + miniFooter.height
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.sh * 0.07
            color: root.surfaceColor
            border.color: root.tertiaryColor
            border.width: 1

            Item {
                id: miniHeader
                width: parent.width
                height: root.sh * 0.064
                Text {
                    text: "TV GUIDE"
                    color: root.accentColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.042
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: root.sw * 0.016
                }
                Text {
                    text: watchRoot.miniClock
                    color: root.primaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.042
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: root.sw * 0.016
                }
                Rectangle {
                    color: root.tertiaryColor
                    height: 2
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: root.sw * 0.016
                    anchors.rightMargin: root.sw * 0.016
                }
            }

            Column {
                id: miniList
                y: miniHeader.height
                width: parent.width
                Repeater {
                    model: watchRoot.miniRows
                    delegate: Item {
                        width: miniList.width
                        height: root.sh * 0.072
                        property color fg: modelData.sel ? root.surfaceColor : root.primaryColor
                        property color fg2: modelData.sel ? root.surfaceColor : root.tertiaryColor
                        Rectangle {
                            visible: modelData.sel
                            color: root.accentColor
                            anchors.fill: parent
                            anchors.margins: 2
                            anchors.leftMargin: root.sw * 0.008
                            anchors.rightMargin: root.sw * 0.008
                        }
                        Text {
                            id: miniNum
                            x: root.sw * 0.016
                            width: root.sh * 0.042 * 2.4
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.num
                            color: modelData.sel ? root.surfaceColor
                                   : (modelData.watching ? root.accentColor : root.primaryColor)
                            font.family: root.globalFont
                            font.pixelSize: root.sh * 0.042
                        }
                        Text {
                            x: miniNum.x + miniNum.width
                            width: parent.width * 0.31 - root.sw * 0.016
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name
                            elide: Text.ElideRight
                            color: parent.fg
                            font.family: root.globalFont
                            font.capitalization: Font.AllUppercase
                            font.pixelSize: root.sh * 0.042
                        }
                        Text {
                            x: miniNum.x + miniNum.width + parent.width * 0.31
                            width: miniTime.x - x - root.sw * 0.016
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.title
                            elide: Text.ElideRight
                            color: parent.fg2
                            font.family: root.globalFont
                            font.capitalization: Font.AllUppercase
                            font.pixelSize: root.sh * 0.042
                        }
                        Text {
                            id: miniTime
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.right: parent.right
                            anchors.rightMargin: root.sw * 0.016
                            text: modelData.time
                            color: parent.fg2
                            font.family: root.globalFont
                            font.pixelSize: root.sh * 0.042
                        }
                    }
                }
            }

            Text {
                id: miniFooter
                y: miniHeader.height + miniList.height
                height: root.sh * 0.056
                verticalAlignment: Text.AlignVCenter
                x: root.sw * 0.016
                text: root.hints.navigate + ":CHANNELS  " + root.hints.select + ":WATCH  "
                      + root.hints.back + ":CLOSE"
                color: root.tertiaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.034
            }
        }
    }
}
