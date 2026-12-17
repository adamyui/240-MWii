import QtQuick

// 240-MWii: TV static ("snow") — a coarse grid of random grey cells redrawn
// about 15 times a second, scaled up with hard pixel edges. Animates only
// while visible. Used by the TV Guide while a channel tunes in.
Item {
    id: staticRoot
    clip: true

    readonly property int cols: 96
    readonly property int rows: 72

    Canvas {
        id: snow
        width: staticRoot.cols
        height: staticRoot.rows
        smooth: false
        renderTarget: Canvas.Image
        transformOrigin: Item.TopLeft
        scale: 1
        transform: Scale {
            xScale: staticRoot.width / staticRoot.cols
            yScale: staticRoot.height / staticRoot.rows
        }

        onPaint: {
            var ctx = getContext("2d")
            var img = ctx.createImageData(staticRoot.cols, staticRoot.rows)
            var d = img.data
            for (var i = 0; i < d.length; i += 4) {
                var r = Math.random()
                var v = r < 0.30 ? 0 : (r < 0.58 ? 58 : (r < 0.84 ? 140 : 230))
                d[i] = v; d[i + 1] = v; d[i + 2] = v; d[i + 3] = 255
            }
            ctx.putImageData(img, 0, 0)
        }
    }

    Timer {
        interval: 66
        repeat: true
        running: staticRoot.visible
        triggeredOnStart: true
        onTriggered: snow.requestPaint()
    }
}
