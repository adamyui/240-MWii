import QtQuick

// One line of text that scrolls when it doesn't fit its width: a pause,
// a slow scroll to the end, a pause, back to the start, and again — the
// same marquee the poster tiles use. Text that fits just sits still
// (aligned by horizontalAlignment).
Item {
    id: st

    property alias text: label.text
    property alias color: label.color
    property alias font: label.font
    property int horizontalAlignment: Text.AlignLeft
    property bool running: true                    // false: hold at the start
    property real speed: root.sh * 0.08            // pixels per second

    readonly property real overflow: Math.max(0, Math.ceil(label.implicitWidth - width))

    implicitHeight: label.implicitHeight
    clip: true

    Text {
        id: label
        property real shift: 0
        anchors.verticalCenter: parent.verticalCenter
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
            from: 0; to: st.overflow
            duration: Math.max(400, st.overflow / Math.max(1, st.speed) * 1000)
        }
        PauseAnimation { duration: 1500 }
        NumberAnimation {
            target: label; property: "shift"
            to: 0; duration: 350; easing.type: Easing.InOutQuad
        }
    }
}
