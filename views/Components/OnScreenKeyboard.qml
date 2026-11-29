import QtQuick

// Remote-friendly text entry: a 10-column key grid driven by the d-pad, the
// pointer (keys are pointerActivate hooks) or a real keyboard.
//
//   text        the current entry
//   accepted()  SEARCH key / Enter on SEARCH
//   canceled()  Back, or Backspace on an empty entry
//
// Real keyboard: printable keys type, Backspace deletes. Arrows/Enter/Escape
// keep their remote meanings, so a USB keyboard and a remote both work.
FocusScope {
    id: osk

    property string text: ""
    property string placeholder: "TYPE TO SEARCH"
    property string acceptLabel: "SEARCH"
    property int maxLength: 80

    signal accepted()
    signal canceled()

    // Rows of keys; w = width in columns (rows add up to 10).
    readonly property var rows: [
        "1234567890".split("").map(function(k) { return { l: k, w: 1 } }),
        "QWERTYUIOP".split("").map(function(k) { return { l: k, w: 1 } }),
        "ASDFGHJKL'".split("").map(function(k) { return { l: k, w: 1 } }),
        "ZXCVBNM-&.".split("").map(function(k) { return { l: k, w: 1 } }),
        [ { l: "SPACE", w: 2, a: "space" }, { l: "DEL", w: 2, a: "del" },
          { l: "CLEAR", w: 2, a: "clear" }, { l: osk.acceptLabel, w: 4, a: "go" } ]
    ]
    readonly property int columns: 10

    // Highlight position, in rows and column units.
    property int r: 1
    property int c: 0

    function keyStart(row, col) {
        var s = 0, keys = rows[row]
        for (var i = 0; i < keys.length; i++) {
            if (col < s + keys[i].w) return s
            s += keys[i].w
        }
        return 0
    }
    function keyAt(row, col) {
        var s = 0, keys = rows[row]
        for (var i = 0; i < keys.length; i++) {
            if (col < s + keys[i].w) return keys[i]
            s += keys[i].w
        }
        return keys[keys.length - 1]
    }

    function press(k) {
        if (!k) return
        if (k.a === "go") { osk.accepted(); return }
        if (k.a === "del") { text = text.slice(0, -1); return }
        if (k.a === "clear") { text = ""; return }
        type(k.a === "space" ? " " : k.l.toLowerCase())
    }
    function type(ch) {
        if (text.length >= maxLength) return
        if (ch === " " && (text === "" || text.slice(-1) === " ")) return
        text += ch
    }

    Keys.onUpPressed:    r = (r + rows.length - 1) % rows.length
    Keys.onDownPressed:  r = (r + 1) % rows.length
    Keys.onLeftPressed: {
        var s = keyStart(r, c)
        c = s > 0 ? keyStart(r, s - 1) : keyStart(r, columns - 1)
    }
    Keys.onRightPressed: {
        var k = keyAt(r, c), s = keyStart(r, c)
        c = (s + k.w < columns) ? s + k.w : 0
    }
    Keys.onReturnPressed: press(keyAt(r, c))
    Keys.onEnterPressed:  press(keyAt(r, c))
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Back) {
            osk.canceled(); event.accepted = true
        } else if (event.key === Qt.Key_Backspace) {
            if (text.length > 0) text = text.slice(0, -1)
            else osk.canceled()
            event.accepted = true
        } else if (event.key === Qt.Key_Space) {
            type(" "); event.accepted = true
        } else if (event.text.length === 1 && event.text.charCodeAt(0) > 32
                   && !(event.modifiers & Qt.ControlModifier)) {
            type(event.text); event.accepted = true
        }
    }

    // --- entry field ---
    Rectangle {
        id: field
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.sh * 0.075
        color: "transparent"
        border.width: Math.max(2, root.sh * 0.005)
        border.color: root.accentColor
        radius: root.sh * 0.01
        clip: true

        Text {
            id: entry
            anchors.verticalCenter: parent.verticalCenter
            // Keep the end (where you're typing) visible on long entries.
            x: Math.min(root.sw * 0.015, field.width - width - root.sw * 0.04)
            text: osk.text !== "" ? osk.text : osk.placeholder
            color: osk.text !== "" ? root.primaryColor : root.tertiaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            font.pixelSize: root.sh * 0.042
        }
        Rectangle {
            visible: osk.activeFocus
            anchors.verticalCenter: parent.verticalCenter
            x: osk.text !== "" ? entry.x + entry.width + root.sw * 0.004 : entry.x
            width: Math.max(2, root.sw * 0.004)
            height: root.sh * 0.045
            color: root.accentColor
            SequentialAnimation on opacity {
                loops: Animation.Infinite
                NumberAnimation { to: 0; duration: 500 }
                NumberAnimation { to: 1; duration: 500 }
            }
        }
    }

    // --- keys ---
    Column {
        id: keyRows
        anchors.top: field.bottom
        anchors.topMargin: root.sh * 0.025
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: root.sh * 0.008

        Repeater {
            model: osk.rows
            delegate: Row {
                id: keyRow
                readonly property int rowIndex: index
                readonly property var keys: modelData
                spacing: 0

                Repeater {
                    model: keyRow.keys
                    delegate: Item {
                        id: keyCell
                        readonly property int start: {
                            var s = 0
                            for (var i = 0; i < index; i++) s += keyRow.keys[i].w
                            return s
                        }
                        readonly property bool current: osk.r === keyRow.rowIndex
                                                        && osk.keyStart(osk.r, osk.c) === start
                        width: keyRows.width / osk.columns * modelData.w
                        height: root.sh * 0.07

                        function pointerHover() { osk.r = keyRow.rowIndex; osk.c = start }
                        function pointerActivate() { pointerHover(); osk.press(modelData) }

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: root.sh * 0.005
                            radius: root.sh * 0.01
                            color: keyCell.current ? root.accentColor : "transparent"
                            border.width: Math.max(1, root.sh * 0.003)
                            border.color: keyCell.current ? root.accentColor : root.tertiaryColor

                            Text {
                                anchors.centerIn: parent
                                text: modelData.l
                                color: keyCell.current ? root.surfaceColor : root.primaryColor
                                font.family: root.globalFont
                                font.pixelSize: root.sh * (modelData.w > 1 ? 0.033 : 0.042)
                            }
                        }
                    }
                }
            }
        }
    }

    implicitHeight: field.height + root.sh * 0.025 + keyRows.height
}
