import QtQuick
import Components

// 240-MWii: YouTube search. Type with the on-screen keyboard (d-pad, pointer
// or a real keyboard); SEARCH opens the results as tiles. Back from the
// results returns here with the text kept.
FocusScope {
    id: searchRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    focus: true

    // Pointer: clicks on empty space do nothing (instead of pressing the
    // highlighted key); the keys themselves are clickable.
    function pointerActivate() {}

    // Opened by typing on a list: the first letter is already in, and Enter
    // should search straight away.
    Component.onCompleted: if (navParams.typed) keyboard.typedPhysically = true

    function runSearch() {
        var q = keyboard.text.trim()
        if (q === "") return
        searchRoot.navigateTo("Subscriptions.qml", { mode: "search", query: q },
                              { query: keyboard.text })
    }

    AppBar {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
        iconSource: moduleRoot.moduleIcon
        title: moduleRoot.moduleName
        subtitle: "Search"
    }

    OnScreenKeyboard {
        id: keyboard
        focus: true
        text: searchRoot.navListState.query || ""
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.21
        anchors.leftMargin: root.sw * 0.1
        width: root.sw * 0.8
        onAccepted: searchRoot.runSearch()
        onCanceled: searchRoot.goBack()
    }

    Text {
        text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":TYPE"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}
