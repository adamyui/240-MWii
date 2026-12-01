import QtQuick

// A list that becomes a tile grid in the 240-MWii interface.
//
// Drop-in for the ListViews in module views: same currentIndex / count /
// positionViewAtIndex / model / delegate API, so a view's existing logic keeps
// working. With Settings > Interface = ORIGINAL (root.tilesUI false) it lays
// out as a single column of rows exactly like before; otherwise as a grid of
// `tileColumns` columns.
//
// Views keep their own Keys handlers. To make arrow keys move around the grid,
// a handler asks first and falls back to its list behaviour when it gets false:
//
//     Keys.onUpPressed: { if (myGrid.gridUp()) return; ...original code... }
//
// All four return false in ORIGINAL mode, so the list code runs unchanged.
// In tile mode Up/Down always move (wrapping); Left/Right return false at the
// grid's left/right edge, so Left/Right shortcuts (letter bar, server switch)
// still happen from the edge.
GridView {
    id: grid

    readonly property bool tiled: root.tilesUI
    property int tileColumns: 4
    // Artwork height / width for image tiles (1.5 = movie poster, 0.5625 =
    // 16:9 still). 0 = text tiles (no artwork).
    property real tileImageAspect: 1.5
    // Height / width of text tiles (tileImageAspect 0).
    property real textTileAspect: 0.6
    property real rowHeight: root.sh * 0.0583333 //28
    readonly property real tileMargin: root.sh * 0.012
    readonly property real tileLabelHeight: root.sh * 0.05

    readonly property int columns: tiled ? tileColumns : 1

    cellWidth: tiled ? Math.floor(width / tileColumns) : width
    cellHeight: {
        if (!tiled) return rowHeight
        var inner = cellWidth - 2 * tileMargin
        if (tileImageAspect <= 0) return Math.round(cellWidth * textTileAspect)
        return Math.round(inner * tileImageAspect + tileLabelHeight + 2 * tileMargin)
    }

    // Views drive navigation through their own Keys handlers.
    keyNavigationEnabled: false
    boundsBehavior: Flickable.StopAtBounds

    onCurrentIndexChanged: {
        if (tiled && currentIndex >= 0)
            positionViewAtIndex(currentIndex, GridView.Contain)
    }

    // Up/Down always handle the move in tile mode, wrapping top↔bottom the way
    // the row lists wrap first↔last.
    function gridUp() {
        if (!tiled || count === 0) return false
        currentIndex = (currentIndex - columns >= 0) ? currentIndex - columns : count - 1
        return true
    }
    function gridDown() {
        if (!tiled || count === 0) return false
        var lastRowStart = Math.floor((count - 1) / columns) * columns
        currentIndex = (currentIndex < lastRowStart)
                       ? Math.min(currentIndex + columns, count - 1) : 0
        return true
    }
    function gridLeft() {
        if (!tiled || currentIndex % columns === 0) return false
        currentIndex--
        return true
    }
    function gridRight() {
        if (!tiled || currentIndex % columns === columns - 1 || currentIndex >= count - 1)
            return false
        currentIndex++
        return true
    }
}
