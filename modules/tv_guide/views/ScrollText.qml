import QtQuick

// One line of text that scrolls when it doesn't fit its width: a pause, then
// it scrolls left in a loop — the end is followed by four spaces and the
// start again, until it's back where it began — then pauses and goes round
// again. Text that fits just sits still (aligned by horizontalAlignment).
Item {
    id: st

    property string text: ""
    property alias color: label.color
    property alias font: label.font
    property int horizontalAlignment: Text.AlignLeft
    property bool running: true                    // false: hold at the start
    property real speed: root.sh * 0.08            // pixels per second

    readonly property string gap: "    "
    readonly property real overflow: Math.max(0, Math.ceil(single.implicitWidth - width))
    // How far one lap is: the text plus the gap (the second copy then sits
    // exactly where the first one started).
    readonly property real lap: label.implicitWidth - single.implicitWidth

    implicitHeight: label.implicitHeight
    clip: true

    Text {   // the text once, for measuring
        id: single
        visible: false
        text: st.text
        font: label.font
    }

    Text {
        id: label
        property real shift: 0
        anchors.verticalCenter: parent.verticalCenter
        text: st.overflow > 0 ? st.text + st.gap + st.text : st.text
        x: st.overflow > 0 ? -shift
           : st.horizontalAlignment === Text.AlignHCenter ? (st.width - implicitWidth) / 2
           : st.horizontalAlignment === Text.AlignRight ? st.width - implicitWidth
           : 0
    }

    // New text or a new width: start over from the beginning.
    onOverflowChanged: restart()
    onTextChanged: restart()
    function restart() {
        label.shift = 0
        if (marquee.running) marquee.restart()
    }

    SequentialAnimation {
        id: marquee
        running: st.overflow > 0 && st.running && st.visible && st.width > 0
        loops: Animation.Infinite
        onRunningChanged: if (!running) label.shift = 0

        PauseAnimation { duration: 1500 }
        NumberAnimation {
            target: label; property: "shift"
            from: 0; to: st.lap
            duration: Math.max(400, st.lap / Math.max(1, st.speed) * 1000)
        }
        // Back at the start (the second copy is where the first began).
        PropertyAction { target: label; property: "shift"; value: 0 }
    }
}
