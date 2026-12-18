import QtQuick
import Components

// 240-MWii: Settings > Wi-Fi. The connection and its signal at the top, then
// Wi-Fi on/off, SCAN AGAIN and the networks in range (strongest first, the
// one in use on top). Select on a network:
//   new, with a password → the on-screen keyboard (CONNECT joins)
//   new, open            → joins straight away
//   saved / in use       → CONNECT / DISCONNECT / NEW PASSWORD / FORGET
// Everything goes through WifiManager (nmcli).
FocusScope {
    id: wifiRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    property var nets: []
    property bool scanning: false
    property string message: ""
    property bool messageBad: false

    // The network the menu / keyboard is for.
    property var target: null
    property bool menuOpen: false
    property int menuIndex: 0
    property var menuOptions: []
    property bool keyboardOpen: false

    // Connection check (WifiManager.checkConnection): run on opening, after
    // joining, and from CHECK CONNECTION.
    property var check: null
    property bool checking: false
    function runCheck() {
        if (!root.wifiConnected) { check = null; return }
        checking = true
        wifiManager.checkConnection()
    }
    function okText(v) { return v ? "OK" : "NO" }
    // What the check means, in a few words.
    readonly property string checkVerdict: !check ? ""
        : check.ip === "" ? "NO ADDRESS FROM THE ROUTER"
        : !check.router ? "CAN'T REACH THE ROUTER - WRONG NETWORK OR TOO FAR?"
        : !check.internet ? "ROUTER OK BUT NO INTERNET"
        : !check.names ? "INTERNET OK BUT NAME LOOKUPS FAIL (DNS)"
        : "ALL GOOD"

    readonly property var rows: [{ kind: "radio" }, { kind: "scan" }, { kind: "check" }].concat(
        nets.map(function(n) { return { kind: "net", net: n } }))

    function say(text, bad) {
        message = text
        messageBad = !!bad
        messageTimer.restart()
    }
    Timer { id: messageTimer; interval: 8000; onTriggered: wifiRoot.message = "" }

    // New results keep the highlight on the same row (or network).
    function syncNets() {
        var i = list.currentIndex
        var cur = rows[i]
        var ssid = cur && cur.kind === "net" ? cur.net.ssid : ""
        nets = wifiManager.networks
        scanning = wifiManager.scanning
        if (ssid !== "") {
            i = 1
            for (var k = 0; k < nets.length; k++)
                if (nets[k].ssid === ssid) { i = k + 3; break }
        }
        list.currentIndex = Math.min(Math.max(0, i), rows.length - 1)
    }

    Connections {
        target: wifiManager
        function onNetworksChanged() { wifiRoot.syncNets() }
        function onConnectFinished(ok, msg) {
            wifiRoot.say(msg, !ok)
            if (ok) checkDelay.restart()
        }
        function onCheckFinished(result) {
            wifiRoot.check = result
            wifiRoot.checking = false
        }
        function onActionFinished(ok, msg) { wifiRoot.say(msg, !ok) }
    }

    // The new connection needs a moment for its address.
    Timer { id: checkDelay; interval: 3000; onTriggered: wifiRoot.runCheck() }

    Component.onCompleted: {
        syncNets()
        wifiManager.refresh()
        wifiManager.scan()
        runCheck()
    }

    function activate(i) {
        var r = rows[i]
        if (!r) return
        if (r.kind === "radio") { wifiManager.setRadio(!root.wifiRadioOn); return }
        if (r.kind === "scan") { wifiManager.scan(); return }
        if (r.kind === "check") { runCheck(); return }
        var n = r.net
        target = n
        if (n.active || n.known) {
            var opts = []
            if (n.active) opts.push({ label: "Disconnect", act: "disconnect" })
            else opts.push({ label: "Connect", act: "connect" })
            if (n.secure) opts.push({ label: "New Password", act: "password" })
            opts.push({ label: "Forget", act: "forget" })
            opts.push({ label: "Cancel", act: "cancel" })
            menuOptions = opts
            menuIndex = 0
            menuOpen = true
            menuBox.forceActiveFocus()
        } else if (n.secure) {
            openKeyboard()
        } else {
            join("")
        }
    }

    function join(password) {
        if (!target) return
        say("CONNECTING TO " + target.ssid + "...", false)
        messageTimer.stop()
        wifiManager.connectTo(target.ssid, password)
    }

    function openKeyboard() {
        message = ""
        keyboard.text = ""
        keyboard.keyLayer = 0
        keyboardOpen = true
        keyboard.forceActiveFocus()
    }
    function closeOverlays() {
        menuOpen = false
        keyboardOpen = false
        list.forceActiveFocus()
    }

    function menuPick(i) {
        var o = menuOptions[i]
        menuOpen = false
        list.forceActiveFocus()
        if (!o || !target) return
        if (o.act === "connect") join("")
        else if (o.act === "disconnect") wifiManager.disconnectWifi()
        else if (o.act === "password") openKeyboard()
        else if (o.act === "forget") wifiManager.forget(target.ssid)
    }

    // Header
    AppBar {
        iconSource: "../../assets/images/settings.svg"
        title: "Settings"
        subtitle: "Wi-Fi"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
    }

    // Status: the connection and its signal, or a message after an action.
    Row {
        id: statusRow
        visible: !wifiRoot.keyboardOpen
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.2
        anchors.leftMargin: root.sw * 0.125
        spacing: root.sw * 0.015
        WifiIcon {
            anchors.verticalCenter: parent.verticalCenter
            strength: root.wifiSignal
            connected: root.wifiConnected
            connecting: root.wifiConnecting
            radioOn: root.wifiRadioOn
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: root.sw * 0.7
            elide: Text.ElideRight
            text: wifiRoot.message !== "" ? wifiRoot.message
                  : !root.wifiRadioOn ? "WI-FI IS OFF"
                  : root.wifiConnected ? root.wifiSsid + "  " + root.wifiSignal + "%"
                  : root.wifiConnecting ? "CONNECTING..." : "NOT CONNECTED"
            color: wifiRoot.message !== "" ? (wifiRoot.messageBad ? root.accentColor : root.secondaryColor)
                                           : root.primaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            font.pixelSize: root.sh * 0.0333
        }
    }

    // Address and check results, two small lines.
    Column {
        id: checkBox
        visible: !wifiRoot.keyboardOpen
        anchors.top: statusRow.bottom
        anchors.topMargin: root.sh * 0.008
        anchors.left: statusRow.left
        spacing: root.sh * 0.004
        Text {
            text: !root.wifiConnected ? ""
                  : !wifiRoot.check ? (wifiRoot.checking ? "CHECKING..." : "")
                  : "IP " + (wifiRoot.check.ip || "NONE") + "   ROUTER " + (wifiRoot.check.gateway || "NONE")
            color: root.secondaryColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.0258
        }
        Text {
            visible: !!wifiRoot.check && root.wifiConnected
            text: !wifiRoot.check ? ""
                  : "ROUTER:" + wifiRoot.okText(wifiRoot.check.router)
                    + "  INTERNET:" + wifiRoot.okText(wifiRoot.check.internet)
                    + "  DNS:" + wifiRoot.okText(wifiRoot.check.names)
            color: root.secondaryColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.0258
        }
        Text {
            text: wifiRoot.checking && wifiRoot.check ? "CHECKING..." : wifiRoot.checkVerdict
            color: wifiRoot.checkVerdict === "ALL GOOD" ? root.secondaryColor : root.accentColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.0258
        }
    }

    ListView {
        id: list
        visible: !wifiRoot.keyboardOpen
        model: wifiRoot.rows
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.355
        anchors.leftMargin: root.sw * 0.115625
        width: root.sw * 0.76875
        height: root.sh * 0.41
        clip: true
        focus: true
        keyNavigationWraps: true
        highlightMoveDuration: 0

        Keys.onReturnPressed: wifiRoot.activate(currentIndex)
        Keys.onEnterPressed: wifiRoot.activate(currentIndex)
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                wifiRoot.goBack()
                event.accepted = true
            }
        }

        delegate: Rectangle {
            id: rowItem
            readonly property bool sel: ListView.isCurrentItem
            readonly property var net: modelData.net || null
            width: list.width
            height: root.sh * 0.0583333
            color: sel ? root.accentColor : "transparent"

            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: rightSide.left
                anchors.rightMargin: root.sw * 0.0125
                leftPadding: root.sw * 0.009375
                elide: Text.ElideRight
                text: modelData.kind === "radio" ? "Wi-Fi"
                      : modelData.kind === "scan" ? (wifiRoot.scanning ? "Scanning..." : "Scan Again")
                      : modelData.kind === "check" ? (wifiRoot.checking ? "Checking..." : "Check Connection")
                      : rowItem.net.ssid
                color: rowItem.sel ? root.surfaceColor : root.primaryColor
                font.family: root.globalFont
                font.capitalization: modelData.kind === "net" ? Font.MixedCase : Font.AllUppercase
                font.pixelSize: root.sh * 0.05
            }

            Row {
                id: rightSide
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: root.sw * 0.009375
                spacing: root.sw * 0.0125

                Text {
                    visible: modelData.kind === "radio"
                    text: root.wifiRadioOn ? "ON" : "OFF"
                    color: rowItem.sel ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.05
                    anchors.verticalCenter: parent.verticalCenter
                }
                // In use / saved / locked, small.
                Text {
                    visible: modelData.kind === "net"
                    text: !rowItem.net ? ""
                          : rowItem.net.active ? "CONNECTED"
                          : rowItem.net.known ? "SAVED"
                          : rowItem.net.secure ? "LOCKED" : "OPEN"
                    color: rowItem.sel ? root.surfaceColor
                           : (rowItem.net && rowItem.net.active ? root.accentColor : root.tertiaryColor)
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.0291667
                    anchors.verticalCenter: parent.verticalCenter
                }
                WifiIcon {
                    visible: modelData.kind === "net"
                    anchors.verticalCenter: parent.verticalCenter
                    strength: rowItem.net ? rowItem.net.signal : 0
                    connected: true
                    color: rowItem.sel ? root.surfaceColor : root.primaryColor
                    dimColor: rowItem.sel ? root.surfaceColor : root.tertiaryColor
                }
            }
        }
    }

    Text {
        visible: !wifiRoot.keyboardOpen && wifiRoot.nets.length === 0
        anchors.top: list.top
        anchors.topMargin: root.sh * 0.0583333 * 3.4
        anchors.left: list.left
        anchors.leftMargin: root.sw * 0.009375
        text: wifiRoot.scanning ? "LOOKING FOR NETWORKS..."
              : root.wifiRadioOn ? "NO NETWORKS FOUND" : "TURN WI-FI ON TO SEE NETWORKS"
        color: root.tertiaryColor
        font.family: root.globalFont
        font.pixelSize: root.sh * 0.0333
    }

    // --- Password entry ---
    Text {
        id: kbTitle
        visible: wifiRoot.keyboardOpen
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.2
        anchors.leftMargin: root.sw * 0.1
        width: root.sw * 0.8
        elide: Text.ElideRight
        text: wifiRoot.message !== "" ? wifiRoot.message
              : "PASSWORD FOR " + (wifiRoot.target ? wifiRoot.target.ssid : "")
        color: wifiRoot.message !== "" && wifiRoot.messageBad ? root.accentColor : root.secondaryColor
        font.family: root.globalFont
        font.pixelSize: root.sh * 0.0333
    }
    OnScreenKeyboard {
        id: keyboard
        visible: wifiRoot.keyboardOpen
        enabled: wifiRoot.keyboardOpen
        exact: true
        placeholder: "PASSWORD"
        acceptLabel: "CONNECT"
        maxLength: 63
        anchors.top: kbTitle.bottom
        anchors.topMargin: root.sh * 0.02
        anchors.left: parent.left
        anchors.leftMargin: root.sw * 0.1
        width: root.sw * 0.8
        onAccepted: {
            var pw = keyboard.text
            if (pw.length < 8) { wifiRoot.say("PASSWORDS ARE AT LEAST 8 CHARACTERS", true); return }
            wifiRoot.closeOverlays()
            wifiRoot.join(pw)
        }
        onCanceled: wifiRoot.closeOverlays()
    }

    // --- Saved / in-use network menu ---
    Rectangle {
        id: menuBox
        anchors.fill: parent
        color: root.surfaceColor
        visible: wifiRoot.menuOpen

        Keys.onUpPressed: wifiRoot.menuIndex = (wifiRoot.menuIndex + wifiRoot.menuOptions.length - 1) % wifiRoot.menuOptions.length
        Keys.onDownPressed: wifiRoot.menuIndex = (wifiRoot.menuIndex + 1) % wifiRoot.menuOptions.length
        Keys.onReturnPressed: wifiRoot.menuPick(wifiRoot.menuIndex)
        Keys.onEnterPressed: wifiRoot.menuPick(wifiRoot.menuIndex)
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                wifiRoot.closeOverlays()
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
                text: wifiRoot.target ? wifiRoot.target.ssid : ""
                color: root.secondaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.0333
            }
            Column {
                width: parent.width
                Repeater {
                    model: wifiRoot.menuOptions
                    delegate: Item {
                        width: parent.width
                        height: root.sh * 0.0583333
                        function pointerHover() { wifiRoot.menuIndex = index }
                        function pointerActivate() { wifiRoot.menuPick(index) }
                        Rectangle {
                            anchors.fill: optText
                            color: root.accentColor
                            visible: index === wifiRoot.menuIndex
                        }
                        Text {
                            id: optText
                            anchors.centerIn: parent
                            text: modelData.label
                            color: index === wifiRoot.menuIndex ? root.surfaceColor : root.primaryColor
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
        text: wifiRoot.keyboardOpen
              ? root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":TYPE"
              : root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667
        anchors.leftMargin: root.sw * 0.125
        font.pixelSize: root.sh * 0.0333333
    }
}
