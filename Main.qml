import QtQuick
import QtQuick.Window
import QtQuick.Effects
import Components

Window {
    id: root
    flags: Qt.FramelessWindowHint | Qt.Window
    x:      Qt.platform.os === "osx" ? macScreenX      : Screen.virtualX
    y:      Qt.platform.os === "osx" ? macScreenY      : Screen.virtualY
    width:  Qt.platform.os === "osx" ? macScreenWidth  : Screen.width
    height: Qt.platform.os === "osx" ? macScreenHeight : Screen.height
    // macOS uses manual geometry (the target display chosen by the app-level
    // "display_index" setting, resolved in main.cpp) + a native fullscreen
    // call to keep the mpv-over-window layering intact. Everywhere else,
    // request true fullscreen so a desktop compositor's panel/dock (KDE on the
    // Steam Deck, labwc on the Pi) is covered rather than left stacked on top;
    // the Screen.* bindings track the window's screen, so they follow the
    // display_index move main.cpp performs after load. Headless EGLFS is
    // already fullscreen, so this is a no-op there.
    visibility: Qt.platform.os === "osx" ? Window.AutomaticVisibility
                                         : Window.FullScreen
    visible: true
    color: root.surfaceColor

    // --- Color Schemes ---
    readonly property var themes: ({
        "Video 1": {
            "primary": "#FFFFFF",
            "secondary": "#C2BFE4",
            "tertiary": "#8480C9",
            "surface": "#0A0094",
            "accent": "#AECFFF"
        },
        "Late Night": {
            "primary": "#FFFFFF",
            "secondary": "#A1A1A1",
            "tertiary": "#444444",
            "surface": "#000000",
            "accent": "#FFD900"
        },
        "Synthwave": {
            "primary": "#FFFFFF",
            "secondary": "#D48BFF",
            "tertiary": "#7836B5",
            "surface": "#12012B",
            "accent": "#00E5FF"
        },
        "Terminal": {
            "primary": "#4AF626",
            "secondary": "#32A81B",
            "tertiary": "#1A590E",
            "surface": "#000000",
            "accent": "#4AF626"
        },
        "T-120": {
            "primary": "#000000",
            "secondary": "#818181",
            "tertiary": "#df9c27",
            "surface": "#FAF5E8",
            "accent": "#EE442F"
        },
        "Amber": {
            "primary": "#FFB000",
            "secondary": "#B37B00",
            "tertiary": "#B37B00",
            "surface": "#000000",
            "accent": "#FFEE11"
        },
        "Kinescope": {
            "primary": "#FFFFFF",
            "secondary": "#9E9E9E",
            "tertiary": "#424242",
            "surface": "#121212",
            "accent": "#FFFFFF"
        },
        // 240-MWii: black screen, light-blue neon text, icons and borders.
        "Neon Blue": {
            "primary": "#8FF4FF",
            "secondary": "#4FC8F0",
            "tertiary": "#1E7FB0",
            "surface": "#000000",
            "accent": "#00D9FF"
        },
        // 240-MWii: neon light pink and light blue over dark gray.
        "Neon Pink": {
            "primary": "#FF9CE6",
            "secondary": "#9EE6FF",
            "tertiary": "#5E7A99",
            "surface": "#262629",
            "accent": "#7FD8FF"
        },
        // 240-MWii: yellow text, orange and green details over brown.
        "Harvest": {
            "primary": "#FFD84A",
            "secondary": "#FF9A3C",
            "tertiary": "#6E8A3A",
            "surface": "#3A2414",
            "accent": "#9ED35A"
        },
        // 240-MWii: mint green text, purple details over black.
        "Mint Grape": {
            "primary": "#9DFFD6",
            "secondary": "#C59BFF",
            "tertiary": "#5E3A99",
            "surface": "#000000",
            "accent": "#B07CFF"
        },
        // 240-MWii: kelly green text, pastel pink details over warm cream.
        "Garden Party": {
            "primary": "#2E8B1E",
            "secondary": "#4CBB17",
            "tertiary": "#F2A7C3",
            "surface": "#FBF1DC",
            "accent": "#EE8FB4"
        },
        // 240-MWii: red text, kelly green and yellow details over warm cream.
        "Picnic": {
            "primary": "#C41E24",
            "secondary": "#2E8B1E",
            "tertiary": "#E8B400",
            "surface": "#FBF1DC",
            "accent": "#3A9E1C"
        },
        "SMPTE ECR 1-1978": {  // 75% max 0xFF == 0xBF, 40% max 0xFF == 0x66, 7.5% max 0xFF == 0x13; 75/7.5 targets per https://en.wikipedia.org/wiki/SMPTE_color_bars#Analog_NTSC - mixed with 40% in "off channels" to both wash out and improve contrast
            "primary": "#BFBFBF",
            "secondary": "#66BF66",
            "tertiary": "#6666BF",
            "surface": "#131313",
            "accent": "#BF6666"
        }
    })
    property var allThemes: themes  // may gain a "Custom" entry on startup
    property string currentTheme: "Video 1"
    property string primaryColor:   (allThemes[currentTheme] || allThemes["Video 1"]).primary
    property string secondaryColor: (allThemes[currentTheme] || allThemes["Video 1"]).secondary
    property string tertiaryColor:  (allThemes[currentTheme] || allThemes["Video 1"]).tertiary
    property string surfaceColor:   (allThemes[currentTheme] || allThemes["Video 1"]).surface
    property string accentColor:    (allThemes[currentTheme] || allThemes["Video 1"]).accent

    // 240-MWii: Wi-Fi status (WifiManager), mirrored here so views bind to
    // root.* (teardown-safe) rather than the context property.
    readonly property bool wifiAvailable:  wifiManager.available
    // Settings > HDMI Resolution: the HDMI screen found at start-up
    // ({ key, name, value }; empty when not on HDMI), and its setting then.
    readonly property var hdmiScreen: (typeof hdmiScreenAtStart === "object" && hdmiScreenAtStart) ? hdmiScreenAtStart : ({})
    readonly property string hdmiStartMode: hdmiScreen.value || ""
    readonly property bool wifiRadioOn:    wifiManager.radioOn
    readonly property bool wifiConnected:  wifiManager.connected
    readonly property bool wifiConnecting: wifiManager.connecting || wifiManager.busy
    readonly property string wifiSsid:     wifiManager.ssid
    readonly property int wifiSignal:      wifiManager.signal
    // Bluetooth status (BluetoothManager), mirrored the same way.
    readonly property bool btAvailable:  bluetoothManager.available
    readonly property bool btPowered:    bluetoothManager.powered
    readonly property bool btScanning:   bluetoothManager.scanning
    readonly property bool btBusy:       bluetoothManager.busy
    readonly property var btConnectedNames: bluetoothManager.connectedNames

    readonly property real sw: width
    readonly property real sh: height

    Connections {
        target: appCore
        function onAppSettingChanged(key, value) {
            if (key === "color_scheme") {
                root.currentTheme = value
            } else if (key === "ui_style") {
                root.pointerEnabled = (value !== "ORIGINAL")
            } else if (key === "screensaver_style") {
                root.screenSaverColor = (value === "COLOR")
                root.screenSaverStars = (value === "STARFIELD")
            } else if (key === "screensaver_timeout") {
                var sec = parseInt(value)
                if (sec > 0) {
                    idleTracker.threshold = sec
                    idleTracker.enabled = true
                } else {  // "OFF"
                    idleTracker.enabled = false
                    if (screenSaverActive) screenSaverActive = false
                }
            }
        }
    }

    Component.onCompleted: {
        var cfg = appCore.get_settings()

        var cThemes = appCore.getCustomColorSchemes()
        if (Object.keys(cThemes).length > 0) {
            var t = Object.assign({}, themes, root.allThemes)
            for (var cTheme in cThemes) {
                if (Object.keys(cThemes[cTheme]).length === 5) {
                    t[cTheme] = cThemes[cTheme]
                }
            }
            root.allThemes = t
        }

        var custom = appCore.getCustomColorScheme()
        if (Object.keys(custom).length === 5) {
            var t = Object.assign({}, themes, root.allThemes)
            t["Custom"] = custom
            root.allThemes = t
        }

        var savedTheme = (cfg.app && cfg.app.color_scheme) || "Video 1"
        if (savedTheme === "Custom" && !root.allThemes["Custom"]) {
            appCore.save_setting("", "color_scheme", "Video 1")
            savedTheme = "Video 1"
        }
        root.currentTheme = savedTheme

        // Interface style: "240-MWII" (pointer + tiles) or "ORIGINAL".
        root.pointerEnabled = !(cfg.app && cfg.app.ui_style === "ORIGINAL")

        // Screensaver: the tracker starts disabled; this is the single place the
        // saved setting is applied (live changes land in onAppSettingChanged above,
        // mirroring color_scheme). parseInt("OFF") is NaN, so OFF stays disabled.
        root.screenSaverColor = (cfg.app && cfg.app.screensaver_style) === "COLOR"
        root.screenSaverStars = (cfg.app && cfg.app.screensaver_style) === "STARFIELD"
        var ssSec = parseInt(cfg.app && cfg.app.screensaver_timeout)
        if (ssSec > 0) {
            idleTracker.threshold = ssSec
            idleTracker.enabled = true
        }

        // Break declarative bindings on macOS so the C++ NSWindow override
        // in forceWindowFullScreenOnScreen() isn't immediately re-fought by QML.
        if (Qt.platform.os === "osx") {
            root.x = macScreenX
            root.y = macScreenY
            root.width = macScreenWidth
            root.height = macScreenHeight
        }
    }
    
    FontLoader {
        id: font; source: "assets/fonts/VCR_OSD_MONO_1.001.ttf"
    }
    // Unifont fills in glyphs VCR OSD Mono doesn't have (CJK, Hangul, etc.),
    // it's a bitmap-style font so it actually matches the retro CRT look
    // instead of a mismatched serif/sans fallback. This Qt build's font value
    // type has no font.families (checked plugins.qmltypes: family only), so
    // loading it here just registers it with Qt's fontconfig-backed font
    // database; Qt's own missing-glyph fallback then picks it up for every
    // existing font.family: root.globalFont binding with no further changes.
    FontLoader {
        id: unifontLoader; source: "assets/fonts/unifont.otf"
    }
    property string globalFont: font.name;

    // --- INPUT / APP INFO MIRRORS ---
    // Views must bind these via `root.*`, never the appCore/inputManager
    // context properties directly: when the module Loader swaps views, the
    // dying view's context properties resolve to null and any binding on them
    // throws a TypeError during teardown. id-resolved `root.*` stays valid
    // (root lives as long as the app), so these mirrors are teardown-safe.
    // The null guards absorb the same nulling here at app shutdown, when the
    // engine invalidates the root context itself.
    readonly property var hints: inputManager ? inputManager.hints : ({})
    readonly property string appVersion: appCore ? appCore.appVersion : ""

    // --- POINTER (air mouse) ---
    // Views that opt in with pointerActivate() compare against this to draw a
    // hover state. Bound through root like hints, so it's teardown-safe.
    property bool pointerEnabled: true
    // Tile layouts (TileGrid / PosterTile) follow the same Interface setting.
    readonly property bool tilesUI: pointerEnabled
    // The knob's button counts as hovered too (see KNOB below).
    readonly property var pointerHoverItem: knobItem || pointerLayer.hoverItem

    // --- KNOB (240-MWii) ---
    // InputManager calls knobStep(+1 / -1) for each turn of the front-panel
    // knob (it tells knob turns from arrow keys by the marker key the knob
    // script sends first). In the tile interface a turn walks the focused
    // tiles in reading order: across a row, then the first tile of the next.
    // Past the last tile (or before the first) it moves on to the screen's
    // other buttons, the ones the pointer can click (e.g. SETTINGS), in
    // reading order, then round to the tiles again. Select presses the button
    // the knob is on. Returns false to leave the turn a plain Up/Down: the
    // ORIGINAL interface, a video or script running, or focus on a list.
    property var knobItem: null      // the button the knob is on, or null
    property var knobGrid: null      // the tiles it came from

    function knobIsTiles(it) {
        if (!it || it.currentIndex === undefined || it.count === undefined
                || it.contentItem === undefined) return false
        if (it.cellWidth !== undefined)              // GridView / TileGrid
            return it.tiled === undefined || it.tiled === true
        return it.orientation === ListView.Horizontal  // a strip of tiles
    }
    function knobColumns(g) {
        if (g.cellWidth === undefined) return Math.max(1, g.count)
        if (g.columns !== undefined) return Math.max(1, g.columns)
        return Math.max(1, Math.floor((g.width + 1) / g.cellWidth))
    }

    // Visible pointer-clickable items on the current screen (outside the
    // tiles), in reading order.
    function knobButtons(grid) {
        var out = []
        function visit(it) {
            if (!it || !it.visible || it.opacity <= 0 || it === grid) return
            if (typeof it.pointerActivate === "function") {
                if (it.width > 0 && it.height > 0) {
                    var p = it.mapToItem(null, 0, 0)
                    if (p.x + it.width > 0 && p.y + it.height > 0
                            && p.x < root.width && p.y < root.height)
                        out.push({ item: it, x: p.x, y: p.y })
                }
                return
            }
            var kids = it.children
            for (var i = 0; i < kids.length; i++) visit(kids[i])
        }
        var top = moduleLoader.item
        if (top) {
            var kids = top.children
            for (var i = 0; i < kids.length; i++) visit(kids[i])
        }
        var rowTol = root.sh * 0.02
        out.sort(function(a, b) {
            return Math.abs(a.y - b.y) > rowTol ? a.y - b.y : a.x - b.x
        })
        return out.map(function(o) { return o.item })
    }

    // Move the tiles' highlight by one, through the view's own arrow-key
    // handling for TileGrids (so letter bars, paging etc. follow along).
    function knobMoveTile(g, dir) {
        var n = g.count, cols = knobColumns(g), i = g.currentIndex
        var t = (i + dir + n) % n
        if (g.gridRight === undefined) { g.currentIndex = t; return }
        if (dir > 0 && i === n - 1) { inputManager.triggerAction("down"); return }   // wraps to 0
        if (dir < 0 && i === 0)     { inputManager.triggerAction("up");   return }   // wraps to last
        if (Math.floor(t / cols) === Math.floor(i / cols)) {
            inputManager.triggerAction(dir > 0 ? "right" : "left")
        } else if (dir > 0) {
            // End of a row: down, then left to the start of the next row.
            inputManager.triggerAction("down")
            var landed = Math.min(i + cols, n - 1)
            for (var k = 0; k < landed % cols; k++) inputManager.triggerAction("left")
        } else {
            // Start of a row: up, then right to the end of the row above.
            inputManager.triggerAction("up")
            for (var j = 0; j < cols - 1; j++) inputManager.triggerAction("right")
        }
    }

    function knobSelect(b) {
        root.knobItem = b
        if (typeof b.pointerHover === "function") b.pointerHover()
    }

    function knobExit() {
        var g = root.knobGrid
        root.knobItem = null
        root.knobGrid = null
        if (g && g.visible) g.forceActiveFocus()
        else if (moduleLoader.item) moduleLoader.item.forceActiveFocus()
    }

    // Typed, so C++ gets a plain bool back (an untyped function's result can
    // arrive wrapped and read as false).
    property int _knobLog: 0
    function knobDecline(why) {
        if (root._knobLog < 10) {
            root._knobLog++
            console.info("[knob] left as Up/Down: " + why)
        }
        return false
    }
    function knobStep(dir: int): bool {
        // A screen can take the turn itself (the TV Guide's info card steps
        // through its buttons): the nearest knobTurn(dir) above the focus.
        for (var h = root.activeFocusItem; h; h = h.parent) {
            if (typeof h.knobTurn === "function") {
                if (h.knobTurn(dir)) return true
                break
            }
        }
        if (!root.tilesUI) return knobDecline("ORIGINAL interface")
        if (root.screenSaverActive) return knobDecline("screen saver")
        if (idleTracker.mpvActive || idleTracker.scriptActive)
            return knobDecline("video or script running")
        if (root.knobItem) {
            var g0 = root.knobGrid
            var bs = g0 ? knobButtons(g0) : []
            var at = bs.indexOf(root.knobItem)
            if (at >= 0 && at + dir >= 0 && at + dir < bs.length) {
                knobSelect(bs[at + dir])
                return true
            }
            // Off the end of the buttons: back to the first / last tile.
            knobExit()
            if (g0 && knobIsTiles(g0) && g0.count > 0) {
                var edge = dir > 0 ? g0.count - 1 : 0
                if (g0.currentIndex !== edge) g0.currentIndex = edge
                knobMoveTile(g0, dir)
            }
            return true
        }
        // The focused item, or the nearest tiles above it (focus can sit on
        // something inside the grid).
        var g = root.activeFocusItem
        while (g && g !== moduleLoader && !knobIsTiles(g)) g = g.parent
        if (!g || g === moduleLoader || g.count === 0)
            return knobDecline("focus isn't on tiles (" + root.activeFocusItem + ")")
        if (g.currentIndex < 0) { g.currentIndex = 0; return true }
        var last = dir > 0 ? g.currentIndex >= g.count - 1 : g.currentIndex <= 0
        if (last) {
            var btns = knobButtons(g)
            if (btns.length > 0) {
                root.knobGrid = g
                knobCatcher.forceActiveFocus()
                knobSelect(btns[dir > 0 ? 0 : btns.length - 1])
                return true
            }
        }
        knobMoveTile(g, dir)
        return true
    }

    // Holds focus while the knob is on a button, so the tiles' own keys
    // don't act; any other key hands focus back to the tiles first.
    Item {
        id: knobCatcher
        Keys.onPressed: (event) => {
            event.accepted = true
            var b = root.knobItem
            var k = event.key
            root.knobExit()
            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                if (b) b.pointerActivate()
                return
            }
            var action = k === Qt.Key_Up ? "up" : k === Qt.Key_Down ? "down"
                       : k === Qt.Key_Left ? "left" : k === Qt.Key_Right ? "right"
                       : (k === Qt.Key_Escape || k === Qt.Key_Backspace || k === Qt.Key_Back) ? "back"
                       : k === Qt.Key_Space ? "play_pause"
                       : (k === Qt.Key_Menu || k === Qt.Key_M) ? "move" : ""
            if (action !== "") inputManager.triggerAction(action)
        }
    }

    // --- SCREEN SAVER STATE ---
    property bool screenSaverActive: false
    // Screen Saver Style COLOR: the tape logo fades through every theme's text
    // (primary) color instead of staying white.
    property bool screenSaverColor: false
    // Screen Saver Style STARFIELD: flying through pixel stars instead of logos.
    property bool screenSaverStars: false

    // Every theme's text color, built-ins plus custom ones, in theme order and
    // de-duplicated. Near-black text (T-120's) is skipped: it would vanish on
    // the saver's black background. The gray theme text becomes neon pink.
    function screenSaverPalette() {
        var out = []
        for (var name in root.allThemes) {
            var c = String(root.allThemes[name].primary || "").toUpperCase()
            if (c === "#BFBFBF") c = "#FF2EC4"
            if (!/^#[0-9A-F]{6}$/.test(c) || out.indexOf(c) >= 0) continue
            var r = parseInt(c.substr(1, 2), 16), g = parseInt(c.substr(3, 2), 16),
                b = parseInt(c.substr(5, 2), 16)
            if (0.299 * r + 0.587 * g + 0.114 * b < 60) continue
            out.push(c)
        }
        return out.length ? out : ["#FFFFFF"]
    }

    // Playback counts as user activity even when no key started it (an NFC
    // card tap launches mpv directly). If the saver was showing at launch,
    // nothing key-driven ever reaches its dismiss handler — focus has moved
    // into the module's player view — so clear it on playback transitions.
    function dismissScreenSaver() {
        if (!screenSaverActive) return
        screenSaverActive = false
        moduleLoader.forceActiveFocus()
    }

    // --- APP-LEVEL NAV STACK ---
    property var appNavStack: []
    property var appCurrentParams: ({})
    property bool _startupNavigated: false

    // --- PHONE APP (240-MWii, src/companion/CompanionServer.cpp) ---
    // The server calls these by name. Typed, so C++ gets plain strings back
    // (see knobStep). JSON: what's open, for the phone's screens.
    //
    // The player on screen: the TV Guide's channel (Watch.qml) or a module's
    // Player, found from the focus up like knobStep does.
    function companionView() {
        for (var h = root.activeFocusItem; h; h = h.parent)
            if (typeof h.tuneChannel === "function" || h.itemTitle !== undefined
                    || h.videoTitle !== undefined) return h
        return null
    }
    function companionInfo(): string {
        var v = companionView()
        var m = moduleLoader.item
        var list = v ? v.episodeList : null
        var show = list ? String(list.show || "") : ""
        // "S1 E2" in front of the title, when the list has it.
        var title = v ? String(v.itemTitle || v.videoTitle || "") : ""
        if (list && list.items) {
            for (var i = 0; i < list.items.length; i++) {
                var it = list.items[i]
                if (it.id !== list.current) continue
                show += (it.s > 0 ? "  S" + it.s : "  SP") + " E" + it.e
                break
            }
        }
        return JSON.stringify({
            module: m && m.moduleName ? String(m.moduleName) : "",
            guideChannel: v && typeof v.tuneChannel === "function" ? v.channel : -1,
            title: title, show: show,
            skip: !!(v && v.activeSegment), episodes: !!list,
            theme: { bg: String(root.surfaceColor), acc: String(root.accentColor),
                     text: String(root.primaryColor), sec: String(root.secondaryColor),
                     dim: String(root.tertiaryColor) } })
    }
    function companionEpisodes(): string {
        var v = companionView()
        return JSON.stringify(v && v.episodeList ? v.episodeList : ({}))
    }
    // Watch a TV Guide channel, from wherever the app is. "" = done.
    function companionTune(index: int): string {
        if (idleTracker.scriptActive) return "A GAME OR SCRIPT IS RUNNING"
        root.dismissScreenSaver()
        idleTracker.resetActivity()
        var m = moduleLoader.item
        if (m && typeof m.companionTune === "function") {
            m.companionTune(index)
            return ""
        }
        var entry = appCore.module_entry_point("com.240mp.tv_guide")
        if (!entry) return "THE TV GUIDE ISN'T INSTALLED"
        // Back from the guide then goes to the home screen.
        root.appNavStack = [{ source: Qt.resolvedUrl("views/ModuleList.qml"), params: {}, listState: {} }]
        root.appCurrentParams = {}
        // A video playing in another module is replaced by the channel's.
        moduleLoader.setSource(entry, { "navParams": { tuneChannel: index } })
        return ""
    }
    // To the home screen, stopping whatever plays.
    function companionHome(unused: int): string {
        if (idleTracker.scriptActive) return "A GAME OR SCRIPT IS RUNNING"
        root.dismissScreenSaver()
        idleTracker.resetActivity()
        root.appNavStack = []
        root.appCurrentParams = {}
        moduleLoader.setSource("views/ModuleList.qml")
        mpvController.stop()
        return ""
    }

    // --- MPV PLAYBACK TRACKING ---
    // Block the screen saver while mpv is playing so it never flashes during or
    // immediately after playback. The core guard is in IdleTracker (mpvActive
    // property), which also resets the idle timer on transitions.
    Connections {
        target: mpvController
        function onPositionChanged(ms) {
            if (ms > 0 && !idleTracker.mpvActive) {
                idleTracker.mpvActive = true
                idleTracker.resetActivity()
                root.dismissScreenSaver()
            }
        }
        function onPlaybackEnded(finalPositionMs, finalDurationMs, reason) {
            idleTracker.mpvActive = false
            idleTracker.resetActivity()
            root.dismissScreenSaver()
        }
    }

    // A running user script suppresses the screen saver too — a takeover script
    // owns the display, and even a console one is legitimately silent for as long
    // as it takes. Its own flag rather than reusing mpvActive, so ending one
    // session can't unblock the saver while the other is still going.
    Connections {
        target: scriptsBackend
        function onScriptRunningChanged() {
            idleTracker.scriptActive = scriptsBackend.scriptBusy
            idleTracker.resetActivity()
            if (!scriptsBackend.scriptBusy)
                root.dismissScreenSaver()
        }
    }

    // --- MODULE LOADER ---
    Loader {
        id: moduleLoader;
        anchors.fill: parent;
        focus: true;
        source: "views/ModuleList.qml";

        Keys.onPressed: (event) => {
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Q) {
                Qt.quit()
            }
        }

        // 240-MWii: a screen that fails to load (a QML error) would leave a
        // black screen with nothing to take keys; go back to the last one.
        onStatusChanged: {
            if (status !== Loader.Error) return
            console.warn("[Main] couldn't load " + source + "; going back")
            if (root.appNavStack.length === 0) {
                if (String(source).indexOf("views/ModuleList.qml") < 0) setSource("views/ModuleList.qml")
                return
            }
            var prev = root.appNavStack.pop()
            root.appCurrentParams = prev.params
            Qt.callLater(function() {
                moduleLoader.setSource(prev.source, { "navParams": prev.params, "navListState": prev.listState || {} })
            })
        }

        onLoaded: {
            root.knobItem = null
            root.knobGrid = null
            item.forceActiveFocus()
            if (!root._startupNavigated) {
                root._startupNavigated = true
                var entryPoint = appCore.startupModuleEntryPoint()
                if (entryPoint) {
                    root.appNavStack.push({
                        source: moduleLoader.source,
                        params: root.appCurrentParams,
                        listState: {}
                    })
                    moduleLoader.setSource(entryPoint, { "navParams": { fromAppStartup: true } })
                }
            }
        }

        Connections {
            target: moduleLoader.item
            ignoreUnknownSignals: true

            function onNavigateTo(path, params, listState) {
                root.appNavStack.push({ source: moduleLoader.source, params: root.appCurrentParams, listState: listState || {} })
                root.appCurrentParams = params || {}
                moduleLoader.setSource(path, { "navParams": params || {} })
            }

            function onGoBack() {
                if (root.appNavStack.length === 0) return
                var prev = root.appNavStack.pop()
                root.appCurrentParams = prev.params
                moduleLoader.setSource(prev.source, { "navParams": prev.params, "navListState": prev.listState || {} })
            }

        }
    }

    // --- PHONE APP PAIRING CODE ---
    // Over a video mpv draws it instead (scripts/mpv-companion.lua).
    Rectangle {
        z: 10001
        visible: companionServer ? companionServer.pairingCode !== "" : false
        anchors.centerIn: parent
        width: root.sw * 0.62
        height: root.sh * 0.32
        color: root.surfaceColor
        border.width: Math.max(2, root.sh * 0.005)
        border.color: root.accentColor
        Column {
            anchors.centerIn: parent
            spacing: root.sh * 0.03
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "PHONE APP CODE"
                color: root.secondaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.04
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: companionServer ? companionServer.pairingCode : ""
                color: root.primaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.12
            }
        }
    }

    // --- POINTER LAYER ---
    // Above the views, below the screen saver. Turns hover/clicks/wheel into
    // the same actions a gamepad sends; see the component for the contract.
    PointerLayer {
        id: pointerLayer
        anchors.fill: parent
        z: 9000
        target: moduleLoader
        active: root.pointerEnabled
        suspended: idleTracker.mpvActive || idleTracker.scriptActive
        onActivity: {
            idleTracker.resetActivity()
            // The pointer takes over from the knob.
            if (root.knobItem) root.knobExit()
        }
        interceptClick: function() {
            if (!root.screenSaverActive) return false
            root.dismissScreenSaver()
            return true
        }
    }

    // --- SCREEN SAVER (Idle Tracker integration) ---
    Connections {
        target: idleTracker
        function onActiveChanged() {
            // Only show on active → true; never hide here — the overlay's
            // key handler owns dismissal, preventing the C++ event filter's
            // synchronous reset from stealing the key from QML.
            if (idleTracker.active && idleTracker.enabled) {
                if (!screenSaverActive) {
                    root.knobItem = null
                    root.knobGrid = null
                    if (root.screenSaverStars) starField.start()
                    else screenSaverOverlay.startLogos()
                    screenSaverActive = true
                    screenSaverOverlay.forceActiveFocus()
                }
            }
        }
    }

    Item {
        id: screenSaverOverlay
        anchors.fill: parent
        visible: screenSaverActive
        z: 9999
        focus: visible

        // Solid black background — no transparency so it serves as a true
        // CRT burn-in prevention black frame between the logo bounces.
        Rectangle {
            anchors.fill: parent
            color: "#000000"
        }

        // Bouncing logos — classic DVD player screen saver. CLASSIC shows one
        // white tape logo. COLOR starts with one (randomly the tape or the TV
        // Guide TV) and after splitMs splits off the other one, so there's
        // one of each; each jumps to the next theme text color whenever it hits an edge.
        Repeater {
            id: logos
            model: screenSaverOverlay.maxLogos

            Item {
                id: logo
                visible: index < screenSaverOverlay.logoCount && !root.screenSaverStars
                width: logoImg.width
                height: logoImg.height

                property real vx: 0
                property real vy: 0
                property int tintIdx: 0
                property color tint: "#FFFFFF"
                property bool tv: false     // TV Guide TV instead of the tape
                // A just-split copy starts on top of its parent: it passes
                // through other logos until it's clear of them all.
                property bool ghost: false

                function setTint(i) {
                    var n = screenSaverOverlay.tints.length
                    tintIdx = ((i % n) + n) % n
                    tint = screenSaverOverlay.tints[tintIdx]
                }

                // Source only: drawn through the effect below (hidden the
                // same way AppBar hides its tinted icon).
                Image {
                    id: logoImg
                    visible: false
                    source: logo.tv ? "modules/tv_guide/assets/images/logo.svg"
                                    : "assets/images/logo.svg"
                    // The TV is twice the tape's width.
                    sourceSize.width: root.sw * (logo.tv ? 0.1 : 0.05)
                    sourceSize.height: root.sw * (logo.tv ? 0.1 : 0.05)
                    fillMode: Image.PreserveAspectFit
                    antialiasing: true
                }
                MultiEffect {
                    anchors.fill: logoImg
                    source: logoImg
                    colorization: root.screenSaverColor ? 1.0 : 0.0
                    colorizationColor: logo.tint
                }
            }
        }

        property int maxLogos: 2
        property int logoCount: 1
        property int splitMs: 20000
        property var tints: ["#FFFFFF"]

        // Called on activation: one logo, random spot, direction and color
        // (and, in COLOR, randomly the tape or the TV).
        function startLogos() {
            tints = root.screenSaverPalette()
            logoCount = 1
            var l = logos.itemAt(0)
            if (!l) return
            l.tv = root.screenSaverColor && Math.random() < 0.5
            l.ghost = false
            var usableW = width - l.width
            var usableH = height - l.height
            l.x = Math.random() * (usableW > 0 ? usableW : 1)
            l.y = Math.random() * (usableH > 0 ? usableH : 1)
            l.vx = (Math.random() > 0.5 ? 1 : -1) * (1 + Math.random() * 1.5)
            l.vy = (Math.random() > 0.5 ? 1 : -1) * (1 + Math.random() * 1.5)
            l.setTint(Math.floor(Math.random() * tints.length))
        }

        // COLOR: the logo splits — the new one (the other of tape / TV)
        // starts on top of it and heads off the other way horizontally, one
        // color step ahead.
        Timer {
            interval: screenSaverOverlay.splitMs
            repeat: true
            running: screenSaverActive && root.screenSaverColor && !root.screenSaverStars
                     && screenSaverOverlay.logoCount < screenSaverOverlay.maxLogos
            onTriggered: {
                var o = screenSaverOverlay
                var parentLogo = logos.itemAt(o.logoCount - 1)
                var child = logos.itemAt(o.logoCount)
                if (!parentLogo || !child) return
                child.x = parentLogo.x
                child.y = parentLogo.y
                child.vx = -parentLogo.vx
                child.vy = parentLogo.vy * (0.8 + Math.random() * 0.4)
                child.tv = !parentLogo.tv
                child.ghost = true
                child.setTint(parentLogo.tintIdx + 1)
                o.logoCount = o.logoCount + 1
            }
        }

        // Physics once per drawn frame while the overlay is visible (in step
        // with the screen, unlike a 16 ms Timer, which drifts against it and
        // stutters). Speeds are pixels per 1/60 s, scaled by the frame's time
        // so a slow frame doesn't slow the logos down.
        FrameAnimation {
            running: screenSaverActive && !root.screenSaverStars
            onTriggered: {
                var step = Math.min(Math.max(frameTime, 0), 0.1) * 60
                var W = screenSaverOverlay.width, H = screenSaverOverlay.height
                var n = screenSaverOverlay.logoCount
                var ls = [], hits = []
                for (var i = 0; i < n; i++) {
                    var l = logos.itemAt(i)
                    if (!l) continue
                    l.x += l.vx * step
                    l.y += l.vy * step
                    var hit = false

                    if (l.x + l.width > W) {
                        l.x = W - l.width
                        l.vx = -Math.abs(l.vx)
                        hit = true
                    } else if (l.x < 0) {
                        l.x = 0
                        l.vx = Math.abs(l.vx)
                        hit = true
                    }

                    if (l.y + l.height > H) {
                        l.y = H - l.height
                        l.vy = -Math.abs(l.vy)
                        hit = true
                    } else if (l.y < 0) {
                        l.y = 0
                        l.vy = Math.abs(l.vy)
                        hit = true
                    }

                    ls.push(l)
                    hits.push(hit)
                }

                // Logos bounce off each other: an overlapping pair is pushed
                // apart along the axis they overlap least on, and swap their
                // speeds on that axis if they were closing (equal-weight
                // elastic bounce).
                for (var a = 0; a < ls.length; a++) {
                    for (var b = a + 1; b < ls.length; b++) {
                        var p = ls[a], q = ls[b]
                        if (p.ghost || q.ghost) continue
                        var ox = Math.min(p.x + p.width, q.x + q.width) - Math.max(p.x, q.x)
                        var oy = Math.min(p.y + p.height, q.y + q.height) - Math.max(p.y, q.y)
                        if (ox <= 0 || oy <= 0) continue
                        if (ox < oy) {
                            var pLeft = p.x + p.width / 2 < q.x + q.width / 2
                            p.x += pLeft ? -ox / 2 : ox / 2
                            q.x += pLeft ? ox / 2 : -ox / 2
                            if ((p.vx - q.vx) * (pLeft ? 1 : -1) > 0) {
                                var tx = p.vx; p.vx = q.vx; q.vx = tx
                            }
                        } else {
                            var pUp = p.y + p.height / 2 < q.y + q.height / 2
                            p.y += pUp ? -oy / 2 : oy / 2
                            q.y += pUp ? oy / 2 : -oy / 2
                            if ((p.vy - q.vy) * (pUp ? 1 : -1) > 0) {
                                var ty = p.vy; p.vy = q.vy; q.vy = ty
                            }
                        }
                        hits[a] = true
                        hits[b] = true
                    }
                }

                for (var k = 0; k < ls.length; k++) {
                    var m = ls[k]
                    // Pushed apart near an edge: keep it on screen.
                    m.x = Math.max(0, Math.min(W - m.width, m.x))
                    m.y = Math.max(0, Math.min(H - m.height, m.y))
                    // A ghost becomes solid once it's clear of every logo.
                    if (m.ghost) {
                        var clear = true
                        for (var j = 0; j < ls.length && clear; j++) {
                            var o = ls[j]
                            if (o === m) continue
                            if (m.x < o.x + o.width && o.x < m.x + m.width
                                && m.y < o.y + o.height && o.y < m.y + m.height)
                                clear = false
                        }
                        if (clear) m.ghost = false
                    }
                    // COLOR: next theme text color on every bounce, off an
                    // edge or another logo (several at once count once).
                    if (hits[k] && root.screenSaverColor) m.setTint(m.tintIdx + 1)
                }
            }
        }

        // ── STARFIELD ──────────────────────────────────────────────────────
        // Flying through space: pixel stars come at the viewer from the
        // middle of the screen. Drawn at 240 lines and scaled up unsmoothed,
        // so every star is a chunky pixel (bigger as it gets close). It starts
        // with a few white stars; from 20 s on, more stars and more colors
        // (blue, pink, yellow, green) come in, until the field is full at
        // 2 minutes. Colored stars change color every few seconds. With the
        // TV Guide's music playing, a spike in its volume changes every
        // colored star at once and gives a short burst of speed.
        // Once full it moves between four states at random, 20-35 s each:
        //   cruise  the full field, straight ahead
        //   calm    stars thin out while the music is quiet, fill in as it builds
        //   pulse   all stars brighten on the beat
        //   turn    the camera slowly rolls and turns
        // With no music, calm stays thin and pulse is a slow, steady swell.
        Item {
            id: starField
            anchors.fill: parent
            visible: root.screenSaverStars

            readonly property int lowH: 240
            readonly property int lowW: Math.max(1, Math.round(lowH * width / Math.max(1, height)))
            readonly property var palette: ["#FFFFFF", "#5AB4FF", "#FF5AD8", "#FFE45A", "#5AFF7E"]
            readonly property int fewStars: 14
            readonly property int maxStars: 160      // average once full; drifts 35% either way
            readonly property real calmSec: 20      // only a few white stars until then
            readonly property real fullSec: 120     // full field by then

            property var stars: []
            property real elapsed: 0
            property real burst: 0          // extra speed after a music spike (decays)
            property real avgLevel: 0       // the music's recent average loudness
            property real lastSpike: -10
            property real lastHeard: -10    // when the music last made a sound
            property real loudest: 0        // avgLevel's recent high and low
            property real quietest: 1
            property real fullness: 0       // 0 calm music … 1 as full as it gets
            property real beat: 0           // 1 on a hit, fading to 0
            property real bright: 1         // every star's brightness (pulse)

            readonly property var moods: ["cruise", "calm", "pulse", "turn"]
            property string mood: "cruise"
            property real nextMood: fullSec
            property real driftPhase: 0     // where the star count's drift starts
            property real calmAmount: 0     // how far each state has faded in
            property real pulseAmount: 0
            property real turnAmount: 0
            property real rollSpeed: 0      // camera, per second
            property real yawSpeed: 0
            property real pitchSpeed: 0

            // Move to another state (never the same one twice in a row).
            function pickMood() {
                var others = moods.filter(function(m) { return m !== mood })
                mood = others[Math.floor(Math.random() * others.length)]
                nextMood = elapsed + 20 + Math.random() * 15
                if (mood === "turn") {
                    rollSpeed = (Math.random() < 0.5 ? -1 : 1) * (0.12 + Math.random() * 0.13)
                    yawSpeed = (Math.random() * 2 - 1) * 0.08
                    pitchSpeed = (Math.random() * 2 - 1) * 0.05
                }
            }

            // 0 → 1 from calmSec to fullSec.
            function growth() {
                return Math.max(0, Math.min(1, (elapsed - calmSec) / (fullSec - calmSec)))
            }
            // A new star's color: white, or (more often as it grows) a color.
            function pickColor() {
                return Math.random() < growth() * 0.85 ? 1 + Math.floor(Math.random() * 4) : 0
            }
            // A star somewhere ahead: far away (or, at the start, anywhere).
            function spawn(s, anywhere) {
                s.x = Math.random() * 2 - 1
                s.y = Math.random() * 2 - 1
                s.z = anywhere ? 0.2 + Math.random() * 0.8 : 0.9 + Math.random() * 0.1
                s.c = pickColor()
                s.next = elapsed + 2 + Math.random() * 4
            }
            function start() {
                elapsed = 0
                burst = 0
                avgLevel = 0
                lastSpike = -10
                lastHeard = -10
                loudest = 0
                quietest = 1
                fullness = 0
                beat = 0
                bright = 1
                mood = "cruise"
                nextMood = fullSec
                driftPhase = Math.random() * 6.28
                calmAmount = 0
                pulseAmount = 0
                turnAmount = 0
                var list = []
                for (var i = 0; i < fewStars; i++) {
                    var s = {}
                    spawn(s, true)
                    list.push(s)
                }
                stars = list
                if (typeof tvGuideBackend !== "undefined" && tvGuideBackend)
                    tvGuideBackend.setMusicLevelWanted(true)
            }
            Connections {
                target: root
                function onScreenSaverActiveChanged() {
                    if (!root.screenSaverActive && typeof tvGuideBackend !== "undefined" && tvGuideBackend)
                        tvGuideBackend.setMusicLevelWanted(false)
                }
            }

            // One frame: dt seconds, level = the music's loudness (0 to 1).
            function step(dt, level) {
                elapsed += dt
                var g = growth()

                // Music: a spike is a jump well above its recent average.
                if (level > 0.003) lastHeard = elapsed
                var music = elapsed - lastHeard < 1.5
                var spike = level > 0.03 && level > avgLevel * 1.7
                            && elapsed - lastSpike > 0.25
                var punch = level > 0.01 ? Math.min(1, (level / Math.max(avgLevel, 0.001) - 1) * 2) : 0
                avgLevel += (level - avgLevel) * Math.min(1, dt * 1.5)
                if (spike) {
                    lastSpike = elapsed
                    burst = Math.min(1.2, burst + 0.6)
                }
                burst = Math.max(0, burst - dt * 1.5)

                // How full the music is right now, against its own quietest
                // and loudest of the last half minute or so (0 calm, 1 full).
                // Silence counts as calm.
                if (music) {
                    var ease = Math.min(1, dt / 25)
                    loudest = Math.max(avgLevel, loudest + (avgLevel - loudest) * ease)
                    quietest = Math.min(avgLevel, quietest + (avgLevel - quietest) * ease)
                }
                var range = Math.max(loudest - quietest, loudest * 0.3, 0.001)
                var full = music ? Math.max(0, Math.min(1, 1 - (loudest - avgLevel) / range)) : 0.1
                fullness += (full - fullness) * Math.min(1, dt)

                // The beat: jumps up on a hit, then fades. With no music, a
                // slow, steady swell instead.
                if (music) beat = Math.max(0, punch, beat - dt * 3)
                else       beat = 0.5 + 0.5 * Math.sin(elapsed * 2.2)

                // States start once the field is full; each fades in and out.
                if (elapsed >= nextMood) pickMood()
                var fade = Math.min(1, dt / 1.5)
                calmAmount  += ((mood === "calm"  ? 1 : 0) - calmAmount)  * fade
                pulseAmount += ((mood === "pulse" ? 1 : 0) - pulseAmount) * fade
                turnAmount  += ((mood === "turn"  ? 1 : 0) - turnAmount)  * fade
                bright = 1 - pulseAmount * 0.75 * (1 - beat)

                // More stars as it grows (eased in, so it builds slowly);
                // fewer in the calm state while the music is calm. Extra stars
                // aren't cut off: they just don't come back once they've passed.
                var density = 1 - calmAmount * 0.88 * (1 - fullness)
                // The full field also drifts slowly above and below maxStars.
                var drift = 1 + 0.35 * g * (0.6 * Math.sin(elapsed * 0.16 + driftPhase)
                                            + 0.4 * Math.sin(elapsed * 0.37 + driftPhase * 2))
                var want = Math.round((fewStars + (maxStars - fewStars) * g * g) * density * drift)
                var list = stars
                for (var add = Math.ceil(dt * 120); add > 0 && list.length < want; add--) {
                    var n = {}
                    spawn(n, false)
                    list.push(n)
                }

                // The camera: a slow roll plus a slight turn to one side.
                var roll = rollSpeed * turnAmount * dt
                var cosR = Math.cos(roll), sinR = Math.sin(roll)
                var yaw = yawSpeed * turnAmount * dt, pitch = pitchSpeed * turnAmount * dt
                var aspect = lowW / lowH

                // Fly: stars come closer (z → 0), a little faster as it
                // grows, faster still in a burst, slower when it thins out.
                var speed = (0.22 + 0.12 * g) * (1 + burst) * (0.5 + 0.5 * density)
                for (var i = list.length - 1; i >= 0; i--) {
                    var s = list[i]
                    var px = s.x * aspect
                    s.x = (px * cosR - s.y * sinR) / aspect + yaw * s.z
                    s.y = px * sinR + s.y * cosR + pitch * s.z
                    s.z -= speed * dt
                    if (s.z <= 0.02 || Math.abs(s.x / s.z) > 1 || Math.abs(s.y / s.z) > 1) {
                        if (list.length > want) {
                            list[i] = list[list.length - 1]
                            list.pop()
                        } else {
                            spawn(s, false)
                        }
                        continue
                    }
                    if (spike && s.c > 0) {
                        s.c = s.c % 4 + 1                      // every colored star steps on
                    } else if (elapsed >= s.next) {
                        s.next = elapsed + 2 + Math.random() * 4
                        if (s.c > 0) s.c = 1 + Math.floor(Math.random() * 4)
                        else if (Math.random() < g * 0.5) s.c = 1 + Math.floor(Math.random() * 4)
                    }
                }
            }

            FrameAnimation {
                running: screenSaverActive && root.screenSaverStars
                onTriggered: {
                    var level = (typeof tvGuideBackend !== "undefined" && tvGuideBackend)
                                ? tvGuideBackend.musicLevel : 0
                    starField.step(Math.min(Math.max(frameTime, 0), 0.1), level)
                    starCanvas.requestPaint()
                }
            }

            Canvas {
                id: starCanvas
                width: starField.lowW
                height: starField.lowH
                smooth: false
                antialiasing: false
                transform: Scale {
                    xScale: starField.width / Math.max(1, starCanvas.width)
                    yScale: starField.height / Math.max(1, starCanvas.height)
                }
                onPaint: {
                    var ctx = getContext("2d")
                    ctx.globalAlpha = 1
                    ctx.fillStyle = "#000000"
                    ctx.fillRect(0, 0, width, height)
                    var cx = width / 2, cy = height / 2
                    var list = starField.stars, pal = starField.palette
                    // One color at a time (fewer style changes).
                    for (var c = 0; c < pal.length; c++) {
                        ctx.fillStyle = pal[c]
                        for (var i = 0; i < list.length; i++) {
                            var s = list[i]
                            if (s.c !== c) continue
                            var near = 1 - s.z
                            var size = near > 0.75 ? 3 : near > 0.4 ? 2 : 1
                            ctx.globalAlpha = Math.min(1, 0.6 + near * 1.2) * starField.bright
                            ctx.fillRect(Math.floor(cx + s.x / s.z * cx) - (size >> 1),
                                         Math.floor(cy + s.y / s.z * cy) - (size >> 1), size, size)
                        }
                    }
                }
            }
        }

        // Capture any keypress to dismiss — consumes the event so the
        // underlying view never sees it, preventing accidental navigation.
        // Ctrl+Q still quits (moduleLoader's handler is a sibling, so it
        // can't see keys focused here — handle the chord directly).
        Keys.onPressed: (event) => {
            event.accepted = true
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Q) {
                Qt.quit()
                return
            }
            screenSaverActive = false
            moduleLoader.forceActiveFocus()
        }
    }
}
