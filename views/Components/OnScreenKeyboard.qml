import QtQuick

// Remote-friendly text entry: a 10-column key grid driven by the d-pad, the
// pointer (keys are pointerActivate hooks) or a real keyboard.
//
//   text        the current entry
//   accepted()  SEARCH key / Enter on SEARCH
//   canceled()  Back, or Backspace on an empty entry
//   exact       true for passwords: lower case, capitals and every symbol
//               (ABC / #+= keys switch the layer), shown and typed exactly
//
// Real keyboard (a remote's built-in keyboard or USB): printable keys type,
// Backspace deletes, Enter right after typing submits. Arrows and Back keep
// their remote meanings, so the grid and a keyboard can be mixed freely.
FocusScope {
    id: osk

    property string text: ""
    property string placeholder: "TYPE TO SEARCH"
    property string acceptLabel: "SEARCH"
    property int maxLength: 80
    property bool exact: false
    // exact mode: 0 lower case, 1 capitals, 2 symbols
    property int keyLayer: 0   // (not `layer`: Item.layer is built in)

    signal accepted()
    signal canceled()

    function chars(s) { return s.split("").map(function(k) { return { l: k, w: 1 } }) }
    readonly property var exactLayers: [
        [ "1234567890", "qwertyuiop", "asdfghjkl@", "zxcvbnm-_." ],
        [ "1234567890", "QWERTYUIOP", "ASDFGHJKL@", "ZXCVBNM-_." ],
        [ "!#$%^&*()~", "-`=+[]{}\\|", ";:'\",.<>/?", "1234567890" ]
    ]
    readonly property var exactRows: exactLayers[keyLayer].map(chars).concat([[
        { l: keyLayer === 1 ? "abc" : "ABC", w: 2, a: "shift" },
        { l: keyLayer === 2 ? "abc" : "#+=", w: 2, a: "sym" },
        { l: "SPACE", w: 2, a: "space" }, { l: "DEL", w: 1, a: "del" },
        { l: osk.acceptLabel, w: 3, a: "go" } ]])

    // Rows of keys; w = width in columns (rows add up to 10).
    readonly property var rows: exact ? exactRows : [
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
        if (k.a === "shift") { keyLayer = keyLayer === 1 ? 0 : 1; return }
        if (k.a === "sym") { keyLayer = keyLayer === 2 ? 0 : 2; return }
        type(k.a === "space" ? " " : (exact ? k.l : k.l.toLowerCase()))
    }
    function type(ch) {
        if (text.length >= maxLength) return
        if (!exact && ch === " " && (text === "" || text.slice(-1) === " ")) return
        text += ch
    }

    // True right after typing on a physical keyboard (a remote's built-in
    // keyboard, a USB keyboard): Enter then submits, like any search box.
    // Using the arrows or the pointer on the key grid turns it off again, so
    // Enter/OK presses the highlighted on-screen key.
    property bool typedPhysically: false
    onRChanged: typedPhysically = false
    onCChanged: typedPhysically = false

    function moveUp()    { r = (r + rows.length - 1) % rows.length }
    function moveDown()  { r = (r + 1) % rows.length }
    function moveLeft() {
        var s = keyStart(r, c)
        c = s > 0 ? keyStart(r, s - 1) : keyStart(r, columns - 1)
    }
    function moveRight() {
        var k = keyAt(r, c), s = keyStart(r, c)
        c = (s + k.w < columns) ? s + k.w : 0
    }

    // Typing goes through a real (hidden) text field so the app treats this
    // as text entry: InputManager then leaves Right Shift and keys remapped
    // under Settings > Remote Controls alone, so they type normally. Arrows,
    // OK/Enter and Back are intercepted first and drive the key grid.
    function syncSink() {
        if (sink.text !== text) { sink.text = text; sink.cursorPosition = text.length }
    }
    onTextChanged: syncSink()
    Component.onCompleted: syncSink()   // initial text set before sink existed

    TextInput {
        id: sink
        focus: true
        width: 1
        height: 1
        opacity: 0
        maximumLength: osk.maxLength
        onTextEdited: { osk.text = text; osk.typedPhysically = true }

        Keys.onPressed: function(event) {
            switch (event.key) {
            case Qt.Key_Up:    osk.moveUp();    event.accepted = true; return
            case Qt.Key_Down:  osk.moveDown();  event.accepted = true; return
            case Qt.Key_Left:  osk.moveLeft();  event.accepted = true; return
            case Qt.Key_Right: osk.moveRight(); event.accepted = true; return
            case Qt.Key_Return:
            case Qt.Key_Enter:
                if (osk.typedPhysically) osk.accepted()
                else osk.press(osk.keyAt(osk.r, osk.c))
                event.accepted = true
                return
            case Qt.Key_Escape:
            case Qt.Key_Back:
                osk.canceled(); event.accepted = true; return
            case Qt.Key_Backspace:
                if (sink.text === "") { osk.canceled(); event.accepted = true }
                return // otherwise the text field deletes the character
            }
            // Everything else (letters, digits, punctuation, Shift, Space) is
            // left to the text field.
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
        clip: true

        Text {
            id: entry
            anchors.verticalCenter: parent.verticalCenter
            // Keep the end (where you're typing) visible on long entries.
            x: Math.min(root.sw * 0.015, field.width - width - root.sw * 0.04)
            text: osk.text !== "" ? osk.text : osk.placeholder
            color: osk.text !== "" ? root.primaryColor : root.tertiaryColor
            font.family: root.globalFont
            font.capitalization: osk.exact && osk.text !== "" ? Font.MixedCase : Font.AllUppercase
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
