#pragma once
#include <QObject>
#include <QProcess>
#include <QLocalSocket>
#include <QTimer>
#include <QJsonArray>
#include <QStringList>
#include <QVariantMap>

class AppCore;
class DisplayHandoff;

class MpvController : public QObject {
    Q_OBJECT
    Q_PROPERTY(int position    READ position    NOTIFY positionChanged)
    Q_PROPERTY(int duration    READ duration    NOTIFY durationChanged)
    Q_PROPERTY(int playlistPos READ playlistPos NOTIFY playlistPosChanged)

public:
    explicit MpvController(const QString &appRoot, const QString &dataRoot,
                           AppCore *appCore = nullptr,
                           DisplayHandoff *handoff = nullptr,
                           QObject *parent = nullptr);
    ~MpvController() override;

    int position()    const { return m_position;    }
    int duration()    const { return m_duration;    }
    int playlistPos() const { return m_playlistPos; }

    // 240-MWii phone app (src/companion/CompanionServer.cpp).
    bool isPlaying() const { return m_process && m_ipc->state() == QLocalSocket::ConnectedState; }
    bool paused() const { return m_paused; }
    int  currentVolume() const { return m_currentVolume; }
    // Tracks, crop, mute and quality, as scripts/mpv-companion.lua last
    // reported them for this video (empty before the first report).
    QVariantMap companionState() const { return m_companionState; }

    Q_INVOKABLE void loadAndPlay(const QString &url, float startSeconds,
                                  int audioTrack, int subTrack,
                                  const QStringList &subFiles = {},
                                  const QStringList &subLangs = {},
                                  bool loop = false,
                                  int playlistStart = -1,
                                  float transcodeOffsetSec = 0.0f,
                                  const QString &plexToken = {},
                                  bool muteAudio = false,
                                  const QString &oscMode = {},
                                  bool shuffle = false,
                                  const QStringList &subTitles = {},
                                  float imageDurationSec = 0.0f,
                                  bool imageContent = false,
                                  const QStringList &extraArgs = {},
                                  const QString &jellyfinToken = {},
                                  const QStringList &extraUrls = {});
    Q_INVOKABLE void stop();
    Q_INVOKABLE void seekTo(int positionMs);
    Q_INVOKABLE void sendKey(const QString &key);
    // 240-MWii: mpv "script-message" (args[0] is the message name).
    Q_INVOKABLE void scriptMessage(const QStringList &args);
    Q_INVOKABLE void showOsdSkipPrompt();
    Q_INVOKABLE void clearOsdPrompt();

    // 240-MWii sleep timer, driven by the OSC's SLEEP button (script-message
    // "sleep-cycle"). Each press steps OFF -> 20 -> 40 -> 60 min -> OFF. The timer
    // lives here, not in mpv, so it keeps counting across episodes, TV Guide
    // airings and menus. When it runs out the app stops playback and quits with
    // exit 0, which 240mp.service's ExecStopPost (240mp-stop) turns into a
    // poweroff. 0 when off.
    Q_INVOKABLE void cycleSleepTimer();
    Q_INVOKABLE int  sleepMinutesLeft() const;

    // True only on devices whose smooth-playback decode path can't crop/zoom (the
    // Pi 3 DRM-overlay path). Settings uses this to show the "Smooth Playback"
    // toggle only where the smoothness-vs-crop trade-off actually exists.
    Q_INVOKABLE bool hasSmoothPlaybackTradeoff() const;
    // True where --panscan would blank the video (see cropUnavailable()):
    // the TV Guide info card leaves its CROP button out.
    Q_INVOKABLE bool cropButtonHidden() const { return cropUnavailable(); }

    // Which display fullscreen playback should open on, matching the UI's
    // app-level "display_index" (index into QGuiApplication::screens(), plus
    // that screen's QScreen::name()). main.cpp calls this once at startup;
    // index 0 (the default) adds no mpv args at all. Desktop launches only —
    // the headless VT-handoff path is unaffected.
    void setTargetDisplay(int index, const QString &screenName);

signals:
    void positionChanged(int ms);
    void durationChanged(int ms);
    void playlistPosChanged(int pos);
    // Emitted exactly once when mpv exits, with the reason it ended:
    //   "eof"     — file played to its natural end. (What a module does with this
    //               is its own concern.  as an example: Plex may autoplay the next episode)
    //   "stopped" — user quit/stopped before the end (also the safe default for a
    //               crash/kill with no end-file event).
    //   "failed"  — mpv exited with an error (code 2 — file could not be played;
    //               Up to the module as to when/how to use; for example Plex retries when transcoding).
    // A single signal (rather than one per reason) is deliberate: a Player view
    // connects one handler and branches on `reason`, so it can never silently drop
    // a case the way an unhandled per-reason signal would.
    void playbackEnded(int finalPositionMs, int finalDurationMs, const QString &reason);

    void skipRequested();
    // The OSC's SUBTITLE button when the sub is burned into the stream and mpv
    // has nothing to cycle (see `sub-cycle` in scripts/mpv-osc.lua). The module
    // owns the change — typically stop, re-request the stream, relaunch.
    void subtitleCycleRequested();
    // The OSC's AUDIO button when the track is baked into the stream and mpv has
    // nothing to cycle (see `audio-cycle` in scripts/mpv-osc.lua). As above, the
    // module owns the change.
    void audioCycleRequested();
    // 240-MWii: the QUALITY button (mpv-osc.lua, or the TV Guide card in
    // mpv-status.lua), shown when the module passes a `quality` script-opt.
    // `id` is the one picked in its menu (from the module's list), or empty
    // for the next one along (the phone app's button). The module switches
    // its stream quality and restarts the stream there.
    void qualityRequested(const QString &id);
    // 240-MWii: a subtitle track picked while playing: its language, or empty
    // for off. Lets a module keep the choice when it restarts the stream.
    void subtitlePicked(const QString &lang);
    // The TV Guide info card's QUALITY menu opened / closed.
    void tvguideInfoMenuChanged(bool open);
    // 240-MWii: an episode picked in the OSC's episode list (Down while
    // playing; see "episode-list" in scripts/mpv-osc.lua). The module quits
    // mpv and plays that episode, the same way autoplay plays the next one.
    void episodeJumpRequested(const QString &id);
    // mpv-status.lua closed the TV Guide info card itself (the knob turned
    // past its last button).
    void tvguideInfoClosed();

private slots:
    void onProcessFinished();
    void tryConnectIpc();
    void onIpcReadyRead();

private:
    // Hardware video-decode profile, detected once from /proc/device-tree/model.
    enum class VideoProfile { Pi3, Pi4, PiFullKms, Generic };

    void sendCommand(const QJsonArray &args);
    void onSleepTimeout();
    VideoProfile detectVideoProfile() const;
    // Appends the profile-specific --vo/--gpu-context/--hwdec flags (honouring the
    // app-level "mpv_video_args" override) to a forming mpv argument list.
    void appendVideoArgs(QStringList &args) const;
    // App-level "smooth_playback" setting (default ON). On the Pi 3 this selects the
    // smooth zero-copy overlay path; turning it OFF restores the crop-capable scaler path.
    bool smoothPlaybackEnabled() const;
    // App-level "auto_crop" setting (default OFF). When ON, playback starts with
    // panscan=1 so video fills a CRT/4:3 screen by default (still toggleable live).
    bool autoCropEnabled() const;
    // True when the active decode path can't crop (Pi 3 overlay path with smooth
    // playback ON): --panscan blanks the video there. Gates auto-crop and tells
    // the OSC scripts to hide their CROP button.
    bool cropUnavailable() const;
    // Screen Saver Style COLOR: every theme's text color as RRGGBB, else empty.
    QStringList screensaverColors() const;
    // App-level "video_output_levels" setting (default "Auto"). Returns the mpv
    // value for --video-output-levels ("limited"/"full"), or empty on Auto/unset.
    QString videoOutputLevels() const;

    // Owner token handed to DisplayHandoff, so the app can tell who has the screen.
    static constexpr const char *kHandoffOwner = "mpv";

    AppCore        *m_appCore      = nullptr;
    DisplayHandoff *m_handoff      = nullptr;
    VideoProfile  m_videoProfile  = VideoProfile::Generic;
    QProcess     *m_process        = nullptr;
    QLocalSocket *m_ipc            = nullptr;
    QTimer       *m_connectTimer   = nullptr;
    QTimer       *m_watchdogTimer  = nullptr;
    QTimer       *m_sleepTimer     = nullptr;
    int           m_sleepStep      = 0;   // index into kSleepMinutes; 0 = off
    qint64        m_sleepAtMs      = 0;   // epoch ms the timer runs out; 0 = off
    qint64        m_lastIpcEventMs = 0;
    bool          m_paused         = false;  // mirrors mpv's pause property (watchdog exemption)
    // 240-MWii: the volume carries over from one video to the next (the TV
    // Guide starts a new mpv per program) and across restarts (setting
    // "player_volume"). -1 = never changed: mpv's own default applies.
    int           m_volume         = -1;
    int           m_savedVolume    = -1;
    int           m_currentVolume  = 100;     // what mpv last reported
    QVariantMap   m_companionState;
    bool          m_volumeSeen     = false;   // mpv's first report this video
    void          saveVolume();
    QString       m_appRoot;
    QString       m_dataRoot;
    QString       m_socketPath;
    QString       m_inputConfPath;
    QString       m_logFilePath;
    QString       m_subInfoPath;       // JSON map: external sub URL -> friendly name (for the OSC)
    QString       m_lastEndFileReason;  // mpv end-file "reason" for the current session
    // Set when this session passed --start; cleared once mpv has applied it. See
    // onIpcReadyRead's playback-restart handling for why the option can't just stay set.
    bool          m_pendingStartClear = false;
    int           m_position     = 0;
    int           m_duration     = 0;
    int           m_playlistPos  = -1;
    bool          m_headlessMode = false;
    int           m_displayIndex = 0;   // see setTargetDisplay()
    QString       m_displayScreenName;
    int           m_previousVt   = -1;
    bool          m_hasMpvOscScript     = false;
    bool          m_hasAmbientOscScript = false;
    bool          m_hasMediaKeysScript  = false;
};
