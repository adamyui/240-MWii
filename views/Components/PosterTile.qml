import QtQuick

// One tile of the 240-MWii interface: artwork with a label underneath, or,
// when there's no artwork, a "text tile" that shows the title large in the box.
//
//   imageSource  URL to load (empty → text tile). Loaded asynchronously and
//                decoded at tile size, so a page of posters is cheap on a Pi.
//   current      the highlighted tile: accent border, slight zoom, inverted label
//   dimmed       watched items fade, like the list view does
//   progress     0..1 resume position, drawn as a bar along the artwork's bottom
Item {
    id: tile

    property string imageSource: ""
    property string title: ""
    property bool current: false
    property bool dimmed: false
    property real progress: 0
    property real margin: root.sh * 0.012
    // true: show the whole image inside the tile (dark bars around it), for
    // tall posters in a 4:3 tile. false: fill the tile, cropping the edges.
    property bool fitImage: false

    readonly property bool hasImage: imageSource !== ""
    readonly property bool imageReady: img.status === Image.Ready
    readonly property real labelHeight: hasImage ? root.sh * 0.05 : 0

    z: current ? 1 : 0

    Rectangle {
        id: card
        anchors.fill: parent
        anchors.margins: tile.margin
        radius: root.sh * 0.012
        color: tile.current ? root.accentColor : "transparent"
        border.width: Math.max(2, root.sh * (tile.current ? 0.008 : 0.004))
        border.color: tile.current ? root.accentColor : root.tertiaryColor
        scale: tile.current ? 1.06 : 1.0
        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }

        // Artwork (or the text-tile body)
        Rectangle {
            id: art
            x: card.border.width
            y: card.border.width
            width: card.width - 2 * card.border.width
            height: card.height - 2 * card.border.width - tile.labelHeight
            radius: Math.max(0, card.radius - card.border.width)
            color: tile.hasImage ? Qt.rgba(0, 0, 0, 0.35) : "transparent"
            clip: true
            opacity: (tile.dimmed && !tile.current) ? 0.45 : 1.0

            Image {
                id: img
                anchors.fill: parent
                source: tile.imageSource
                visible: tile.imageReady
                fillMode: tile.fitImage ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                asynchronous: true
                cache: true
                smooth: true
                sourceSize.width: Math.max(1, Math.round(width))
                sourceSize.height: Math.max(1, Math.round(height))
            }

            // Title in the box: always for text tiles, and as a placeholder
            // while artwork loads or when it fails.
            Text {
                visible: !tile.imageReady
                anchors.fill: parent
                anchors.margins: root.sh * 0.012
                text: tile.title
                wrapMode: Text.WordWrap
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                color: (tile.current && !tile.hasImage) ? root.surfaceColor : root.primaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * (tile.hasImage ? 0.03 : 0.042)
            }

            // Resume progress
            Rectangle {
                visible: tile.progress > 0.01 && tile.progress < 0.99
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                height: Math.max(3, root.sh * 0.01)
                width: parent.width * tile.progress
                color: root.accentColor
            }
        }

        // Label under artwork. A title too long for the tile scrolls on the
        // highlighted tile (pause, scroll to the end, pause, back), like the
        // row lists' marquee; other tiles end it with "…".
        Item {
            id: labelClip
            visible: tile.hasImage
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.sw * 0.008
            anchors.rightMargin: root.sw * 0.008
            height: tile.labelHeight
            clip: true
            opacity: (tile.dimmed && !tile.current) ? 0.6 : 1.0

            Text {
                id: label
                readonly property bool overflow: implicitWidth > labelClip.width
                readonly property bool scrolling: overflow && tile.current
                property real scroll: 0
                anchors.verticalCenter: parent.verticalCenter
                x: (overflow ? 0 : (labelClip.width - implicitWidth) / 2) - scroll
                width: (overflow && !scrolling) ? labelClip.width : implicitWidth
                elide: (overflow && !scrolling) ? Text.ElideRight : Text.ElideNone
                text: tile.title
                color: tile.current ? root.surfaceColor : root.primaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.03
            }

            SequentialAnimation {
                running: label.scrolling && labelClip.visible
                loops: Animation.Infinite
                onRunningChanged: if (!running) label.scroll = 0
                PauseAnimation { duration: 1200 }
                NumberAnimation {
                    target: label; property: "scroll"
                    to: Math.max(0, label.implicitWidth - labelClip.width)
                    duration: Math.max(1, label.implicitWidth - labelClip.width) * 20
                }
                PauseAnimation { duration: 1500 }
                PropertyAction { target: label; property: "scroll"; value: 0 }
            }
        }
    }
}
