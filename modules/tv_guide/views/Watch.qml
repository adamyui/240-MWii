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
        var list = tvGuideBackend.channels()
        if (list.length < 2) return
        var wasPlaying = playing
        playing = false                 // the old player's end is ignored
        retuneTimer.stop()
        startTimer.stop()
        channel = (channel + delta + list.length) % list.length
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
            // mpv-status.lua shows this top-right for 1 s instead of LOADING.
            var badge = watchRoot.announce
                        ? [ "--script-opts-append=channel-osd=" + (watchRoot.channel + 1) ] : []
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

        // Channel number, top-right for a second (mpv draws its own while
        // video is up; this one covers tuning and stand by).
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
            anchors.topMargin: root.sh * 0.07
            anchors.rightMargin: root.sw * 0.07
            Timer { id: badgeTimer; interval: 1000; onTriggered: channelBadge.visible = false }
        }

        Text {
            text: root.hints.back + ":GUIDE  CH+/CH-:CHANNEL"
            color: root.tertiaryColor
            font.family: root.globalFont
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.bottomMargin: root.sh * 0.1041667
            anchors.leftMargin: root.sw * 0.125
            font.pixelSize: root.sh * 0.0333333
        }
    }
}
