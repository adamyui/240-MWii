import QtQuick
import Components

FocusScope {
    id: settingsRoot

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var navParams: ({})
    property var navListState: ({})

    property var appSettings: ({})
    property var installedModules: []

    // Flat model: mix of section headers and rows
    property var settingsItems: []

    property bool quitOverlayVisible: false
    property int quitChoiceIndex: 0

    // VCR Display Brightness: Select on the row enters adjust mode, where
    // Up/Down (the knob's turns) change the level; Select or Back leaves it.
    readonly property int oledLevels: 16
    property bool brightnessEditing: false

    // Step the brightness row by delta and save it (config.json app.oled_brightness).
    function stepBrightness(delta) {
        var idx = settingsList.currentIndex
        var row = settingsItems[idx]
        if (!row || row.type !== "brightness") return
        var v = Math.max(1, Math.min(oledLevels, row.value + delta))
        if (v === row.value) return
        var updated = settingsItems.slice()
        updated[idx] = Object.assign({}, row, { value: v })
        settingsItems = updated
        settingsList.currentIndex = idx
        appCore.save_setting("", row.key, String(v))
    }

    // --- HDMI Resolution: the screen mode is set when 240-MP starts, so a
    // change restarts the app (exit 11: the 240mp service relaunches it in
    // about 5 s), 3 s after the last press so the options can be stepped
    // through. Only on HDMI under the service; elsewhere it applies next start.
    // Remembered per screen (app.hdmi_resolutions.<screen key>), so the
    // projector and the VGA CRT each keep their own.
    function hdmiDescription(value) {
        var base = "For " + (root.hdmiScreen.name || "this screen") + ". 720P is smoothest; AUTO is the screen's own mode"
        if (!settingsRoot.autostartSession)
            return base + "\nApplies the next time 240-MP starts"
        if (value !== root.hdmiStartMode)
            return base + "\nRESTARTING IN 3 SECONDS TO APPLY"
        return base
    }
    function settingChanged(key, value) {
        if (key.indexOf("hdmi_resolutions.") !== 0) return
        var idx = -1
        for (var i = 0; i < settingsItems.length; i++)
            if (settingsItems[i].key === key) { idx = i; break }
        if (idx >= 0) {
            var updated = settingsItems.slice()
            updated[idx] = Object.assign({}, settingsItems[idx], { description: hdmiDescription(value) })
            var keep = settingsList.currentIndex
            settingsItems = updated
            settingsList.currentIndex = keep
        }
        if (settingsRoot.autostartSession && value !== root.hdmiStartMode)
            hdmiRestartTimer.restart()
        else
            hdmiRestartTimer.stop()
    }
    Timer {
        id: hdmiRestartTimer
        interval: 3000
        onTriggered: Qt.exit(11)
    }

    // Quit overlay choices. Under the autostart service (headless RPi) the quit menu has an
    // "Reboot" option and an "Exit to Terminal" option that drops to a tty1 login without
    // powering off; those options are not needed on macOS/Desktop or when run by hand, so
    // it's yes/no for that case.
    property bool autostartSession: false
    property var quitOptions: settingsRoot.autostartSession
        ? [{ label: "Power Off",        action: "quit"     },
           { label: "Reboot",           action: "reboot"   },
           { label: "Exit to Terminal", action: "terminal" },
           { label: "Cancel",           action: "cancel"   }]
        : [{ label: "Yes", action: "quit" },
           { label: "No",  action: "cancel" }]

    function buildModel() {
        var cfg = appCore.get_settings()
        appSettings = cfg.app || {}
        installedModules = appCore.get_installed_modules()
        autostartSession = appCore.isAutostartSession()

        var items = []

        // APPLICATION section
        var colorOpts = ["Video 1","Late Night","Synthwave","Terminal","T-120","Amber","Kinescope","Neon Blue","Neon Pink","Harvest","Mint Grape","Garden Party","Picnic","SMPTE ECR 1-1978"]
        // Adding a new approach to add multiple custom themes at once
        var cThemes = appCore.getCustomColorSchemes()
        if (Object.keys(cThemes).length > 0) {
            for (var cTheme in cThemes) {
                if (!colorOpts.includes(cTheme) && Object.keys(cThemes[cTheme]).length === 5) colorOpts.push(cTheme)
            }
        }
        // Still support the single-theme approach
        var custom = appCore.getCustomColorScheme()
        if (!colorOpts.includes("Custom") && Object.keys(custom).length === 5) colorOpts.push("Custom")
        items.push({
            type: "list_single",
            key: "color_scheme",
            label: "Color Scheme",
            options: colorOpts,
            value: appSettings["color_scheme"] || "Video 1",
            description: "Choose your prefered color scheme\nPlease see the wiki for details on adding a custom one",
            moduleId: ""
        })

        // Start on Module — pick a module to auto-launch into on startup.
        // Only present enabled modules as options so disabled ones won't display.
        // The setting is keyed by module id and the picker shows the display name
        // If the stored id isn't an enabled module, the display falls back to None.
        var moduleOpts = ["None"] // display labels
        var moduleVals = ["None"] // stored values (module ids)
        var startupId = appSettings["startup_module"] || "None"
        var startupValue = "None"
        for (var mi = 0; mi < installedModules.length; mi++) {
            if (!installedModules[mi].enabled) continue
            moduleOpts.push(installedModules[mi].name)
            moduleVals.push(installedModules[mi].id)
            if (installedModules[mi].id === startupId) startupValue = installedModules[mi].name
        }
        items.push({
            type: "list_single",
            key: "startup_module",
            label: "Start on Module",
            options: moduleOpts,
            values: moduleVals,
            value: startupValue,
            description: "Directly launch into a specific module on startup",
            moduleId: ""
        })

        // Smooth Playback — only shown on devices whose smooth decode path can't
        // crop/zoom (the Pi 3 overlay path). Default ON; turning it off restores the
        // crop-capable video output. Takes effect on the next video.
        if (mpvController.hasSmoothPlaybackTradeoff()) {
            items.push({
                type: "list_single",
                key: "smooth_playback",
                label: "1080p Playback",
                options: ["On", "Off"],
                value: appSettings["smooth_playback"] || "On",
                description: "[ON] Enable 1080p content playback, crop will not function\n[OFF] Enable crop, 1080p content playback will stutter",
                moduleId: ""
            })
        }

        // Auto Crop — default crop (panscan) state for every video. Off by default;
        // crop can still be toggled live during playback via the mpv OSC.
        items.push({
            type: "list_single",
            key: "auto_crop",
            label: "Auto Crop",
            options: ["Off", "On"],
            value: appSettings["auto_crop"] || "Off",
            description: "[ON] Video starts cropped to fill screen\n[OFF] Video starts at its original aspect ratio",
            moduleId: ""
        })

        // Video Output Range, the RGB range mpv converts YUV into. mpv's default
        // is full range; a display expecting studio (limited) levels renders that
        // as crushed blacks and blown whites, and the reverse reads as washed-out
        // gray. Takes effect on the next video.
        // The key keeps mpv's own name for the option; the label uses the wording
        // TVs and GPU drivers use for the same control (HDMI RGB range, DRM
        // "Broadcast RGB"), since that's what the setting is matching.
        items.push({
            type: "list_single",
            key: "video_output_levels",
            label: "Video Levels",
            options: ["Auto", "Limited", "Full"],
            value: appSettings["video_output_levels"] || "Auto",
            description: "Match the color range your display expects\n[LIMITED] If blacks crush  [FULL] If blacks look gray",
            moduleId: ""
        })

        // INTERFACE: switch between this fork's pointer + tile UI and the
        // original 240-MP interface (no pointer, text-list home screen).
        items.push({
            type: "list_single",
            key: "ui_style",
            label: "Interface",
            options: ["240-MWII", "ORIGINAL"],
            value: appSettings["ui_style"] || "240-MWII",
            description: "[240-MWII] Pointer + icon tiles  [ORIGINAL] Classic 240-MP menus",
            moduleId: ""
        })

        // SCREEN SAVER section — single control: OFF disables, a number sets the
        // timeout for both menu idle and playback pause (handled inside mpv).
        items.push({
            type: "list_single",
            key: "screensaver_timeout",
            label: "Screen Saver",
            options: ["OFF", "30", "60", "120"],
            value: appSettings["screensaver_timeout"] || "OFF",
            description: "Prevent CRT burn-in after seconds of inactivity or pause",
            moduleId: ""
        })

        // SCREEN SAVER STYLE: the bouncing tape logo in white (CLASSIC) or
        // fading through every theme's text color (COLOR), or flying through
        // pixel stars (STARFIELD).
        items.push({
            type: "list_single",
            key: "screensaver_style",
            label: "Screen Saver Style",
            options: ["CLASSIC", "COLOR", "STARFIELD"],
            value: appSettings["screensaver_style"] || "CLASSIC",
            description: "[CLASSIC] White tape logo  [COLOR] Fades through every theme's text color\n[STARFIELD] Fly through colored pixel stars (they follow the TV Guide music)",
            moduleId: ""
        })

        // VCR DISPLAY: brightness of the front-panel OLED (scripts/oled-clock.py
        // watches config.json for app.oled_brightness, 1-16).
        var ob = parseInt(appSettings["oled_brightness"])
        items.push({
            type: "brightness",
            key: "oled_brightness",
            label: "VCR Display Brightness",
            value: isNaN(ob) ? settingsRoot.oledLevels : Math.max(1, Math.min(settingsRoot.oledLevels, ob)),
            description: "Front-panel screen brightness\nSelect, then turn the knob (or use arrows) to adjust",
            moduleId: ""
        })

        // VCR DISPLAY ORIENTATION: which way up the OLED is drawn, to match how
        // the box sits (oled-clock.py watches config.json for app.oled_orientation).
        items.push({
            type: "list_single",
            key: "oled_orientation",
            label: "VCR Display Orientation",
            options: ["NORMAL", "FLIPPED"],
            value: appSettings["oled_orientation"] === "FLIPPED" ? "FLIPPED" : "NORMAL",
            description: "Turn the front-panel screen to match the box\n[NORMAL] Yellow strip at the bottom  [FLIPPED] Yellow strip on top",
            moduleId: ""
        })

        // PHONE APP: the web server the phone's remote and TV guide use
        // (src/companion/CompanionServer.cpp). OFF unpairs every phone.
        items.push({
            type: "list_single",
            key: "phone_app",
            label: "Phone App",
            options: ["OFF", "ON"],
            value: appSettings["phone_app"] === "ON" ? "ON" : "OFF",
            description: "On your phone's browser open " + (appCore.localIpAddress() || "<this ip>") + ":2400\nTurning it off unpairs every phone",
            moduleId: ""
        })

        // HDMI RESOLUTION (240-MWii): the screen mode on HDMI, applied when
        // 240-MP starts (src/main.cpp), remembered per screen; videos play in
        // the same mode. Only shown on HDMI (the screen it applies to).
        if (root.hdmiStartMode !== "" && root.hdmiScreen.key) {
            var hdmiSaved = appSettings["hdmi_resolutions"] || {}
            var hdmiRes = hdmiSaved[root.hdmiScreen.key] || root.hdmiStartMode
            items.push({
                type: "list_single",
                key: "hdmi_resolutions." + root.hdmiScreen.key,
                label: "HDMI Resolution",
                options: ["720P", "1080P", "AUTO"],
                value: hdmiRes,
                description: settingsRoot.hdmiDescription(hdmiRes),
                moduleId: ""
            })
        }

        // MODULES section — only show modules with has_settings
        var hasModuleSettings = false
        for (var i = 0; i < installedModules.length; i++) {
            if (installedModules[i].has_settings) { hasModuleSettings = true; break }
        }

        if (hasModuleSettings) {
            items.push({ type: "section", label: "Modules" })
            for (var j = 0; j < installedModules.length; j++) {
                var m = installedModules[j]
                if (m.has_settings) {
                    items.push({ type: "submenu", label: m.name, moduleId: m.id })
                }
            }
        }

        // SYSTEM section
        items.push({ type: "section", label: "Application" })
        items.push({
            type: "submenu",
            key: "remap_controls",
            label: "Controls",
            moduleId: ""
        })
        if (wifiManager.available) {
            items.push({
                type: "submenu",
                key: "wifi",
                label: "Wi-Fi",
                value: "",
                description: "Join a Wi-Fi network or check the signal",
                moduleId: ""
            })
        }
        if (bluetoothManager.available) {
            items.push({
                type: "submenu",
                key: "bluetooth",
                label: "Bluetooth",
                value: "",
                description: "Pair controllers, headphones and other devices, or manage paired ones",
                moduleId: ""
            })
        }
        items.push({
            type: "submenu",
            key: "software_update",
            label: "Update",
            moduleId: ""
        })
        items.push({ type: "quit", label: "Quit" })

        settingsItems = items

        // Restore saved position, or default to first selectable row
        if (navListState.currentIndex !== undefined) {
            settingsList.currentIndex = Math.min(navListState.currentIndex, items.length - 1)
        } else {
            for (var k = 0; k < items.length; k++) {
                if (items[k].type !== "section") {
                    settingsList.currentIndex = k
                    break
                }
            }
        }
        settingsList.positionViewAtIndex(settingsList.currentIndex, ListView.Contain)
    }

    function firstSelectableAfter(idx) {
        for (var i = idx + 1; i < settingsItems.length; i++) {
            if (settingsItems[i].type !== "section") return i
        }
        return settingsList.currentIndex
    }

    function firstSelectableBefore(idx) {
        for (var i = idx - 1; i >= 0; i--) {
            if (settingsItems[i].type !== "section") return i
        }
        return settingsList.currentIndex
    }

    Component.onCompleted: buildModel()

    // Header
    AppBar {
        iconSource: "../../assets/images/settings.svg"
        title: "Settings"
        subtitle: root.appVersion
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    // IP address
    property string ipAddress: ""
    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: settingsRoot.ipAddress = appCore.localIpAddress()
    }
    // Wi-Fi: pixel signal bars left of the IP address.
    WifiIcon {
        id: wifiIcon
        visible: root.wifiAvailable
        strength: root.wifiSignal
        connected: root.wifiConnected
        connecting: root.wifiConnecting
        radioOn: root.wifiRadioOn
        height: root.sh * 0.0333
        anchors.right: ipText.visible ? ipText.left : parent.right
        anchors.rightMargin: ipText.visible ? root.sw * 0.0125 : root.sw * 0.125
        anchors.top: parent.top
        anchors.topMargin: root.sh * 0.135
    }
    Text {
        id: ipText
        text: settingsRoot.ipAddress
        visible: settingsRoot.ipAddress !== ""
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: root.sh * 0.125 //60
        anchors.rightMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0291667 //14
        color: root.tertiaryColor
        font.family: root.globalFont
        font.capitalization: Font.AllUppercase
        topPadding: root.sh * 0.0125 //6
        rightPadding: root.sw * 0.00625 //4
    }

    ListView {
        id: settingsList
        model: settingsItems
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.25 //120
        anchors.leftMargin: root.sw * 0.115625 //74
        width: root.sw * 0.76875 //492
        height: root.sh * 0.525 //252
        clip: true
        focus: true

        // Knob clockwise sends Down, so Down/Right = brighter.
        Keys.onUpPressed: {
            if (settingsRoot.brightnessEditing) { settingsRoot.stepBrightness(-1); return }
            if (currentIndex > 0) currentIndex-- 
            else {
                currentIndex = settingsItems.length-1
            }
            while (settingsItems[currentIndex].type == "section") {
                currentIndex--
            }
            settingsList.positionViewAtIndex(currentIndex, ListView.Contain)
        }
        Keys.onDownPressed: {
            if (settingsRoot.brightnessEditing) { settingsRoot.stepBrightness(+1); return }
            if (currentIndex < count - 1) currentIndex++
            else currentIndex = 0
            while (settingsItems[currentIndex].type == "section") {
                currentIndex++
            }
            settingsList.positionViewAtIndex(currentIndex, ListView.Contain)
        }

        Keys.onLeftPressed: {
            var row = settingsItems[currentIndex]
            if (row && row.type === "brightness") { settingsRoot.stepBrightness(-1); return }
            if (row && row.type === "list_single") {
                var opts = row.options
                var idx = opts.indexOf(row.value)
                var newIdx = (idx - 1 + opts.length) % opts.length
                var newVal = opts[newIdx]
                // Display the label; persist the parallel value when one exists.
                var savedVal = row.values ? row.values[newIdx] : newVal
                var updated = settingsItems.slice()
                updated[currentIndex] = Object.assign({}, row, { value: newVal })
                var savedIndex = currentIndex
                settingsItems = updated
                currentIndex = savedIndex
                appCore.save_setting(row.moduleId, row.key, savedVal)
                settingsRoot.settingChanged(row.key, savedVal)
            }
        }

        Keys.onRightPressed: {
            var row = settingsItems[currentIndex]
            if (row && row.type === "brightness") { settingsRoot.stepBrightness(+1); return }
            if (row && row.type === "list_single") {
                var opts = row.options
                var idx = opts.indexOf(row.value)
                var newIdx = (idx + 1) % opts.length
                var newVal = opts[newIdx]
                // Display the label; persist the parallel value when one exists.
                var savedVal = row.values ? row.values[newIdx] : newVal
                var updated = settingsItems.slice()
                updated[currentIndex] = Object.assign({}, row, { value: newVal })
                var savedIndex = currentIndex
                settingsItems = updated
                currentIndex = savedIndex
                appCore.save_setting(row.moduleId, row.key, savedVal)
                settingsRoot.settingChanged(row.key, savedVal)
            }
        }

        Keys.onReturnPressed: {
            var row = settingsItems[currentIndex]
            if (row && row.type === "brightness") {
                settingsRoot.brightnessEditing = !settingsRoot.brightnessEditing
                return
            }
            // 240-MWii: Color Scheme opens the visual theme picker.
            if (row && row.key === "color_scheme" && root.tilesUI) {
                settingsRoot.navigateTo("views/ThemePicker.qml",
                                        { themes: row.options, current: row.value },
                                        { currentIndex: settingsList.currentIndex })
                return
            }
            // Select also steps a list_single forward, so a pointer click
            // (which only sends Select) can change options.
            if (row && row.type === "list_single") {
                var opts = row.options
                var newIdx = (opts.indexOf(row.value) + 1) % opts.length
                var newVal = opts[newIdx]
                var savedVal = row.values ? row.values[newIdx] : newVal
                var updated = settingsItems.slice()
                updated[currentIndex] = Object.assign({}, row, { value: newVal })
                var savedIndex = currentIndex
                settingsItems = updated
                currentIndex = savedIndex
                appCore.save_setting(row.moduleId, row.key, savedVal)
                settingsRoot.settingChanged(row.key, savedVal)
                return
            }
            if (row && row.type === "submenu") {
                if (row.key === "wifi")
                    settingsRoot.navigateTo("views/WifiSettings.qml", {}, { currentIndex: settingsList.currentIndex })
                else if (row.key === "bluetooth")
                    settingsRoot.navigateTo("views/BluetoothSettings.qml", {}, { currentIndex: settingsList.currentIndex })
                else if (row.key === "software_update")
                    settingsRoot.navigateTo("views/Update.qml", {}, { currentIndex: settingsList.currentIndex })
                else if (row.key === "remap_controls")
                    settingsRoot.navigateTo("views/RemapControls.qml", {}, { currentIndex: settingsList.currentIndex })
                else
                    settingsRoot.navigateTo("views/ModuleSettings.qml", { moduleId: row.moduleId }, { currentIndex: settingsList.currentIndex })
            } else if (row && row.type === "quit") {
                settingsRoot.quitChoiceIndex = 0
                settingsRoot.quitOverlayVisible = true
            }
        }

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                if (settingsRoot.brightnessEditing) {   // Back leaves adjust mode first
                    settingsRoot.brightnessEditing = false
                    event.accepted = true
                    return
                }
                settingsRoot.goBack()
                event.accepted = true
            }
        }

        delegate: Item {
            width: settingsList.width
            height: root.sh * 0.0583333 //28

            // --- SECTION LABEL ---
            Text {
                visible: modelData.type == "section"
                text: modelData.label || ""
                color: root.secondaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                anchors.verticalCenter: parent.verticalCenter
                topPadding: root.sh * 0.0020833 //1
                leftPadding: root.sw * 0.009375 //6
                rightPadding: root.sw * 0.009375 //6
                font.pixelSize: root.sh * 0.0291667 //14
            }

            // --- SELECTABLE ROW ---
            Rectangle {
                visible: modelData.type !== "section"
                anchors.fill: parent
                color: settingsList.currentIndex === index ? root.accentColor : "transparent"

                // Label
                Text {
                    text: modelData.label || ""
                    color: settingsList.currentIndex === index ? root.surfaceColor : root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    anchors.verticalCenter: parent.verticalCenter
                    x: 0
                    topPadding: root.sh * 0.0041667 //2
                    leftPadding: root.sw * 0.009375 //6
                    rightPadding: root.sw * 0.009375 //6
                    bottomPadding: root.sh * 0.00625 //3
                    font.pixelSize: root.sh * 0.05 //24
                }

                // Brightness bar (VCR Display Brightness row)
                Row {
                    id: brBar
                    visible: modelData.type === "brightness"
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: root.sw * 0.009375 //6
                    spacing: root.sw * 0.00625 //4
                    property bool sel: settingsList.currentIndex === index
                    property bool editing: sel && settingsRoot.brightnessEditing
                    property color fg: sel ? root.surfaceColor : root.primaryColor
                    property color dim: sel ? root.surfaceColor : root.tertiaryColor

                    Text {
                        text: "◄"
                        color: parent.dim
                        opacity: parent.editing && blink.on ? 0.3 : 1
                        font.family: root.globalFont
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: root.sh * 0.0375 //18
                    }
                    Row {
                        id: brSegs
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.sw * 0.003125 //2
                        Repeater {
                            model: settingsRoot.oledLevels
                            Rectangle {
                                width: root.sw * 0.0109375 //7
                                height: root.sh * 0.0333333 //16
                                color: index < brSegs.level ? brBar.fg : "transparent"
                                border.width: 1
                                border.color: brBar.dim
                            }
                        }
                        property int level: modelData.type === "brightness" ? modelData.value : 0
                    }
                    Text {
                        text: "►"
                        color: parent.dim
                        opacity: parent.editing && blink.on ? 0.3 : 1
                        font.family: root.globalFont
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: root.sh * 0.0375 //18
                    }
                }

                // Value / arrow indicator
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: root.sw * 0.009375 //6
                    spacing: root.sw * 0.00625 //4

                    Text {
                        visible: modelData.type === "list_single"
                        text: "\u25C4"
                        color: settingsList.currentIndex === index ? root.surfaceColor : root.tertiaryColor
                        font.family: root.globalFont
                        anchors.verticalCenter: parent.verticalCenter
                        topPadding: root.sh * 0.0041667 //2
                        bottomPadding: root.sh * 0.00625 //3
                        font.pixelSize: root.sh * 0.0375 //18
                    }
                    Text {
                        visible: modelData.type === "list_single"
                        text: modelData.value || ""
                        color: settingsList.currentIndex === index ? root.surfaceColor : root.primaryColor
                        font.family: root.globalFont
                        font.capitalization: Font.AllUppercase
                        anchors.verticalCenter: parent.verticalCenter
                        topPadding: root.sh * 0.0041667 //2
                        leftPadding: root.sw * 0.009375 //6
                        rightPadding: root.sw * 0.009375 //6
                        bottomPadding: root.sh * 0.00625 //3
                        font.pixelSize:root.sh * 0.05 //24
                    }
                    // Wi-Fi row: the network it's on, and its bars.
                    Text {
                        visible: modelData.key === "wifi"
                        text: !root.wifiRadioOn ? "OFF"
                              : root.wifiConnected ? root.wifiSsid
                              : root.wifiConnecting ? "CONNECTING" : "NOT CONNECTED"
                        width: Math.min(implicitWidth, root.sw * 0.3)
                        elide: Text.ElideRight
                        color: settingsList.currentIndex === index ? root.surfaceColor : root.primaryColor
                        font.family: root.globalFont
                        font.capitalization: Font.AllUppercase
                        anchors.verticalCenter: parent.verticalCenter
                        topPadding: root.sh * 0.0041667 //2
                        bottomPadding: root.sh * 0.00625 //3
                        font.pixelSize: root.sh * 0.0375
                    }
                    // Bluetooth row: off, or what's connected.
                    Text {
                        visible: modelData.key === "bluetooth"
                        text: !root.btPowered ? "OFF"
                              : root.btConnectedNames.length === 1 ? root.btConnectedNames[0]
                              : root.btConnectedNames.length > 1 ? root.btConnectedNames.length + " CONNECTED"
                              : "ON"
                        width: Math.min(implicitWidth, root.sw * 0.3)
                        elide: Text.ElideRight
                        color: settingsList.currentIndex === index ? root.surfaceColor : root.primaryColor
                        font.family: root.globalFont
                        font.capitalization: Font.AllUppercase
                        anchors.verticalCenter: parent.verticalCenter
                        topPadding: root.sh * 0.0041667 //2
                        bottomPadding: root.sh * 0.00625 //3
                        font.pixelSize: root.sh * 0.0375
                    }
                    WifiIcon {
                        visible: modelData.key === "wifi"
                        anchors.verticalCenter: parent.verticalCenter
                        strength: root.wifiSignal
                        connected: root.wifiConnected
                        connecting: root.wifiConnecting
                        radioOn: root.wifiRadioOn
                        color: settingsList.currentIndex === index ? root.surfaceColor : root.primaryColor
                        dimColor: settingsList.currentIndex === index ? root.surfaceColor : root.tertiaryColor
                    }
                    Text {
                        visible: modelData.type === "submenu" || modelData.type === "list_single"
                        text: "\u25BA"
                        color: settingsList.currentIndex === index ? root.surfaceColor : root.tertiaryColor
                        font.family: root.globalFont
                        anchors.verticalCenter: parent.verticalCenter
                        topPadding: root.sh * 0.0041667 //2
                        bottomPadding: root.sh * 0.00625 //3
                        font.pixelSize: root.sh * 0.0375 //18
                    }
                }
            }
        }
    }

    // Blinks the brightness row's arrows while adjusting.
    Timer {
        id: blink
        property bool on: false
        interval: 400; repeat: true
        running: settingsRoot.brightnessEditing
        onTriggered: on = !on
        onRunningChanged: on = false
    }

    // --- HELP TEXT --- (shown when a focused row has a description)
    Rectangle {
        id: rowHelpBackground
        property var currentRow: settingsRoot.settingsItems[settingsList.currentIndex]
        visible: !!(currentRow && currentRow.description)
        property color baseColor: root.primaryColor
        color: Qt.rgba(baseColor.r, baseColor.g, baseColor.b, 0.2)
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1583333 //76
        anchors.leftMargin: root.sw * 0.125 //80
        width: root.sw * 0.75 //480
        height: root.sh * 0.0583333 //28
        clip: true
        Text {
            id: rowHelp
            text: settingsRoot.brightnessEditing
                  ? "TURN THE KNOB OR USE ARROWS TO ADJUST
" + root.hints.select + " OR " + root.hints.back + ": DONE"
                  : (rowHelpBackground.currentRow && rowHelpBackground.currentRow.description) || ""
            color: root.primaryColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.0291667 //14
            wrapMode: Text.WordWrap
            anchors.fill: parent
            anchors.margins: root.sw * 0.0125 //6
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    // --- FOOTER ---
    Text {
        id: footer
        text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.change + ":CHANGE " + root.hints.select + ":SELECT"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }

    // --- QUIT CONFIRMATION OVERLAY ---
    Rectangle {
        anchors.fill: parent
        color: root.surfaceColor
        visible: quitOverlayVisible
        focus: quitOverlayVisible

        Keys.onUpPressed:   { quitChoiceIndex = Math.max(0, quitChoiceIndex - 1) }
        Keys.onDownPressed: { quitChoiceIndex = Math.min(quitOptions.length - 1, quitChoiceIndex + 1) }
        Keys.onReturnPressed: {
            var act = quitOptions[quitChoiceIndex].action
            if (act === "quit")          Qt.quit()
            else if (act === "reboot")   Qt.exit(12)   // matches EXIT_STATUS check in 240mp-stop
            else if (act === "terminal") Qt.exit(10)   // matches EXIT_STATUS check in 240mp-stop
            else { quitOverlayVisible = false; settingsList.forceActiveFocus() }
        }
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
                quitOverlayVisible = false
                settingsList.forceActiveFocus()
                event.accepted = true
            }
        }

        Rectangle {
            color: root.surfaceColor
            anchors.centerIn: parent
            width: root.sw * 0.76875   //492
            height: root.sh * 0.2833333 //136

            Column {
                id: quitDialogColumn
                anchors.fill: parent
                spacing: root.sh * 0.05 //24

                Text {
                    text: "REALLY QUIT?"
                    color: root.secondaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.0333333 //16
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                Column {
                    Repeater {
                        model: quitOptions
                        delegate: Item {
                            width: quitDialogColumn.width
                            height: root.sh * 0.0583333 //28

                            Rectangle {
                                anchors.fill: quitOptionText
                                color: root.accentColor
                                visible: index === quitChoiceIndex
                            }

                            Text {
                                id: quitOptionText
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData.label
                                color: index === quitChoiceIndex ? root.surfaceColor : root.primaryColor
                                font.family: root.globalFont
                                font.capitalization: Font.AllUppercase
                                topPadding: root.sh * 0.0041667 //2
                                leftPadding: root.sw * 0.009375 //6
                                rightPadding: root.sw * 0.009375 //6
                                bottomPadding: root.sh * 0.00625 //3
                                font.pixelSize: root.sh * 0.05 //24
                            }
                        }
                    }
                }

                Text {
                    text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
                    color: root.tertiaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.0333333 //16
                    anchors.horizontalCenter: parent.horizontalCenter
                }
            }
        }
    }
}
