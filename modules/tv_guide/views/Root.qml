import QtQuick

FocusScope {
    id: moduleRoot

    // Exit signal — emitted to leave the module entirely
    signal goBack()

    property var navParams: ({})

    // The module's manifest id — the single place it appears in this module's QML.
    // Child views reference it via moduleRoot.moduleId.
    property string moduleId: "com.240mp.tv_guide"
    property var _moduleInfo: appCore.get_module_info(moduleId)
    property string moduleName: _moduleInfo.name || ""
    property string moduleIcon: _moduleInfo.icon || ""

    // Internal navigation state
    property var navStack: []
    property var currentParams: ({})

    function navigateTo(viewPath, params, fromState) {
        var resolved = Qt.resolvedUrl(viewPath)
        navStack.push({ source: internalLoader.source, params: currentParams, listState: fromState || {} })
        currentParams = params || {}
        internalLoader.setSource(resolved, { "navParams": params || {} })
    }

    function replaceWith(viewPath, params) {
        var resolved = Qt.resolvedUrl(viewPath)
        currentParams = params || {}
        internalLoader.setSource(resolved, { "navParams": params || {} })
    }

    function navigateBack() {
        if (navStack.length === 0) {
            moduleRoot.goBack()
            return
        }
        var prev = navStack.pop()
        if (!prev.source || prev.source.toString() === "") {
            moduleRoot.goBack()
            return
        }
        var restored = Object.assign({}, prev.params)
        restored.navListState = prev.listState || {}
        currentParams = restored
        internalLoader.setSource(prev.source, { "navParams": restored })
    }

    Loader {
        id: internalLoader
        anchors.fill: parent
        focus: true
        onLoaded: { if (item) item.forceActiveFocus() }

        Connections {
            target: internalLoader.item
            ignoreUnknownSignals: true
            function onNavigateTo(path, params, listState) { moduleRoot.navigateTo(path, params, listState) }
            function onReplaceWith(path, params) { moduleRoot.replaceWith(path, params) }
            function onGoBack() { moduleRoot.navigateBack() }
        }
    }

    // 240-MWii phone app (Main.qml companionTune): watch channel `index`, now
    // or as soon as the guide has been read.
    property int pendingTune: -1
    function companionTune(index) {
        var it = internalLoader.item
        if (it && typeof it.tuneChannel === "function") {     // already watching
            if (it.channel !== index) it.tuneChannel(index)
            return
        }
        pendingTune = index
        tuneTimer.restart()
    }
    function tryTune() {
        var it = internalLoader.item
        if (pendingTune < 0 || !it || typeof it.openChannel !== "function") return
        if (!tvGuideBackend.ready || it.channels.length === 0) return
        var index = pendingTune
        pendingTune = -1
        it.openChannel(index)
    }
    // Off the signal / load handlers, so a view is never swapped from inside
    // its own code.
    Timer { id: tuneTimer; interval: 1; onTriggered: moduleRoot.tryTune() }
    Connections {
        target: tvGuideBackend
        function onReadyChanged() { if (moduleRoot.pendingTune >= 0) tuneTimer.restart() }
        // No guide to tune: end the other module's video, whose player is gone.
        function onErrorOccurred(message) {
            if (moduleRoot.pendingTune < 0) return
            moduleRoot.pendingTune = -1
            mpvController.stop()
        }
    }

    Component.onCompleted: {
        navigateTo("Guide.qml", {})
        if (navParams.tuneChannel !== undefined) companionTune(navParams.tuneChannel)
    }
}
