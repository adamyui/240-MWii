#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include <QDir>
#include <QStandardPaths>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QVariantMap>
#include <QCursor>
#include <QDebug>
#include <QWindow>
#include <QQuickWindow>
#include <QScreen>
#include <QTimer>
#include <locale.h>
#include <csignal>

#include "AppCore.h"
#include "modules/local_files/LocalFilesBackend.h"
#include "modules/plex/PlexBackend.h"
#include "modules/jellyfin/JellyfinBackend.h"
#include "modules/emby/EmbyBackend.h"
#include "modules/ambient_mode/AmbientModeBackend.h"
#include "modules/nfc_reader/NfcReaderBackend.h"
#include "modules/youtube/YouTubeBackend.h"
#include "modules/weather/WeatherBackend.h"
#include "modules/scripts/ScriptsBackend.h"
#include "modules/tv_guide/TvGuideBackend.h"
#include "player/MpvController.h"
#include "input/InputManager.h"
#include "input/IdleTracker.h"
#include "update/UpdateManager.h"
#include "network/WifiManager.h"
#include "network/BluetoothManager.h"
#include "companion/CompanionServer.h"
#include "util/ExecPath.h"
#include "util/DisplayHandoff.h"
#ifdef Q_OS_MAC
#include "util/MacosUtils.h"
#endif

static QString resolveAppRoot() {
    QString envRoot = qEnvironmentVariable("APP_ROOT");
    if (!envRoot.isEmpty())
        return QDir(envRoot).canonicalPath();

    QString appDir = QCoreApplication::applicationDirPath();

    if (QCoreApplication::applicationFilePath().contains(".app/Contents/MacOS/"))
        return QDir(appDir + "/../Resources").canonicalPath();

    QDir fhsData(appDir + "/../share/240mp");
    if (fhsData.exists())
        return fhsData.canonicalPath();

    return QDir(appDir + "/..").canonicalPath();
}

static QString resolveDataRoot() {
    QString envRoot = qEnvironmentVariable("DATA_ROOT");
    if (!envRoot.isEmpty())
        return QDir(envRoot).canonicalPath();

    QString path = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    QDir().mkpath(path);
    return path;
}

// Terminating signals must unwind normally rather than killing the process where
// it stands. Without this, `systemctl stop`, `pkill`, or a shutdown can leave mpv
// or another process running and with the scripts module (takeover specifically), it
// could also leave a headless Pi on a blank VT with DRM master dropped, because
// ~DisplayHandoff never got the chance to put the display back.
//
// Async-signal-safe: only sets a flag. A 100 ms timer in main() polls it and calls
// quit() from the event loop, where destructors run properly.
static volatile std::sig_atomic_t g_termRequested = 0;
extern "C" void mp240HandleTerm(int) { g_termRequested = 1; }

// 240-MWii: which HDMI screen is attached, from its EDID: { key, name }.
// key ("SAM_0F3A_SAMSUNG", letters, digits and _ only) names it in
// config.json; name is for Settings. A screen without an EDID is "NO_EDID".
static QVariantMap hdmiScreenId(const QByteArray &edid) {
    if (edid.size() < 128)
        return { { "key", QStringLiteral("NO_EDID") }, { "name", QStringLiteral("HDMI SCREEN") } };
    const auto u = [&](int i) { return quint8(edid[i]); };
    const quint16 m = quint16(u(8) << 8 | u(9));
    QString maker;
    for (int shift : { 10, 5, 0 })
        maker += QChar(char('A' - 1 + ((m >> shift) & 0x1F)));
    const QString product = QStringLiteral("%1").arg(u(10) | u(11) << 8, 4, 16, QLatin1Char('0')).toUpper();
    QString name;
    for (int d = 54; d <= 108; d += 18) {                  // display descriptors
        if (u(d) == 0 && u(d + 1) == 0 && u(d + 3) == 0xFC) {
            name = QString::fromLatin1(edid.mid(d + 5, 13)).section(QLatin1Char('\n'), 0, 0).trimmed();
            break;
        }
    }
    QString key = maker + QLatin1Char('_') + product;
    if (!name.isEmpty())
        key += QLatin1Char('_') + name.toUpper();
    key.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9]+")), QStringLiteral("_"));
    return { { "key", key },
             { "name", (name.isEmpty() ? maker + QLatin1Char(' ') + product : name).toUpper() } };
}

// 240-MWii: Settings > HDMI Resolution, remembered per screen in
// app.hdmi_resolutions.<screen key>: AUTO / 720P / 1080P. The screen mode can
// only be picked before Qt opens the display, so on HDMI (not the composite
// CRT) this points EGLFS at the screen's mode, and sets MP240_DRM_MODE so
// MpvController plays videos in the same mode instead of switching the
// screen for each one. A screen seen for the first time gets 720P if its own
// preferred mode is widescreen (a projector or HD TV), else AUTO (a 4:3
// monitor, such as a CRT through a VGA adapter). A mode the screen doesn't
// list is left alone (its own preferred mode, as AUTO).
// The screen may be on either micro-HDMI port: the one it's on (the one with
// an EDID if both say connected) is the one EGLFS draws on (the other HDMI
// port is turned off) and, through MP240_DRM_CONNECTOR, the one mpv plays on.
// Returns { key, name, value } for Settings (value: the setting in effect, so
// it can tell whether a restart is due); empty when not on HDMI under EGLFS.
static QVariantMap applyHdmiResolution() {
#ifdef Q_OS_LINUX
    if (qEnvironmentVariable("QT_QPA_PLATFORM") != QLatin1String("eglfs")) return {};

    // The HDMI output in use; none, or the CRT on, and there's nothing to do.
    const QDir drm(QStringLiteral("/sys/class/drm"));
    auto readSys = [&](const QString &rel) {
        QFile f(drm.filePath(rel));
        return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray();
    };
    QString hdmi;
    bool hdmiHasEdid = false;
    QStringList hdmiPorts;                                 // every HDMI connector, e.g. card1-HDMI-A-2
    for (const QString &c : drm.entryList({QStringLiteral("card*-*")}, QDir::Dirs | QDir::System)) {
        if (c.contains(QLatin1String("HDMI"))) hdmiPorts << c;
        if (readSys(c + QStringLiteral("/status")).trimmed() != "connected") continue;
        if (c.contains(QLatin1String("Composite"))) return {};
        if (!c.contains(QLatin1String("HDMI"))) continue;
        const bool edid = readSys(c + QStringLiteral("/edid")).size() >= 128;
        if (hdmi.isEmpty() || (edid && !hdmiHasEdid)) { hdmi = c; hdmiHasEdid = edid; }
    }
    if (hdmi.isEmpty()) return {};

    QVariantMap screen = hdmiScreenId(readSys(hdmi + QStringLiteral("/edid")));
    const QStringList modes = QString::fromLatin1(readSys(hdmi + QStringLiteral("/modes")))
                                  .split(QLatin1Char('\n'), Qt::SkipEmptyParts);

    QString dataRoot = qEnvironmentVariable("DATA_ROOT");
    if (dataRoot.isEmpty()) {
        QCoreApplication::setApplicationName(QStringLiteral("240-MP"));
        dataRoot = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    }
    QString choice;
    QFile cfg(dataRoot + QStringLiteral("/config.json"));
    if (cfg.open(QIODevice::ReadOnly)) {
        choice = QJsonDocument::fromJson(cfg.readAll()).object()
                     .value(QStringLiteral("app")).toObject()
                     .value(QStringLiteral("hdmi_resolutions")).toObject()
                     .value(screen["key"].toString()).toString().toUpper();
    }
    if (choice.isEmpty()) {                                // a new screen
        int w = 0, h = 0;
        if (!modes.isEmpty()) {                            // preferred mode first
            w = modes.first().section(QLatin1Char('x'), 0, 0).toInt();
            h = modes.first().section(QLatin1Char('x'), 1).section(QRegularExpression(QStringLiteral("[^0-9]")), 0, 0).toInt();
        }
        choice = (h > 0 && w * 3 > h * 4 + h / 2) ? QStringLiteral("720P") : QStringLiteral("AUTO");
    }
    screen["value"] = choice;
    qInfo("[main] HDMI screen %s (%s): %s", qPrintable(screen["name"].toString()),
          qPrintable(screen["key"].toString()), qPrintable(choice));

    QString want = choice == QLatin1String("1080P") ? QStringLiteral("1920x1080")
                 : choice == QLatin1String("720P")  ? QStringLiteral("1280x720")
                                                    : QString();
    if (!want.isEmpty() && !modes.contains(want)) {
        qWarning("[main] HDMI Resolution %s: the screen doesn't offer %s; using its own mode",
                 qPrintable(choice), qPrintable(want));
        want.clear();
    }

    // Qt names HDMI-A-1 "HDMI1". Keep the launcher's KMS config (its device).
    QJsonObject kms;
    const QString oldConf = qEnvironmentVariable("QT_QPA_EGLFS_KMS_CONFIG");
    if (!oldConf.isEmpty()) {
        QFile f(oldConf);
        if (f.open(QIODevice::ReadOnly)) kms = QJsonDocument::fromJson(f.readAll()).object();
    }
    auto qtNameOf = [](const QString &sysName) {          // card1-HDMI-A-2 -> HDMI2
        return QStringLiteral("HDMI") + sysName.section(QLatin1Char('-'), -1);
    };
    const QString connector = hdmi.section(QLatin1Char('-'), 1);          // HDMI-A-2
    const QString qtName = qtNameOf(hdmi);
    QJsonArray outputs{ QJsonObject{ { QStringLiteral("name"), qtName },
                                     { QStringLiteral("mode"), want.isEmpty() ? QStringLiteral("preferred") : want } } };
    for (const QString &p : hdmiPorts)
        if (p != hdmi && qtNameOf(p) != qtName)
            outputs.append(QJsonObject{ { QStringLiteral("name"), qtNameOf(p) },
                                        { QStringLiteral("mode"), QStringLiteral("off") } });
    kms.insert(QStringLiteral("outputs"), outputs);
    QString runDir = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (runDir.isEmpty()) runDir = QStringLiteral("/tmp");
    const QString conf = runDir + QStringLiteral("/240mp-kms-hdmi.json");
    QFile out(conf);
    if (out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        out.write(QJsonDocument(kms).toJson());
        out.close();
        qputenv("QT_QPA_EGLFS_KMS_CONFIG", conf.toLocal8Bit());
    }
    qputenv("MP240_DRM_CONNECTOR", connector.toLatin1());
    if (!want.isEmpty()) qputenv("MP240_DRM_MODE", want.toLatin1());
    qInfo("[main] HDMI Resolution %s: %s on %s", qPrintable(choice),
          want.isEmpty() ? "screen's own mode" : qPrintable(want), qPrintable(connector));
    return screen;
#else
    return {};
#endif
}

int main(int argc, char *argv[]) {
    const QVariantMap hdmiScreen = applyHdmiResolution();   // before Qt opens the screen
    QGuiApplication app(argc, argv);
    app.setApplicationName("240-MP");
    app.setApplicationVersion(QStringLiteral(APP_VERSION));

    // Hide cursor — 240-MP is keyboard/gamepad-only so the cursor serves no
    // purpose. Hidden on all of Linux: headless EGLFS and desktop compositors
    // (Steam Deck / RPi desktop) alike, since the app runs fullscreen kiosk-style.
#ifdef Q_OS_LINUX
    QGuiApplication::setOverrideCursor(Qt::BlankCursor);
#endif
#ifdef Q_OS_MAC
    QGuiApplication::setOverrideCursor(Qt::BlankCursor);
    hideMacOSMenuBar();
#endif

    setlocale(LC_NUMERIC, "C");

    std::signal(SIGTERM, mp240HandleTerm);
    std::signal(SIGINT,  mp240HandleTerm);
    std::signal(SIGHUP,  mp240HandleTerm);
    QTimer termPoll;
    termPoll.setInterval(100);
    QObject::connect(&termPoll, &QTimer::timeout, &app, [&app]() {
        if (g_termRequested) {
            qInfo("[main] Termination signal received — shutting down cleanly");
            // 240-MWii: exit 143 (128 + SIGTERM), not 0. 240mp-stop powers the
            // Pi off on exit 0 (Quit, sleep timer), so a plain quit here turned
            // `systemctl stop 240mp` into a poweroff and a reboot into a halt.
            app.exit(143);
        }
    });
    termPoll.start();

    // Once, before anything looks for or spawns mpv / yt-dlp: the locators are
    // pure queries and deliberately do not touch the environment themselves.
    execpath::primeSystemPath();

    const QString appRoot  = resolveAppRoot();
    const QString dataRoot = resolveDataRoot();
    qDebug("[main] appRoot  = %s", qPrintable(appRoot));
    qDebug("[main] dataRoot = %s", qPrintable(dataRoot));

    // Log every attached display so a user can discover which index is their
    // target (e.g. a CRT) and set the app-level "display_index" in config.json
    // accordingly. Name is the localized display name on macOS, the RandR
    // output name on X11, the wl_output name on Wayland, and the single DRM
    // output on EGLFS.
    const QList<QScreen *> screens = QGuiApplication::screens();
    for (int i = 0; i < screens.size(); ++i) {
        const QRect g = screens.at(i)->geometry();
        qInfo("[main] display index %d: \"%s\" %dx%d at (%d,%d)",
              i, qPrintable(screens.at(i)->name()),
              g.width(), g.height(), g.x(), g.y());
    }

    QQmlApplicationEngine engine;

    AppCore             appCore(appRoot, dataRoot);

    // Which physical display the UI launches on. App-level "display_index"
    // (0 = primary screen, the previous hardcoded behaviour). Lets the UI open
    // on a secondary display without making it the OS primary. Applied on
    // macOS and desktop Linux (xcb/wayland); on single-display platforms
    // (Pi EGLFS, Steam Deck gaming mode under gamescope) the clamp below
    // resolves to 0 and everything stays a no-op.
    // On macOS, Qt's screen list and AppKit's NSScreen.screens share ordering,
    // so this index is valid for both the QML geometry below and the native
    // forceWindowFullScreenOnScreen() call after load.
    int displayIndex = appCore.get_setting(QString(), "display_index").toInt();
    if (displayIndex < 0 || displayIndex >= screens.size()) {
        if (displayIndex != 0)
            qWarning("[main] display_index %d is out of range (%lld displays attached) — falling back to display 0",
                     displayIndex, (long long)screens.size());
        displayIndex = 0;
    }
    QScreen *targetScreen = screens.value(displayIndex, QGuiApplication::primaryScreen());
    const QRect screenGeo = targetScreen ? targetScreen->geometry() : QRect(0, 0, 1920, 1080);
    qInfo("[main] UI target display index %d -> %dx%d at (%d,%d)",
          displayIndex, screenGeo.width(), screenGeo.height(), screenGeo.x(), screenGeo.y());

    LocalFilesBackend   localFiles(appRoot, dataRoot);
    PlexBackend         plexBackend(appRoot, dataRoot);
    JellyfinBackend     jellyfinBackend(appRoot, dataRoot);
    EmbyBackend         embyBackend(appRoot, dataRoot);
    AmbientModeBackend  ambientMode(dataRoot);
    NfcReaderBackend    nfcReader(appRoot, dataRoot, &appCore);
    YouTubeBackend      youtubeBackend(appRoot, dataRoot);
    WeatherBackend      weatherBackend(appRoot, dataRoot);
    TvGuideBackend      tvGuideBackend(appRoot, dataRoot);
    DisplayHandoff      displayHandoff;
    ScriptsBackend      scriptsBackend(appRoot, dataRoot, &displayHandoff);
    MpvController       mpvController(appRoot, dataRoot, &appCore, &displayHandoff);
    InputManager        inputManager(dataRoot, &appCore);
    IdleTracker         idleTracker(60);   // disabled until Main.qml applies the saved setting
    UpdateManager       updateManager(appRoot, dataRoot);
    WifiManager         wifiManager;
    BluetoothManager    bluetoothManager;
    CompanionServer     companionServer(appRoot, dataRoot, &appCore, &mpvController,
                                        &inputManager, &tvGuideBackend);

    // Playback follows the UI's display: mpv gets a --fs-screen* arg derived
    // from this on macOS / desktop Linux (no-op at index 0 and on headless).
    mpvController.setTargetDisplay(displayIndex, targetScreen ? targetScreen->name() : QString());

    // When the Qt window is inactive (fullscreen mpv has OS focus on macOS),
    // gamepad actions bypass QML and drive mpv directly over IPC.
    QObject::connect(&inputManager, &InputManager::mpvKeyRequested,
                     &mpvController, &MpvController::sendKey);

    // Each module backend is wired in one call: stored for action routing, exposed to QML
    // under its context-property name, and its optional signals/slots connected by
    // introspection. The module ID lives in exactly one place per module.
    QQmlContext *ctx = engine.rootContext();
    appCore.registerModule("com.240mp.local_files",  "localFilesBackend",  &localFiles,  ctx);
    appCore.registerModule("com.240mp.plex",         "plexBackend",        &plexBackend, ctx);
    appCore.registerModule("com.240mp.jellyfin",     "jellyfinBackend",    &jellyfinBackend, ctx);
    appCore.registerModule("com.240mp.emby",         "embyBackend",        &embyBackend, ctx);
    appCore.registerModule("com.240mp.ambient_mode", "ambientModeBackend", &ambientMode, ctx);
    appCore.registerModule("com.240mp.nfc_reader",   "nfcReaderBackend",   &nfcReader,   ctx);
    appCore.registerModule("com.240mp.youtube",      "youtubeBackend",     &youtubeBackend, ctx);
    appCore.registerModule("com.240mp.weather",      "weatherBackend",     &weatherBackend, ctx);
    appCore.registerModule("com.240mp.scripts",      "scriptsBackend",     &scriptsBackend, ctx);
    appCore.registerModule("com.240mp.tv_guide",     "tvGuideBackend",     &tvGuideBackend, ctx);

    ctx->setContextProperty("idleTracker",   &idleTracker);
    ctx->setContextProperty("appCore",       &appCore);
    ctx->setContextProperty("hdmiScreenAtStart", hdmiScreen);
    ctx->setContextProperty("mpvController", &mpvController);
    ctx->setContextProperty("inputManager",  &inputManager);
    ctx->setContextProperty("updateManager", &updateManager);
    ctx->setContextProperty("wifiManager",   &wifiManager);
    ctx->setContextProperty("bluetoothManager", &bluetoothManager);
    ctx->setContextProperty("companionServer", &companionServer);
#ifdef Q_OS_MAC
    // Target display geometry in Qt coordinates (top-left origin), so the QML
    // Window bindings position onto the chosen screen. The native fullscreen
    // call after load then nails the exact frame in AppKit coordinates.
    // QVariant(...) not a literal — a bare 0 is a null pointer constant and
    // resolves to the QObject* overload, handing QML null instead of an int.
    engine.rootContext()->setContextProperty("macScreenX",      QVariant(screenGeo.x()));
    engine.rootContext()->setContextProperty("macScreenY",      QVariant(screenGeo.y()));
    engine.rootContext()->setContextProperty("macScreenWidth",  QVariant(screenGeo.width()));
    engine.rootContext()->setContextProperty("macScreenHeight", QVariant(screenGeo.height()));
#endif

    engine.addImportPath(appRoot + "/views");

    engine.load(QUrl::fromLocalFile(appRoot + "/Main.qml"));
    if (engine.rootObjects().isEmpty()) {
        qCritical("[main] QML engine failed to load Main.qml");
        return 1;
    }

    // Gamepad key events are posted straight to the root window so they reach
    // the QML focus item even when another window (mpv) holds OS focus.
    inputManager.setTargetWindow(qobject_cast<QQuickWindow *>(engine.rootObjects().first()));
    companionServer.setRootObject(engine.rootObjects().first());

#ifdef Q_OS_MAC
    if (QWindow *win = qobject_cast<QWindow *>(engine.rootObjects().first())) {
        // Move the window onto the target screen before forcing fullscreen, so
        // both Qt's and AppKit's notion of the window's screen agree.
        if (targetScreen)
            win->setScreen(targetScreen);
        win->setGeometry(screenGeo);
        win->winId(); // ensure native NSWindow is created
        forceWindowFullScreenOnScreen(reinterpret_cast<void *>(win->winId()), displayIndex);
    }
#elif defined(Q_OS_LINUX)
    // Desktop Linux (Steam Deck desktop mode, generic x86_64) only: EGLFS has
    // a single screen so displayIndex is already clamped to 0 there, but gate
    // on the platform name anyway so this can never disturb the Pi path.
    // Wayland ignores setGeometry (clients can't self-position); re-issuing
    // FullScreen after setScreen makes QtWayland send
    // xdg_toplevel.set_fullscreen(output) for the target.  On xcb the geometry
    // move plus the fullscreen re-request lands it the same way.
    if (displayIndex > 0 && targetScreen
        && (QGuiApplication::platformName() == QLatin1String("xcb")
            || QGuiApplication::platformName() == QLatin1String("wayland"))) {
        if (QWindow *win = qobject_cast<QWindow *>(engine.rootObjects().first())) {
            win->setScreen(targetScreen);
            win->setGeometry(screenGeo);
            win->setVisibility(QWindow::FullScreen);
        }
    }
#endif

    return app.exec();
}
