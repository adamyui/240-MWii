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
    readonly property var pointerHoverItem: pointerLayer.hoverItem

    // --- SCREEN SAVER STATE ---
    property bool screenSaverActive: false
    // Screen Saver Style COLOR: the tape logo fades through every theme's text
    // (primary) color instead of staying white.
    property bool screenSaverColor: false

    // Every theme's text color, built-ins plus custom ones, in theme order and
    // de-duplicated. Near-black text (T-120's) is skipped: it would vanish on
    // the saver's black background.
    function screenSaverPalette() {
        var out = []
        for (var name in root.allThemes) {
            var c = String(root.allThemes[name].primary || "").toUpperCase()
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

        onLoaded: {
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
        onActivity: idleTracker.resetActivity()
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
                    screenSaverOverlay.startLogos()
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
        // white logo. COLOR starts with one and splits off another every
        // splitMs (up to maxLogos), each fading through the theme text colors
        // a step apart from the others.
        Repeater {
            id: logos
            model: screenSaverOverlay.maxLogos

            Item {
                id: logo
                visible: index < screenSaverOverlay.logoCount
                width: logoImg.width
                height: logoImg.height

                property real vx: 0
                property real vy: 0
                property int tintIdx: 0
                property color tint: "#FFFFFF"

                // Off while the saver is down (and for a logo not yet split
                // off), so a logo's first color is set at once rather than
                // fading in from whatever it showed last time.
                Behavior on tint {
                    enabled: screenSaverActive && logo.visible
                    ColorAnimation { duration: screenSaverOverlay.fadeMs }
                }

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
                    source: "assets/images/logo.svg"
                    sourceSize.width: root.sw * 0.05
                    sourceSize.height: root.sw * 0.05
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

        property int maxLogos: 4
        property int logoCount: 1
        property int splitMs: 20000
        property int fadeMs: 4000
        property var tints: ["#FFFFFF"]

        // Called on activation: one logo, random spot, direction and color.
        function startLogos() {
            tints = root.screenSaverPalette()
            logoCount = 1
            var l = logos.itemAt(0)
            if (!l) return
            var usableW = width - l.width
            var usableH = height - l.height
            l.x = Math.random() * (usableW > 0 ? usableW : 1)
            l.y = Math.random() * (usableH > 0 ? usableH : 1)
            l.vx = (Math.random() > 0.5 ? 1 : -1) * (1 + Math.random() * 1.5)
            l.vy = (Math.random() > 0.5 ? 1 : -1) * (1 + Math.random() * 1.5)
            l.setTint(Math.floor(Math.random() * tints.length))
        }

        // COLOR: the newest logo splits — the new one starts on top of it and
        // heads off the other way horizontally, one color step ahead.
        Timer {
            interval: screenSaverOverlay.splitMs
            repeat: true
            running: screenSaverActive && root.screenSaverColor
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
                child.setTint(parentLogo.tintIdx + 1)
                o.logoCount = o.logoCount + 1
            }
        }

        // COLOR: every logo steps to its next color; the Behavior fades it.
        Timer {
            interval: screenSaverOverlay.fadeMs
            repeat: true
            running: screenSaverActive && root.screenSaverColor
                     && screenSaverOverlay.tints.length > 1
            onTriggered: {
                for (var i = 0; i < screenSaverOverlay.logoCount; i++) {
                    var l = logos.itemAt(i)
                    if (l) l.setTint(l.tintIdx + 1)
                }
            }
        }

        // Physics tick at ~60 fps while the overlay is visible
        Timer {
            interval: 16
            repeat: true
            running: screenSaverActive
            onTriggered: {
                var W = screenSaverOverlay.width, H = screenSaverOverlay.height
                for (var i = 0; i < screenSaverOverlay.logoCount; i++) {
                    var l = logos.itemAt(i)
                    if (!l) continue
                    l.x += l.vx
                    l.y += l.vy

                    if (l.x + l.width > W) {
                        l.x = W - l.width
                        l.vx = -Math.abs(l.vx)
                    } else if (l.x < 0) {
                        l.x = 0
                        l.vx = Math.abs(l.vx)
                    }

                    if (l.y + l.height > H) {
                        l.y = H - l.height
                        l.vy = -Math.abs(l.vy)
                    } else if (l.y < 0) {
                        l.y = 0
                        l.vy = Math.abs(l.vy)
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
