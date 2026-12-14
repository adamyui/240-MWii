import QtQuick

// Pointer ("air mouse" / Wii-style) support for every view, without views
// knowing about it — the same contract gamepads follow (see CLAUDE.md):
//
//   * Hovering a ListView/GridView that has active focus moves its
//     currentIndex to the row under the cursor.
//   * Left click   -> "select" (Return), after moving the highlight.
//                     Clicking a list that doesn't have focus focuses it.
//   * Right click  -> "back"   (Escape)
//   * Middle click -> "play_pause"
//   * Wheel        -> "up" / "down" (and "left" / "right" when tilted)
//
// Items that aren't list rows can opt in by declaring a function
// `pointerActivate()`; a click on them calls it instead of sending "select".
// They can show a hover state by comparing against `root.pointerHoverItem`,
// or declare `pointerHover()` to be told when the cursor reaches them.
//
// Lists whose keys are handled by their page rather than the list itself
// (detail pages with a focusRow) can declare `pointerHover(index)` and
// `pointerClick(index)`; those are used instead of moving focus to the list.
//
// While `suspended` (mpv playing, screen saver up) the cursor is hidden and
// clicks map to play_pause / back so a remote's OK button still pauses video.
//
// Mouse buttons remapped under Settings > Remote Controls never get here:
// InputManager's event filter consumes them first.
Item {
    id: layer

    property bool active: true
    property bool suspended: false
    property Item target: null          // the module Loader
    property var  hoverItem: null       // opted-in item under the cursor
    readonly property bool cursorVisible: cursor.opacity > 0

    signal activity()
    // Return true from a handler to swallow the click (screen saver dismiss).
    property var interceptClick: null

    // --- hit testing ------------------------------------------------------

    function isList(it) {
        return it.indexAt !== undefined && it.currentIndex !== undefined
            && it.contentItem !== undefined && it.count !== undefined
    }

    // Depth-first, top-most sibling first. Fills res.list (deepest list under
    // the point) and res.hook (deepest pointerActivate item). Returns true if
    // anything under the point was found in this subtree.
    function walk(it, x, y, res) {
        if (!it || !it.visible || it.opacity <= 0 || it === layer)
            return false
        var p = it.mapFromItem(layer, x, y)
        var inside = p.x >= 0 && p.y >= 0 && p.x < it.width && p.y < it.height
        if ((it.clip || isList(it)) && !inside)
            return false

        var hit = false
        if (inside && isList(it) && it.count > 0) { res.list = it; res.hook = null; hit = true }
        if (inside && typeof it.pointerActivate === "function") { res.hook = it; hit = true }

        var kids = it.children
        for (var i = kids.length - 1; i >= 0; i--) {
            if (walk(kids[i], x, y, res)) { hit = true; break }
        }
        return hit
    }

    function targetsAt(x, y) {
        var res = { list: null, hook: null }
        if (layer.target) walk(layer.target, x, y, res)
        return res
    }

    function rowAt(list, x, y) {
        var cp = list.contentItem.mapFromItem(layer, x, y)
        var idx = list.indexAt(cp.x, cp.y)
        if (idx < 0) return -1
        // Settings-style arrays mark non-selectable header rows as sections.
        var m = list.model
        if (m && m.length !== undefined && m[idx] && m[idx].type === "section")
            return -1
        return idx
    }

    // --- behaviour --------------------------------------------------------

    property real _px: -1
    property real _py: -1

    function onMoved(x, y) {
        // Air mice jitter by a pixel or two while resting in a hand; ignore
        // that so the cursor doesn't keep waking up.
        if (Math.abs(x - _px) < 2 && Math.abs(y - _py) < 2) return
        _px = x; _py = y
        cursor.x = x - cursor.tip; cursor.y = y - cursor.tip
        layer.activity()
        if (layer.suspended) return
        showCursor()
        hoverTimer.restart()
    }

    function applyHover() {
        var t = targetsAt(_px, _py)
        if (t.hook !== layer.hoverItem && t.hook && typeof t.hook.pointerHover === "function")
            t.hook.pointerHover()
        layer.hoverItem = t.hook
        if (t.list && !t.hook) {
            var idx = rowAt(t.list, _px, _py)
            if (idx < 0) return
            if (typeof t.list.pointerHover === "function")
                t.list.pointerHover(idx)
            else if (t.list.activeFocus && idx !== t.list.currentIndex)
                t.list.currentIndex = idx
        }
    }

    function onClick(button, x, y) {
        layer.activity()
        if (layer.interceptClick && layer.interceptClick()) return
        if (layer.suspended) {
            if (button === Qt.LeftButton || button === Qt.MiddleButton)
                inputManager.triggerAction("play_pause")
            else if (button === Qt.RightButton)
                inputManager.triggerAction("back")
            return
        }
        showCursor()
        if (button === Qt.RightButton)  { inputManager.triggerAction("back"); return }
        if (button === Qt.MiddleButton) { inputManager.triggerAction("play_pause"); return }

        var t = targetsAt(x, y)
        if (t.hook) { t.hook.pointerActivate(); return }
        if (t.list) {
            var idx = rowAt(t.list, x, y)
            if (idx < 0) return
            if (typeof t.list.pointerClick === "function") {
                t.list.pointerClick(idx)
                return
            }
            if (!t.list.activeFocus) {
                t.list.forceActiveFocus()
                t.list.currentIndex = idx
                return
            }
            t.list.currentIndex = idx
            inputManager.triggerAction("select")
            return
        }
        // Screens without a list (detail pages, players) — act like OK.
        inputManager.triggerAction("select")
    }

    property real _wheelY: 0
    property real _wheelX: 0
    function onWheel(w) {
        layer.activity()
        if (layer.suspended) return
        _wheelY += w.angleDelta.y
        _wheelX += w.angleDelta.x
        while (_wheelY >= 120)  { inputManager.triggerAction("up");    _wheelY -= 120 }
        while (_wheelY <= -120) { inputManager.triggerAction("down");  _wheelY += 120 }
        while (_wheelX >= 120)  { inputManager.triggerAction("left");  _wheelX -= 120 }
        while (_wheelX <= -120) { inputManager.triggerAction("right"); _wheelX += 120 }
    }

    function showCursor() {
        cursor.opacity = 1
        hideTimer.restart()
    }

    onSuspendedChanged: if (suspended) { cursor.opacity = 0; layer.hoverItem = null }
    onActiveChanged:    if (!active)   { cursor.opacity = 0; layer.hoverItem = null }

    // Coalesce hover hit-tests to one per frame.
    Timer { id: hoverTimer; interval: 16; onTriggered: layer.applyHover() }
    // Hide the cursor when the remote is put down.
    Timer {
        id: hideTimer; interval: 4000
        onTriggered: { cursor.opacity = 0; layer.hoverItem = null }
    }

    MouseArea {
        anchors.fill: parent
        enabled: layer.active
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        cursorShape: Qt.BlankCursor
        onPositionChanged: (m) => layer.onMoved(m.x, m.y)
        onClicked:         (m) => layer.onClick(m.button, m.x, m.y)
        onWheel:           (w) => layer.onWheel(w)
    }

    // --- cursor -----------------------------------------------------------
    // Drawn here rather than by the platform: big, thick-edged and themed so
    // it stays readable on a 480i composite CRT (thin lines flicker there).
    // A blocky pixel-art arrow to match 240-MP's pixel-grid icons: 'X' is the
    // edge colour, 'o' the fill, '.' transparent. The tip pixel is the hotspot.
    Canvas {
        id: cursor
        readonly property var bitmap: [
            "X..........",
            "XX.........",
            "XoX........",
            "XooX.......",
            "XoooX......",
            "XooooX.....",
            "XoooooX....",
            "XooooooX...",
            "XoooooooX..",
            "XooooooooX.",
            "XoooooXXXXX",
            "XooXooX....",
            "XoX.XooX...",
            "XX..XooX...",
            "X....XooX..",
            ".....XooX..",
            "......XX..."
        ]
        readonly property int cell: Math.max(2, Math.round(root.sh * 0.075 / bitmap[0].length))
        width: cell * bitmap[0].length
        height: cell * bitmap.length
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 200 } }

        readonly property real tip: 0   // hotspot offset: the top-left pixel
        property color fill: root.accentColor
        property color edge: root.surfaceColor
        onFillChanged: requestPaint()
        onEdgeChanged: requestPaint()
        onWidthChanged: requestPaint()

        onPaint: {
            var c = getContext("2d")
            c.reset()
            for (var r = 0; r < bitmap.length; r++) {
                var row = bitmap[r]
                for (var k = 0; k < row.length; k++) {
                    var ch = row.charAt(k)
                    if (ch === ".") continue
                    c.fillStyle = (ch === "X") ? edge : fill
                    c.fillRect(k * cell, r * cell, cell, cell)
                }
            }
        }
    }
}
