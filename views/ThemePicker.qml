import QtQuick
import Components

// 240-MWii theme picker (Settings > Color Scheme in the tile interface).
// Each tile is a small mock-up of the menu drawn in that theme's colours.
// Moving over a tile previews the theme on the whole screen; Select saves it,
// Back puts the previous theme back.
FocusScope {
    id: pickerRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    property var themes: navParams.themes || Object.keys(root.allThemes)
    property string originalTheme: navParams.current || root.currentTheme

    function themeColors(name) {
        return root.allThemes[name] || root.allThemes["Video 1"]
    }

    function apply() {
        var name = themes[grid.currentIndex]
        if (!name) return
        appCore.save_setting("", "color_scheme", name)
        pickerRoot.goBack()
    }

    function cancel() {
        root.currentTheme = originalTheme
        pickerRoot.goBack()
    }

    Component.onCompleted: {
        var i = themes.indexOf(originalTheme)
        grid.currentIndex = i >= 0 ? i : 0
    }

    focus: true

    AppBar {
        iconSource: "../../assets/images/settings.svg"
        title: "Color Scheme"
        subtitle: themes[grid.currentIndex] || ""
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    TileGrid {
        id: grid
        model: pickerRoot.themes
        focus: true
        tileColumns: 3
        tileImageAspect: 0.6
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.2
        anchors.leftMargin: root.sw * 0.1
        width: root.sw * 0.8
        height: root.sh * 0.64
        clip: true

        // Live preview: the whole UI takes on the highlighted theme.
        onCurrentIndexChanged: {
            var name = pickerRoot.themes[currentIndex]
            if (name) root.currentTheme = name
        }

        Keys.onUpPressed: gridUp()
        Keys.onDownPressed: gridDown()
        Keys.onLeftPressed: gridLeft()
        Keys.onRightPressed: gridRight()
        Keys.onReturnPressed: pickerRoot.apply()
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                pickerRoot.cancel()
                event.accepted = true
            }
        }

        delegate: Item {
            id: cell
            width: grid.cellWidth
            height: grid.cellHeight
            z: current ? 1 : 0

            readonly property bool current: grid.currentIndex === index
            readonly property var t: pickerRoot.themeColors(modelData)

            Item {
                anchors.fill: parent
                anchors.margins: grid.tileMargin
                scale: cell.current ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }

                // Mini screen in the theme's own colours
                Rectangle {
                    id: preview
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: nameLabel.top
                    radius: root.sh * 0.012
                    color: cell.t.surface
                    border.width: Math.max(2, root.sh * (cell.current ? 0.008 : 0.004))
                    border.color: cell.current ? root.accentColor : cell.t.tertiary

                    Column {
                        anchors.fill: parent
                        anchors.margins: root.sh * 0.02
                        spacing: root.sh * 0.012

                        Text {
                            text: "240-MP"
                            color: cell.t.primary
                            font.family: root.globalFont
                            font.pixelSize: root.sh * 0.03
                        }
                        Rectangle {
                            width: parent.width * 0.75
                            height: root.sh * 0.034
                            color: cell.t.accent
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: root.sw * 0.006
                                text: "PLEX"
                                color: cell.t.surface
                                font.family: root.globalFont
                                font.pixelSize: root.sh * 0.026
                            }
                        }
                        Text {
                            text: "LOCAL FILES"
                            color: cell.t.primary
                            font.family: root.globalFont
                            font.pixelSize: root.sh * 0.026
                        }
                        Text {
                            text: "SETTINGS"
                            color: cell.t.secondary
                            font.family: root.globalFont
                            font.pixelSize: root.sh * 0.026
                        }
                    }
                }

                Text {
                    id: nameLabel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: grid.tileLabelHeight
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: modelData
                    color: cell.current ? root.accentColor : root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: root.sh * 0.03
                }
            }
        }
    }

    Text {
        text: root.hints.back + ":CANCEL " + root.hints.navigate + ":PREVIEW " + root.hints.select + ":APPLY"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}
