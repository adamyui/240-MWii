#pragma once

#include <QDate>
#include <QObject>
#include <QHash>
#include <QJsonArray>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

class QLocalSocket;
class QProcess;
class QTimer;
class QNetworkAccessManager;
class QNetworkRequest;
class QUrl;

// 240-MWii TV Guide: turns a folder of videos into always-on "channels".
//
//   <TV Guide folder>/<Channel>/…any subfolders…/videos
//
// <Channel>/bumpers/ holds that channel's bumpers: never scheduled as
// programs, only used as filler.
//
// Each channel gets a random schedule per day (seeded by channel + date, so it
// is stable across restarts and new every day; reroll() deals new ones):
//   • a long video plays in full; its slot runs to the next half-hour mark
//     (min 30 min), or on a cable-style channel (setChannelStyle) to its
//     length + 25% rounded up to 5 min, so programs can start at :40 or
//     :55 like cable TV, and the spare time is filled with random bumpers: most
//     in ad breaks inside the video (whole bumpers only, up to 4 min each),
//     about 2 min plus any overflow after it. The breaks go at the video's
//     break points from <TV Guide folder>/ad_breaks.json, else evenly
//     spaced (~8 min apart in a half-hour show, ~13 in a movie)
//   • short videos (< kShortMs) are packed into 30-minute blocks, the rest of
//     the block filled with bumpers
//   • near midnight only videos that fit before it are picked, so nothing is
//     ever cut
// A channel without bumpers shows that filler time as blank ("stand by").
//
// Jellyfin sources (Settings > TV Guide > TV Guide Sources): a channel can
// also pull programs from Jellyfin playlists, libraries, folders, collections,
// series or seasons, using the Jellyfin module's sign-in. A source can also be
// added as bumpers: its videos then join the channel's filler, like
// <Channel>/bumpers/ (streamed as the original file). Lengths come from
// Jellyfin (no probing). The lists are fetched each time the guide opens and
// kept in tv_guide_remote.json; if the server doesn't answer, the last list
// it gave is used, so the schedule stays the same (those programs just can't
// play until it's back). Sources are saved in tv_guide_sources.json. A source can name a channel
// that has no folder: it becomes a Jellyfin-only channel (no bumpers).
// Bumpers in a channel's bumpers/ folder that are 4:3 pictures with black bars
// on the sides of a widescreen file are found in the background after a scan
// (ffmpeg cropdetect, cached in <dataRoot>/tv_guide_crops.json), and
// scripts/mpv-tvguide-crop.lua cuts the bars off while they play.
// Durations come from ffprobe and are cached in <dataRoot>/tv_guide_durations.json
// so only new files are probed. Times are epoch milliseconds (JS Date.now()).
class TvGuideBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool ready READ ready NOTIFY readyChanged)
    // 240-MWii: how loud the guide music is right now (RMS, 0–1; 0 when none
    // plays), for the STARFIELD screen saver. Only measured while wanted.
    Q_PROPERTY(double musicLevel READ musicLevel NOTIFY musicLevelChanged)
public:
    explicit TvGuideBackend(const QString &appRoot, const QString &dataRoot,
                            QObject *parent = nullptr);
    ~TvGuideBackend() override;

    bool ready() const { return m_ready; }
    double musicLevel() const { return m_musicLevel; }
    // The STARFIELD screen saver turns this on while it shows.
    Q_INVOKABLE void setMusicLevelWanted(bool wanted);

    // (Re)scan the folder and probe new files; emits scanProgress, then
    // readyChanged (or errorOccurred). Cheap when nothing changed.
    Q_INVOKABLE void start();
    Q_INVOKABLE QString guideRoot() const;

    // [{ index, name }]
    Q_INVOKABLE QVariantList channels() const;

    // Programs overlapping [fromMs, toMs) for the guide grid; a block of shorts
    // is one program. [{ start, end, title, subtitle, block }]
    Q_INVOKABLE QVariantList programs(int channel, double fromMs, double toMs);

    // What's on at atMs: { valid, blank, file, show, episode, title, start,
    // playEnd, slotEnd, offsetSec, playSec, nextTitle, nextStart }
    Q_INVOKABLE QVariantMap airingAt(int channel, double atMs);

    // 240-MWii: throw away every channel's schedule and deal new random ones
    // (today's included). The new seed is saved, so it survives restarts.
    // noCommercials: the new schedules have no bumpers and no time slots:
    // each channel's videos play back to back (same picking rules: never the
    // same show twice in a row, a show's episodes in order). Saved too; a
    // normal re-roll goes back to schedules with commercials.
    Q_INVOKABLE void reroll(bool noCommercials = false);
    Q_INVOKABLE bool noCommercials() const { return m_noAds; }

    // Guide music: plays while the guide grid is up, stops before a channel
    // plays (the sound card can only be opened by one player at a time).
    // From the Guide Music Folder (default /mnt/ssd/tvguidemusic): audio
    // files, .m3u playlists, and YouTube / YouTube Music links in any .txt file.
    Q_INVOKABLE void startMusic();
    Q_INVOKABLE void stopMusic();
    // Guide music volume (0–100, saved), changed by delta; returns the new one.
    Q_INVOKABLE int musicVolumeStep(int delta);
    // Next (+1) / previous (-1) song.
    Q_INVOKABLE void musicSkip(int direction);

    // Grab a frame of what's airing right now (ffmpeg) → previewReady.
    Q_INVOKABLE void requestPreview(int channel);
    // mpv arguments for Volume Leveling (empty when it's OFF).
    Q_INVOKABLE QStringList volumeLevelingArgs() const;
    // mpv options for a program streamed from Jellyfin: ride out Wi-Fi dips
    // (buffer a few seconds before resuming after a stall).
    Q_INVOKABLE QStringList streamArgs() const;
    // 240-MWii: the info card's QUALITY button. The Jellyfin programs' stream
    // quality starts at Settings > TV Guide > Jellyfin Quality each time the
    // guide opens; cycleStreamQuality steps it (480p, 720p, 1080p, Original)
    // and rebuilds their stream URLs, so the next tune plays at it.
    Q_INVOKABLE QString streamQualityLabel() const;
    Q_INVOKABLE QString cycleStreamQuality();
    Q_INVOKABLE QString setStreamQuality(const QString &quality);   // 480p … 1080p, auto

    // ── Jellyfin sources ──
    // Every channel name (folders + Jellyfin-only): [{ name, sources, folder }]
    Q_INVOKABLE QVariantList channelFolders();
    // A channel's sources: [{ id, name, type, bumpers }]
    Q_INVOKABLE QVariantList sourcesFor(const QString &channel);
    // bumpers: the source's videos are filler instead of programs.
    Q_INVOKABLE void addSource(const QString &channel, const QString &id,
                               const QString &name, const QString &type,
                               bool bumpers = false);
    Q_INVOKABLE void removeSource(const QString &channel, int index);
    // How a channel's slots are timed: "grid" (to the half hour) or "cable"
    // (length + 25%, to 5 min). Saved in tv_guide_sources.json.
    Q_INVOKABLE QString channelStyle(const QString &channel);
    Q_INVOKABLE void setChannelStyle(const QString &channel, const QString &style);
    Q_INVOKABLE bool jellyfinSignedIn();
    // The token mpv needs for Jellyfin streams (empty when not signed in).
    Q_INVOKABLE QString jellyfinToken();
    // Children of a Jellyfin item ("" = the user's libraries) →
    // jellyfinBrowseReady(parentId, [{ id, name, type, isFolder, info }])
    Q_INVOKABLE void jellyfinBrowse(const QString &parentId, const QString &parentType);

public slots:
    // Wired by AppCore::registerModule (by name): a new folder → rescan.
    void onSettingChanged(const QString &moduleId, const QString &key, const QVariant &value);

signals:
    void readyChanged();
    void scheduleChanged();      // re-rolled, from the guide or the phone app
    void musicLevelChanged();
    void scanProgress(int done, int total);
    void errorOccurred(const QString &message);
    void previewReady(int channel, const QString &url);
    void sourcesChanged();
    void jellyfinBrowseReady(const QString &parentId, const QVariantList &items);
    void jellyfinBrowseFailed(const QString &parentId, const QString &message);

private:
    struct Video {
        QString path;
        QString show;      // first folder under the channel, or the file title
        QString episode;   // cleaned file name
        qint64  durMs = 0;
        bool    remote = false;   // a Jellyfin stream (path is its URL)
        QString stillPath;        // Jellyfin: the original file, for preview frames
        QString serverPath;       // Jellyfin: the file's path on the server (for ad_breaks.json)
        QString remoteId;         // Jellyfin program (not a bumper): its item id, to rebuild path
        QVector<qint64> breaksMs; // ad break points from ad_breaks.json (sorted)
    };
    struct Channel {
        QString name;
        QVector<int> videos;    // programs: indices into m_videos
        QVector<int> bumpers;   // filler from <Channel>/bumpers/
    };
public:
    // One scheduled airing: plays [start, playEnd), blank [playEnd, slotEnd).
    // Airings sharing `group` are one guide program: a video plus the bumpers
    // after it, or a whole shorts block.
    struct Airing {
        qint64 start = 0, playEnd = 0, slotEnd = 0;
        int video = -1;
        int group = -1;
        bool bumper = false;
        bool block = false;    // part of a shorts block
        qint64 seek = 0;       // where in the file this airing starts (second half)
    };
    // No-commercials schedules run on from one day into the next: where the
    // day before left off (the end of its last video, often after midnight),
    // its last show, and each show's next episode.
    struct ChainState {
        qint64 end = 0;
        QString lastShow;
        QHash<QString, int> nextEp;   // show → index of its next episode
    };
private:

    QString resolveRoot() const;
    void loadCache();
    void saveCache() const;
    void probeNext();
    void finishScan();
    void loadAdBreaks();          // ad_breaks.json → Video::breaksMs (SSD and Jellyfin videos)
    void loadTimeOfDay();         // <TV Guide folder>/time_of_day.json → m_moods
    // Side-bar detection for local bumpers (one ffmpeg at a time, low priority).
    void loadCrops();
    void saveCrops() const;
    void startCropScan();
    void cropNext();
    static QString parseCrop(const QString &ffmpegLog);   // → "WxH+X+Y" or ""
    QString cropFor(int video) const;                     // cached result for a video
    QStringList cropArgs(const QStringList &ranges) const;
    // By value (implicitly shared): a later call may rehash m_days.
    QVector<Airing> daySchedule(int channel, qint64 atMs);
    // in (no-commercials mode): the state the day starts from; its videos
    // then play back to back from in->end, and *endState gets where it ends.
    QVector<Airing> buildDay(int channel, qint64 dayStart, qint64 dayEnd,
                             const ChainState *in = nullptr,
                             ChainState *endState = nullptr) const;
    ChainState chainStateAt(int channel, const QDate &day);   // no-commercials only
    int findAiring(const QVector<Airing> &day, qint64 atMs) const;
    QString showTitle(int video) const;
    void programText(const QVector<Airing> &day, int first, int last,
                     QString *title, QString *subtitle) const;

    static QString cleanName(const QString &fileName);

    // Jellyfin
    struct Source { QString id, name, type; bool bumpers = false; };
    struct JellyfinAuth { QString server, token, userId, deviceId; };
    JellyfinAuth jellyfinAuth() const;      // from the Jellyfin module's jellyfin_auth.json
    // The stream URL for a Jellyfin item: the original file under Direct Play,
    // else an HLS transcode capped like the Jellyfin module's Video Quality.
    // TV Guide's Jellyfin Quality, or (Same as Jellyfin) the Jellyfin
    // module's video_quality.
    QString jellyfinQuality() const;
    QString m_streamQuality;   // in effect for Jellyfin programs (QUALITY button)
    static QString jellyfinStreamUrl(const JellyfinAuth &auth, const QString &id,
                                     const QString &quality);
    QNetworkRequest jellyfinRequest(const JellyfinAuth &auth, const QUrl &url) const;
    void loadSources();
    void saveSources() const;
    void startRemote();                     // fetch every source's item list
    void maybeFinish();                     // finishScan once probes + fetches are done
    static QJsonArray parseRemoteItems(const QByteArray &body);
    void loadRemoteCache();                 // tv_guide_remote.json → m_remoteItems
    void saveRemoteCache() const;

    QString m_appRoot;
    QString m_dataRoot;
    QString m_root;
    bool m_ready = false;
    bool m_scanning = false;

    QVector<Video>   m_videos;
    QVector<Channel> m_channels;

    // ffprobe cache: path → {size, mtime, durMs}
    struct CacheEntry { qint64 size = 0; qint64 mtime = 0; qint64 durMs = 0; };
    QHash<QString, CacheEntry> m_cache;
    QStringList m_probeQueue;
    int m_probeActive = 0;
    int m_probeTotal = 0;
    int m_probeDone = 0;

    QHash<QString, QVector<Airing>> m_days;   // "channel|yyyy-MM-dd" → schedule
    QString m_rerollSeed;   // mixed into every day's seed; "" until the first re-roll
    bool m_noAds = false;   // no-commercials schedules (tv_guide_no_ads.txt)
    QDate m_noAdsAnchor;    // the day they were rolled: the chain starts there at midnight
    QHash<QString, ChainState> m_chain;   // "channel|yyyy-MM-dd" → state at that day's start

    QHash<QString, QVector<Source>> m_sources;   // channel name → sources
    QSet<QString> m_cableChannels;               // channels timed cable-style
    // Time-of-day mood: show name (lower case) → the parts of the day it airs
    // in, as bits (1 morning, 2 afternoon, 4 evening, 8 night). Untagged
    // shows air at any time.
    QHash<QString, int> m_moods;
    QHash<QString, QJsonArray> m_remoteItems;     // source id → [{ id, show, episode, durMs }]
                                                  // (last good list; saved in tv_guide_remote.json)
    bool m_remoteLoaded = false;
    QNetworkAccessManager *m_nam = nullptr;
    int m_remotePending = 0;
    QSet<QString> m_remoteDown;                  // sources the server didn't return this scan
                                                 // (their saved list is used instead)

    struct CropEntry { qint64 size = 0; qint64 mtime = 0; QString crop; };
    QHash<QString, CropEntry> m_crops;          // bumper path → side bars to cut ("" = none)
    bool m_cropsLoaded = false;
    QStringList m_cropQueue;
    QProcess *m_cropProc = nullptr;

    // Guide music
    QString musicRoot() const;
    bool moduleToggle(const char *key, bool def) const;
    void playMusic(const QStringList &files, const QStringList &youtube);
    QProcess *m_music = nullptr;           // mpv, audio only
    QLocalSocket *m_musicIpc = nullptr;    // its IPC socket: volume, skip
    int m_musicVolume = -1;                // -1 until loaded
    // Music level: mpv's astats filter (@ssviz) reports each audio frame's
    // RMS; asked for over the IPC socket every ~70 ms while wanted.
    bool m_levelWanted = false;
    double m_musicLevel = 0;
    QTimer *m_levelTimer = nullptr;
    QByteArray m_musicIpcBuf;
    void setMusicLevel(double level);
    void readMusicIpc();
    int musicVolume();
    void connectMusicIpc(int serial, int attempt);
    void musicCommand(const QJsonArray &command);
    QProcess *m_musicList = nullptr;       // yt-dlp listing the YouTube links
    int m_musicSerial = 0;                 // bumped by stopMusic: stale listings are dropped
    QStringList m_ytLinks;                 // the links m_ytTracks was listed from
    QStringList m_ytTracks;                // their songs (watch URLs), kept for the session

    QProcess *m_preview = nullptr;
    int m_previewSerial = 0;

    static constexpr qint64 kMinuteMs   = 60LL * 1000;
    static constexpr qint64 kHalfHourMs = 30LL * 60 * 1000;
    static constexpr qint64 kCableStepMs = 5LL * 60 * 1000;   // cable-style slots round to this
    static constexpr qint64 kCablePlanMs = 4LL * 60 * 60 * 1000;  // cable-style: last hours planned to end at midnight
    static constexpr qint64 kMaxBreakMs = 4LL * 60 * 1000;    // longest ad break inside a show
    static constexpr qint64 kTailMs     = 2LL * 60 * 1000;    // bumpers kept for after a show
    static constexpr qint64 kExactFillMs = 10LL * 60 * 1000;  // best-fit bumpers into the last this-much of a gap
    static constexpr qint64 kShortMs    = 12LL * 60 * 1000;   // shorter → 30-min blocks
    static constexpr int    kMaxProbes  = 2;
};
