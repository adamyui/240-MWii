import QtQuick

// 240-MWii: a blocky Wi-Fi signal icon — four stepped bars, filled up to
// the signal strength, hollow above it. Not connected: all hollow with a
// pixel X over the tall end; connecting: the bars fill in turn; Wi-Fi off:
// hollow and dimmed.
Item {
    id: icon

    property int strength: 0            // signal, 0-100
    property bool connected: false
    property bool connecting: false
    property bool radioOn: true
    property color color: root.primaryColor
    property color dimColor: root.tertiaryColor

    // Bars lit: 75+ → 4, 50+ → 3, 30+ → 2, else 1 while connected.
    readonly property int level: !connected ? 0
                               : strength >= 75 ? 4 : strength >= 50 ? 3 : strength >= 30 ? 2 : 1
    property int sweep: 0
    readonly property int shown: connecting ? sweep : level

    // One "pixel": the icon is 11 px wide (4 bars of 2 with 1 between) and
    // 8 tall.
    readonly property real px: Math.max(1, Math.round(height / 8))
    width: px * 11
    height: root.sh * 0.0333

    opacity: radioOn ? 1 : 0.5

    Repeater {
        model: 4
        Rectangle {
            x: index * 3 * icon.px
            width: icon.px * 2
            height: icon.px * (2 + index * 2)
            y: icon.px * 8 - height
            color: index < icon.shown ? icon.color : "transparent"
            border.width: index < icon.shown ? 0 : Math.max(1, Math.round(icon.px / 2))
            border.color: icon.dimColor
        }
    }

    // Pixel X (3x3) at the top left when not connected.
    Repeater {
        model: (!icon.connected && !icon.connecting) ? [0, 2, 4, 6, 8] : []
        Rectangle {
            x: (modelData % 3) * icon.px
            y: Math.floor(modelData / 3) * icon.px
            width: icon.px
            height: icon.px
            color: icon.color
        }
    }

    Timer {
        interval: 300
        repeat: true
        running: icon.connecting && icon.visible
        onTriggered: icon.sweep = (icon.sweep + 1) % 5
        onRunningChanged: icon.sweep = 0
    }
}
