import QtQuick
import Components

// 240-MWii: Settings > Bluetooth. What's connected at the top, then
// Bluetooth on/off, SCAN FOR DEVICES and the devices: connected and paired
// ones first, then any a scan found. Select on a device:
//   new (found by a scan) → pairs, trusts and connects it
//   paired / connected    → CONNECT or DISCONNECT / FORGET
// Opening the screen starts a scan. Everything goes through
// BluetoothManager (bluetoothctl).
FocusScope {
    id: btRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    property var devs: []
    property string message: ""
    property bool messageBad: false

    // The device the menu is for.
    property var target: null
    property bool menuOpen: false
    property int menuIndex: 0
    property var menuOptions: []

    readonly property var rows: [{ kind: "power" }, { kind: "scan" }].concat(
        devs.map(function(d) { return { kind: "dev", dev: d } }))

    function say(text, bad) {
        message = text
        messageBad = !!bad
        messageTimer.restart()
    }
    Timer { id: messageTimer; interval: 8000; onTriggered: btRoot.message = "" }

    // New results keep the highlight on the same row (or device).
    function syncDevs() {
        var i = list.currentIndex
        var cur = rows[i]
        var mac = cur && cur.kind === "dev" ? cur.dev.mac : ""
        devs = bluetoothManager.devices
        if (mac !== "") {
            i = 1
            for (var k = 0; k < devs.length; k++)
                if (devs[k].mac === mac) { i = k + 2; break }
        }
        list.currentIndex = Math.min(Math.max(0, i), rows.length - 1)
    }

    Connections {
        target: bluetoothManager
        function onDevicesChanged() { btRoot.syncDevs() }
        function onActionFinished(ok, msg) { btRoot.say(msg, !ok) }
    }

    Component.onCompleted: {
        syncDevs()
        bluetoothManager.refresh()
        if (root.btPowered) bluetoothManager.scan()
    }
    // Leaving the screen ends the scan (it's only for pairing).
    Component.onDestruction: bluetoothManager.stopScan()

    function activate(i) {
        var r = rows[i]
        if (!r || root.btBusy) return
        if (r.kind === "power") { bluetoothManager.setPowered(!root.btPowered); return }
        if (r.kind === "scan") {
            if (root.btScanning) bluetoothManager.stopScan()
            else bluetoothManager.scan()
            return
        }
        var d = r.dev
        target = d
        if (d.paired || d.connected) {
            var opts = []
            if (d.connected) opts.push({ label: "Disconnect", act: "disconnect" })
            else opts.push({ label: "Connect", act: "connect" })
            opts.push({ label: "Forget", act: "forget" })
            opts.push({ label: "Cancel", act: "cancel" })
            menuOptions = opts
            menuIndex = 0
            menuOpen = true
            menuBox.forceActiveFocus()
        } else {
            say("PAIRING WITH " + d.name + "...", false)
            messageTimer.stop()
            bluetoothManager.pair(d.mac)
        }
    }

    function closeMenu() {
        menuOpen = false
        list.forceActiveFocus()
    }

    function menuPick(i) {
        var o = menuOptions[i]
        closeMenu()
        if (!o || !target) return
        if (o.act === "connect") {
            say("CONNECTING TO " + target.name + "...", false)
            messageTimer.stop()
            bluetoothManager.connectDevice(target.mac)
        } else if (o.act === "disconnect") {
            bluetoothManager.disconnectDevice(target.mac)
        } else if (o.act === "forget") {
            bluetoothManager.forget(target.mac)
        }
    }

    // Header
    AppBar {
        iconSource: "../../assets/images/settings.svg"
        title: "Settings"
        subtitle: "Bluetooth"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
    }

    // Status: what's connected, or a message after an action.
    Text {
        id: statusText
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.2
        anchors.leftMargin: root.sw * 0.125
        width: root.sw * 0.75
        elide: Text.ElideRight
        text: btRoot.message !== "" ? btRoot.message
              : !root.btPowered ? "BLUETOOTH IS OFF"
              : root.btConnectedNames.length > 0 ? "CONNECTED: " + root.btConnectedNames.join(", ")
              : "NOTHING CONNECTED"
        color: btRoot.message !== "" ? (btRoot.messageBad ? root.accentColor : root.secondaryColor)
                                     : root.primaryColor
        font.family: root.globalFont
        font.capitalization: Font.AllUppercase
        font.pixelSize: root.sh * 0.0333
    }
    Text {
        anchors.top: statusText.bottom
        anchors.topMargin: root.sh * 0.012
        anchors.left: statusText.left
        width: root.sw * 0.75
        wrapMode: Text.WordWrap
        text: !root.btPowered ? ""
              : "PUT A NEW DEVICE IN PAIRING MODE, THEN PICK IT BELOW"
        color: root.secondaryColor
        font.family: root.globalFont
        font.pixelSize: root.sh * 0.0258
    }

    ListView {
        id: list
        model: btRoot.rows
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.32
        anchors.leftMargin: root.sw * 0.115625
        width: root.sw * 0.76875
        height: root.sh * 0.45
        clip: true
        focus: true
        keyNavigationWraps: true
        highlightMoveDuration: 0

        Keys.onReturnPressed: btRoot.activate(currentIndex)
        Keys.onEnterPressed: btRoot.activate(currentIndex)
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                btRoot.goBack()
                event.accepted = true
            }
        }

        delegate: Rectangle {
            id: rowItem
            readonly property bool sel: ListView.isCurrentItem
            readonly property var dev: modelData.dev || null
            width: list.width
            height: root.sh * 0.0583333
            color: sel ? root.accentColor : "transparent"

            function pointerHover() { list.currentIndex = index }
            function pointerActivate() { list.currentIndex = index; btRoot.activate(index) }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: rightSide.left
                anchors.rightMargin: root.sw * 0.0125
                leftPadding: root.sw * 0.009375
                elide: Text.ElideRight
                text: modelData.kind === "power" ? "Bluetooth"
                      : modelData.kind === "scan" ? (root.btScanning ? "Scanning... (Stop)" : "Scan For Devices")
                      : rowItem.dev.name
                color: rowItem.sel ? root.surfaceColor : root.primaryColor
                font.family: root.globalFont
                font.capitalization: modelData.kind === "dev" ? Font.MixedCase : Font.AllUppercase
                font.pixelSize: root.sh * 0.05
            }

            Row {
                id: rightSide
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: root.sw * 0.009375
                spacing: root.sw * 0.0125

                Text {
                    visible: modelData.kind === "power"
                    text: root.btPowered ? "ON" : "OFF"
                    color: rowItem.sel ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.05
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    visible: modelData.kind === "dev"
                    text: !rowItem.dev ? ""
                          : rowItem.dev.connected ? "CONNECTED"
                          : rowItem.dev.paired ? "PAIRED" : "NEW"
                    color: rowItem.sel ? root.surfaceColor
                           : (rowItem.dev && rowItem.dev.connected ? root.accentColor : root.tertiaryColor)
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.0291667
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }

    Text {
        visible: btRoot.devs.length === 0
        anchors.top: list.top
        anchors.topMargin: root.sh * 0.0583333 * 2.4
        anchors.left: list.left
        anchors.leftMargin: root.sw * 0.009375
        text: !root.btPowered ? "TURN BLUETOOTH ON TO SEE DEVICES"
              : root.btScanning ? "LOOKING FOR DEVICES..." : "NO DEVICES FOUND"
        color: root.tertiaryColor
        font.family: root.globalFont
        font.pixelSize: root.sh * 0.0333
    }

    // --- Paired device menu ---
    Rectangle {
        id: menuBox
        anchors.fill: parent
        color: root.surfaceColor
        visible: btRoot.menuOpen

        Keys.onUpPressed: btRoot.menuIndex = (btRoot.menuIndex + btRoot.menuOptions.length - 1) % btRoot.menuOptions.length
        Keys.onDownPressed: btRoot.menuIndex = (btRoot.menuIndex + 1) % btRoot.menuOptions.length
        Keys.onReturnPressed: btRoot.menuPick(btRoot.menuIndex)
        Keys.onEnterPressed: btRoot.menuPick(btRoot.menuIndex)
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                btRoot.closeMenu()
                event.accepted = true
            }
        }

        Column {
            anchors.centerIn: parent
            width: root.sw * 0.76875
            spacing: root.sh * 0.03

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: btRoot.target ? btRoot.target.name : ""
                color: root.secondaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.0333
            }
            Column {
                width: parent.width
                Repeater {
                    model: btRoot.menuOptions
                    delegate: Item {
                        width: parent.width
                        height: root.sh * 0.0583333
                        function pointerHover() { btRoot.menuIndex = index }
                        function pointerActivate() { btRoot.menuPick(index) }
                        Rectangle {
                            anchors.fill: optText
                            color: root.accentColor
                            visible: index === btRoot.menuIndex
                        }
                        Text {
                            id: optText
                            anchors.centerIn: parent
                            text: modelData.label
                            color: index === btRoot.menuIndex ? root.surfaceColor : root.primaryColor
                            font.family: root.globalFont
                            font.capitalization: Font.AllUppercase
                            leftPadding: root.sw * 0.009375
                            rightPadding: root.sw * 0.009375
                            font.pixelSize: root.sh * 0.05
                        }
                    }
                }
            }
        }
    }

    // --- Footer ---
    Text {
        text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667
        anchors.leftMargin: root.sw * 0.125
        font.pixelSize: root.sh * 0.0333333
    }
}
