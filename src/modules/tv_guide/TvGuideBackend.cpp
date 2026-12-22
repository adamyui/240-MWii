#include "TvGuideBackend.h"
#include "../../util/MpvLocator.h"
#include "../../util/YtDlpLocator.h"

#include <QCollator>
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QLocalSocket>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSet>
#include <QSysInfo>
#include <QUrlQuery>
#include <QProcess>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <utility>

static const char *kModuleId = "com.240mp.tv_guide";
static const QStringList kVideoExts = {
    "mp4", "mkv", "avi", "mov", "m4v", "webm", "wmv", "flv", "mpg", "mpeg",
    "ts", "m2ts", "vob"
};

TvGuideBackend::TvGuideBackend(const QString &appRoot, const QString &dataRoot, QObject *parent)
    : QObject(parent), m_appRoot(appRoot), m_dataRoot(dataRoot),
      m_nam(new QNetworkAccessManager(this))
{
    QFile f(m_dataRoot + "/tv_guide_reroll.txt");
    if (f.open(QIODevice::ReadOnly))
        m_rerollSeed = QString::fromUtf8(f.readAll()).trimmed();
    QFile na(m_dataRoot + "/tv_guide_no_ads.txt");
    if (na.open(QIODevice::ReadOnly)) {
        m_noAdsAnchor = QDate::fromString(QString::fromUtf8(na.readAll()).trimmed(), Qt::ISODate);
        m_noAds = m_noAdsAnchor.isValid();
    }
}

TvGuideBackend::~TvGuideBackend() {
    stopMusic();
    if (m_preview) m_preview->kill();
    if (m_cropProc) { m_cropProc->disconnect(this); m_cropProc->kill(); }
}

// ── Folder ────────────────────────────────────────────────────────────────────

// tv_guide.guide_directory if set, else <Local Files media folder>/TV Shows/TV Guide.
QString TvGuideBackend::resolveRoot() const {
    QJsonObject modules;
    QFile f(m_dataRoot + "/config.json");
    if (f.open(QIODevice::ReadOnly))
        modules = QJsonDocument::fromJson(f.readAll()).object()["modules"].toObject();
    const QString own = modules[kModuleId].toObject()["guide_directory"].toString();
    if (!own.isEmpty()) return own;
    QString media = modules["com.240mp.local_files"].toObject()["media_directory"].toString();
    if (media.isEmpty()) media = m_dataRoot + "/media";
    return media + "/TV Shows/TV Guide";
}

QString TvGuideBackend::guideRoot() const {
    return m_root.isEmpty() ? resolveRoot() : m_root;
}

void TvGuideBackend::onSettingChanged(const QString &moduleId, const QString &key, const QVariant &) {
    if ((moduleId == QLatin1String(kModuleId) && key == QLatin1String("guide_directory"))
        || (moduleId == QLatin1String("com.240mp.local_files") && key == QLatin1String("media_directory"))) {
        m_ready = false;   // re-scanned next time the guide opens
        emit readyChanged();
    }
}

// "He-Man_S01E02.The.Diamond.Ray [1080p].mkv" → "He-Man S01E02 The Diamond Ray"
QString TvGuideBackend::cleanName(const QString &fileName) {
    QString s = QFileInfo(fileName).completeBaseName();
    static const QRegularExpression brackets(QStringLiteral("\\[[^\\]]*\\]"));
    s.remove(brackets);
    s.replace(QLatin1Char('_'), QLatin1Char(' '));
    s.replace(QLatin1Char('.'), QLatin1Char(' '));
    return s.simplified();
}

QString TvGuideBackend::showTitle(int video) const {
    if (video < 0 || video >= m_videos.size()) return QString();
    return m_videos[video].show;
}

// ── Scan + durations ──────────────────────────────────────────────────────────

void TvGuideBackend::loadCache() {
    m_cache.clear();
    QFile f(m_dataRoot + "/tv_guide_durations.json");
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject files = QJsonDocument::fromJson(f.readAll()).object()["files"].toObject();
    for (auto it = files.begin(); it != files.end(); ++it) {
        const QJsonObject e = it.value().toObject();
        CacheEntry c;
        c.size  = qint64(e["s"].toDouble());
        c.mtime = qint64(e["m"].toDouble());
        c.durMs = qint64(e["d"].toDouble());
        m_cache.insert(it.key(), c);
    }
}

void TvGuideBackend::saveCache() const {
    QJsonObject files;
    for (auto it = m_cache.begin(); it != m_cache.end(); ++it) {
        files.insert(it.key(), QJsonObject{
            { "s", double(it.value().size) },
            { "m", double(it.value().mtime) },
            { "d", double(it.value().durMs) },
        });
    }
    QFile f(m_dataRoot + "/tv_guide_durations.json");
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(QJsonObject{ { "version", 1 }, { "files", files } }).toJson(QJsonDocument::Compact));
}

void TvGuideBackend::start() {
    if (m_scanning) return;
    m_root = resolveRoot();
    loadSources();

    const QDir rootDir(m_root);
    const bool haveFolder = rootDir.exists();
    if (!haveFolder && m_sources.isEmpty()) {
        m_ready = false;
        emit readyChanged();
        emit errorOccurred(QStringLiteral("NO TV GUIDE FOLDER FOUND\n\nCREATE ONE FOLDER PER CHANNEL IN:\n") + m_root);
        return;
    }
    if (haveFolder && QStandardPaths::findExecutable("ffprobe").isEmpty()) {
        m_ready = false;
        emit readyChanged();
        emit errorOccurred(QStringLiteral("FFMPEG IS NOT INSTALLED\n\nRUN: SUDO APT INSTALL FFMPEG"));
        return;
    }

    m_videos.clear();
    m_channels.clear();
    m_days.clear();
    m_chain.clear();
    m_probeQueue.clear();
    loadCache();

    QStringList channelNames = haveFolder
        ? rootDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name | QDir::IgnoreCase)
        : QStringList();
    // A channel is its folder: one whose folder was removed from the TV Guide
    // folder goes too, Jellyfin sources and all (they're kept in the sources
    // file, so putting the folder back brings the channel back as it was).
    // Only with no TV Guide folder at all (SSD not mounted) do channels with
    // Jellyfin sources air on those alone.
    QStringList extra;
    if (!haveFolder) {
        for (auto it = m_sources.constBegin(); it != m_sources.constEnd(); ++it)
            if (!it.value().isEmpty()) extra << it.key();
    }
    extra.sort(Qt::CaseInsensitive);
    channelNames << extra;

    for (const QString &chName : channelNames) {
        const QString chPath = rootDir.absoluteFilePath(chName);
        QStringList files;
        QDirIterator it(chPath, QDir::Files, QDirIterator::Subdirectories);
        while (it.hasNext()) {
            const QString p = it.next();
            const QFileInfo fi(p);
            if (fi.fileName().startsWith(QLatin1Char('.'))) continue;
            if (kVideoExts.contains(fi.suffix().toLower())) files << p;
        }
        // Natural order ("Episode 9" before "Episode 10"): a show's episodes
        // air in this order.
        QCollator collator;
        collator.setNumericMode(true);
        collator.setCaseSensitivity(Qt::CaseInsensitive);
        std::sort(files.begin(), files.end(), [&collator](const QString &a, const QString &b) {
            return collator.compare(a, b) < 0;
        });

        Channel ch;
        ch.name = chName;
        const QDir chDir(chPath);
        for (const QString &p : files) {
            const QFileInfo fi(p);
            Video v;
            v.path = p;
            const QStringList parts = chDir.relativeFilePath(p).split(QLatin1Char('/'));
            const bool isBumper = parts.size() > 1
                && parts.first().compare(QLatin1String("bumpers"), Qt::CaseInsensitive) == 0;
            v.episode = cleanName(fi.fileName());
            v.show = isBumper ? QStringLiteral("BREAK")
                              : (parts.size() > 1 ? parts.first() : v.episode);

            const qint64 size  = fi.size();
            const qint64 mtime = fi.lastModified().toSecsSinceEpoch();
            const auto c = m_cache.constFind(p);
            if (c != m_cache.constEnd() && c->size == size && c->mtime == mtime)
                v.durMs = c->durMs;            // known (0 = unreadable, skipped)
            else
                m_probeQueue << p;
            (isBumper ? ch.bumpers : ch.videos) << int(m_videos.size());
            m_videos << v;
        }
        // Kept even with no local videos: Jellyfin sources may fill it.
        // finishScan drops channels that end up empty.
        m_channels << ch;
    }

    m_probeTotal = int(m_probeQueue.size());
    m_probeDone = 0;
    m_scanning = true;
    if (m_probeTotal > 0) emit scanProgress(0, m_probeTotal);
    startRemote();                       // first: with nothing to probe, maybeFinish runs at once
    for (int i = 0; i < kMaxProbes; ++i) probeNext();
    maybeFinish();
}

void TvGuideBackend::maybeFinish() {
    if (m_scanning && m_probeQueue.isEmpty() && m_probeActive == 0 && m_remotePending == 0)
        finishScan();
}

void TvGuideBackend::probeNext() {
    if (m_probeQueue.isEmpty()) {
        maybeFinish();
        return;
    }
    const QString path = m_probeQueue.takeFirst();
    ++m_probeActive;

    auto *p = new QProcess(this);
    auto done = [this, p, path]() {
        if (p->property("handled").toBool()) return;
        p->setProperty("handled", true);
        bool ok = false;
        const double secs = QString::fromUtf8(p->readAllStandardOutput()).trimmed().toDouble(&ok);
        const QFileInfo fi(path);
        CacheEntry c;
        c.size  = fi.size();
        c.mtime = fi.lastModified().toSecsSinceEpoch();
        c.durMs = (ok && secs > 0) ? qint64(secs * 1000.0) : 0;
        m_cache.insert(path, c);
        p->deleteLater();
        --m_probeActive;
        ++m_probeDone;
        emit scanProgress(m_probeDone, m_probeTotal);
        probeNext();
    };
    connect(p, &QProcess::finished, this, done);
    connect(p, &QProcess::errorOccurred, this, [done](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) done();
    });
    QTimer::singleShot(30000, p, [p]() { p->kill(); });
    p->start(QStringLiteral("ffprobe"),
             { "-v", "error", "-show_entries", "format=duration",
               "-of", "default=nw=1:nk=1", path });
}

void TvGuideBackend::finishScan() {
    m_scanning = false;
    saveCache();

    for (Video &v : m_videos) {
        const auto c = m_cache.constFind(v.path);
        if (c != m_cache.constEnd()) v.durMs = c->durMs;
    }
    loadTimeOfDay();

    // Jellyfin sources join their channel's programs, or its bumpers for a
    // bumper source (each item once per kind).
    const JellyfinAuth auth = jellyfinAuth();
    if (!auth.server.isEmpty()) {
        m_streamQuality = jellyfinQuality();
        const QString quality = m_streamQuality;
        for (Channel &ch : m_channels) {
            QSet<QString> seen, seenBumpers;
            const QVector<Source> srcs = m_sources.value(ch.name);
            for (const Source &src : srcs) {
                QSet<QString> &done = src.bumpers ? seenBumpers : seen;
                // Server down: m_remoteItems still holds the last list it gave.
                const QJsonArray items = m_remoteItems.value(src.id);
                for (const QJsonValue &val : items) {
                    const QJsonObject o = val.toObject();
                    const QString id = o["id"].toString();
                    if (id.isEmpty() || done.contains(id)) continue;
                    done.insert(id);
                    Video v;
                    v.stillPath = auth.server + QStringLiteral("/Videos/") + id
                                  + QStringLiteral("/stream?static=true");
                    // Bumpers are short: the original file starts at once, where
                    // a transcode would spend seconds starting up for each one.
                    v.path = src.bumpers ? v.stillPath : jellyfinStreamUrl(auth, id, quality);
                    if (!src.bumpers) v.remoteId = id;
                    v.show = o["show"].toString();
                    v.episode = o["episode"].toString();
                    v.durMs = qint64(o["durMs"].toDouble());
                    v.serverPath = o["path"].toString();
                    v.remote = true;
                    (src.bumpers ? ch.bumpers : ch.videos) << int(m_videos.size());
                    m_videos << v;
                }
            }
        }
    }
    loadAdBreaks();                                // after the Jellyfin videos join

    QVector<Channel> kept;
    for (Channel ch : m_channels) {
        QVector<int> playable, fillers;
        for (int i : ch.videos)
            if (m_videos[i].durMs > 0) playable << i;
        for (int i : ch.bumpers)
            if (m_videos[i].durMs > 0) fillers << i;
        ch.videos = playable;
        ch.bumpers = fillers;
        if (!ch.videos.isEmpty()) kept << ch;
    }
    m_channels = kept;
    m_days.clear();
    m_chain.clear();
    m_ready = !m_channels.isEmpty();
    startCropScan();
    emit readyChanged();
    if (!m_ready)
        emit errorOccurred(m_sources.isEmpty()
            ? QStringLiteral("NO PLAYABLE VIDEOS FOUND IN\n") + m_root
            : QStringLiteral("NO PLAYABLE VIDEOS FOUND\n\nCHECK THE CHANNEL FOLDERS IN\n") + m_root
              + QStringLiteral("\nAND THAT JELLYFIN IS SIGNED IN"));
}

// Ad break points: ad_breaks.json in the TV Guide folder (or, failing that,
// 240-MP's data folder, next to config.json), as
//   { "episodes": { "<path>": { "duration": seconds, "breaks": [seconds, …] } } }
// <path> is the file's path under the TV Guide folder, or its path under any
// folder: an entry matches every video whose path ends with it. So a file
// made by scripts/find-ad-breaks.py on the Jellyfin server ("Futurama/Season
// 1/E01.mkv" under its TV Shows folder) matches the Jellyfin episode stored
// at D:\Media\TV Shows\Futurama\Season 1\E01.mkv. A video whose length no
// longer matches (replaced since the breaks were found) is ignored, as are
// points within 10 s of either end. Videos not listed, or listed with no
// breaks, get evenly spaced breaks.
void TvGuideBackend::loadAdBreaks() {
    QFile f(QDir(m_root).filePath(QStringLiteral("ad_breaks.json")));
    if (!f.exists()) f.setFileName(m_dataRoot + QStringLiteral("/ad_breaks.json"));
    if (!f.open(QIODevice::ReadOnly)) return;
    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &err);
    if (err.error != QJsonParseError::NoError) {
        qWarning("[TvGuide] ad_breaks.json: %s (ads air halfway instead)",
                 qPrintable(err.errorString()));
        return;
    }
    const QJsonObject eps = doc.object().value(QStringLiteral("episodes")).toObject();
    // Also match ignoring case (and \ for /), for files named on Windows,
    // and by the end of the path: entries by their file name, then checked.
    auto norm = [](QString p) { return p.replace(QLatin1Char('\\'), QLatin1Char('/')).toLower(); };
    QHash<QString, QJsonObject> loose;
    QMultiHash<QString, QString> byName;           // file name → normalized key
    for (auto it = eps.constBegin(); it != eps.constEnd(); ++it) {
        const QString k = norm(it.key());
        loose.insert(k, it.value().toObject());
        byName.insert(k.section(QLatin1Char('/'), -1), k);
    }

    const QDir root(m_root);
    int matched = 0, stale = 0;
    for (Video &v : m_videos) {
        v.breaksMs.clear();
        if (v.durMs <= 0) continue;
        const QString full = norm(v.remote ? v.serverPath : v.path);
        if (full.isEmpty()) continue;
        QJsonObject e;
        if (!v.remote) {
            const QString rel = root.relativeFilePath(v.path);
            e = eps.value(rel).toObject();
            if (e.isEmpty()) e = loose.value(norm(rel));
        }
        if (e.isEmpty()) {
            const QString name = full.section(QLatin1Char('/'), -1);
            for (auto it = byName.constFind(name); it != byName.constEnd() && it.key() == name; ++it) {
                if (full == it.value() || full.endsWith(QLatin1Char('/') + it.value())) {
                    e = loose.value(it.value());
                    break;
                }
            }
        }
        if (e.isEmpty()) continue;
        const double listed = e.value(QStringLiteral("duration")).toDouble();
        if (listed > 0 && qAbs(qint64(listed * 1000.0) - v.durMs) > 5000) { ++stale; continue; }
        for (const QJsonValue &b : e.value(QStringLiteral("breaks")).toArray()) {
            const qint64 ms = qint64(b.toDouble() * 1000.0);
            if (ms > 10000 && ms < v.durMs - 10000) v.breaksMs << ms;
        }
        std::sort(v.breaksMs.begin(), v.breaksMs.end());
        v.breaksMs.erase(std::unique(v.breaksMs.begin(), v.breaksMs.end()), v.breaksMs.end());
        if (!v.breaksMs.isEmpty()) ++matched;
    }
    qInfo("[TvGuide] ad_breaks.json: break points for %d videos (%d skipped: length changed)",
          matched, stale);
}

// Time-of-day mood: <TV Guide folder>/time_of_day.json, as
//   { "shows": { "Sesame Street": "morning",
//                "Cowboy Bebop": ["evening", "night"] } }
// Show names as the guide shows them (a show's folder name, or the series
// name for Jellyfin sources), any case. Parts of the day: morning (6 AM -
// noon), afternoon (noon - 5 PM), evening (5 - 10 PM), night (10 PM - 6 AM).
// A tagged show is only picked in its parts of the day while anything else
// can air then; untagged shows air whenever.
void TvGuideBackend::loadTimeOfDay() {
    m_moods.clear();
    QFile f(QDir(m_root).filePath(QStringLiteral("time_of_day.json")));
    if (!f.open(QIODevice::ReadOnly)) return;
    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &err);
    if (err.error != QJsonParseError::NoError) {
        qWarning("[TvGuide] time_of_day.json: %s (shows air at any time)",
                 qPrintable(err.errorString()));
        return;
    }
    QJsonObject shows = doc.object().value(QStringLiteral("shows")).toObject();
    if (shows.isEmpty()) shows = doc.object();          // a bare { show: parts } works too
    auto bitFor = [](QString part) -> int {
        part = part.trimmed().toLower();
        if (part == QLatin1String("morning"))   return 1;
        if (part == QLatin1String("afternoon")) return 2;
        if (part == QLatin1String("evening"))   return 4;
        if (part == QLatin1String("night") || part == QLatin1String("late night")) return 8;
        if (part == QLatin1String("day") || part == QLatin1String("daytime")) return 1 | 2;
        return 0;
    };
    for (auto it = shows.constBegin(); it != shows.constEnd(); ++it) {
        int mask = 0;
        if (it.value().isArray()) {
            for (const QJsonValue &p : it.value().toArray()) mask |= bitFor(p.toString());
        } else {
            for (const QString &p : it.value().toString().split(QLatin1Char(',')))
                mask |= bitFor(p);
        }
        if (mask) m_moods.insert(it.key().trimmed().toLower(), mask);
    }
    qInfo("[TvGuide] time_of_day.json: %d shows tagged", int(m_moods.size()));
}

// The part of the day `ms` falls in, as a time_of_day.json bit.
static int partOfDay(qint64 ms) {
    const int h = QDateTime::fromMSecsSinceEpoch(ms).time().hour();
    if (h >= 6 && h < 12)  return 1;
    if (h >= 12 && h < 17) return 2;
    if (h >= 17 && h < 22) return 4;
    return 8;
}

// ── Schedules ────────────────────────────────────────────────────────────────

// FNV-1a: a seed that's the same on every run (Qt's own hashing is randomized).
static quint32 stableSeed(const QString &s) {
    quint32 h = 2166136261u;
    for (char c : s.toUtf8()) { h ^= quint8(c); h *= 16777619u; }
    return h;
}

QVector<TvGuideBackend::Airing>
TvGuideBackend::buildDay(int channel, qint64 dayStart, qint64 dayEnd,
                         const ChainState *in, ChainState *endState) const {
    QVector<Airing> out;
    const QVector<int> &pool = m_channels[channel].videos;
    const QVector<int> &fillPool = m_channels[channel].bumpers;
    if (pool.isEmpty()) return out;

    const QString date = QDateTime::fromMSecsSinceEpoch(dayStart).date().toString(Qt::ISODate);
    // The re-roll seed is left out until there is one, so schedules from before
    // re-roll existed stay the same.
    QString seed = m_channels[channel].name + QLatin1Char('|') + date;
    if (!m_rerollSeed.isEmpty())
        seed += QLatin1Char('|') + m_rerollSeed;
    QRandomGenerator rng(stableSeed(seed));

    // Programs: shows are picked at random (a show with more episodes comes up
    // more often: one ticket per episode in a shuffle-bag), never the same
    // show twice in a row, and each show plays its episodes in order, from a
    // random one each day, so a show that comes back later in the day carries
    // on with the next episode. Bumpers: a shuffle-bag, each plays once before
    // any repeats. Videos set aside while filling a shorts block, or near
    // midnight, wait in `deferred` and air next.
    QVector<int> bag, deferred, fillBag;     // bag: show tickets
    int bagPos = 0, fillPos = 0, lastFill = -1, lastShow = -1;
    QHash<int, int> showOf, posInShow;       // video → its show, its place in it
    QVector<QVector<int>> episodes;          // show → its videos, in order
    {
        QHash<QString, int> showIndex;
        for (int i : pool) {
            const QString key = m_videos[i].show;
            auto it = showIndex.constFind(key);
            const int s = it != showIndex.constEnd() ? it.value() : int(episodes.size());
            if (s == episodes.size()) { showIndex.insert(key, s); episodes.append(QVector<int>()); }
            showOf.insert(i, s);
            posInShow.insert(i, int(episodes[s].size()));
            episodes[s] << i;
        }
    }
    QVector<int> nextEp(episodes.size());   // show → index of its next episode
    for (int s = 0; s < episodes.size(); ++s)
        nextEp[s] = int(rng.bounded(quint32(episodes[s].size())));
    const bool oneShow = episodes.size() <= 1;
    // Each show's time-of-day mask (0 = any time), and the time being filled.
    QVector<int> moodOf(episodes.size(), 0);
    for (int s = 0; s < episodes.size(); ++s)
        moodOf[s] = m_moods.value(m_videos[episodes[s].first()].show.trimmed().toLower(), 0);
    qint64 fillingAt = dayStart;
    auto inMood = [&](int s) {
        return moodOf[s] == 0 || (moodOf[s] & partOfDay(fillingAt)) != 0;
    };
    // Whether any show (other than the last one) suits the time: if none
    // does, moods are ignored rather than leave nothing to pick.
    auto anyInMood = [&]() {
        for (int s = 0; s < episodes.size(); ++s)
            if ((s != lastShow || oneShow) && inMood(s)) return true;
        return false;
    };
    qint64 minShort = 0;
    for (int i : pool)
        if (m_videos[i].durMs < kShortMs && (minShort == 0 || m_videos[i].durMs < minShort))
            minShort = m_videos[i].durMs;

    auto shuffled = [&](const QVector<int> &src, int avoidFirst) {
        QVector<int> b = src;
        for (int i = int(b.size()) - 1; i > 0; --i)
            std::swap(b[i], b[int(rng.bounded(quint32(i + 1)))]);
        if (b.size() > 1 && b[0] == avoidFirst) std::swap(b[0], b[1]);   // no back-to-back repeat
        return b;
    };
    // A show's set-aside episode, if it has one waiting in `deferred`.
    auto deferredOf = [&](int s) -> int {
        for (int k = 0; k < deferred.size(); ++k)
            if (showOf.value(deferred[k]) == s) return k;
        return -1;
    };
    // The next show from the bag (not the one just aired), as its next
    // episode. An episode only counts as aired once aired() is called, so one
    // set aside (deferred) is offered again rather than skipped.
    auto fresh = [&]() -> int {
        const bool moody = anyInMood();
        for (int round = 0; round < 2; ++round) {
            if (bagPos >= bag.size()) {
                QVector<int> tickets;
                for (int s = 0; s < episodes.size(); ++s)
                    for (int e = 0; e < episodes[s].size(); ++e) tickets << s;
                bag = shuffled(tickets, lastShow);
                bagPos = 0;
            }
            for (int j = bagPos; j < bag.size(); ++j) {
                const int s = bag[j];
                if (s == lastShow && !oneShow) continue;
                if (moody && !inMood(s)) continue;
                std::swap(bag[bagPos], bag[j]);
                ++bagPos;
                const int k = deferredOf(s);
                return k >= 0 ? deferred.takeAt(k) : episodes[s][nextEp[s]];
            }
            bagPos = int(bag.size());        // only the last show's tickets left: new bag
        }
        const int s = bag.isEmpty() ? 0 : bag[0];
        return episodes[s][nextEp[s]];
    };
    auto next = [&]() -> int {
        const bool moody = anyInMood();
        for (int k = 0; k < deferred.size(); ++k) {
            const int s = showOf.value(deferred[k]);
            if ((oneShow || s != lastShow) && (!moody || inMood(s))) return deferred.takeAt(k);
        }
        return fresh();
    };
    auto aired = [&](int v) {
        const int s = showOf.value(v);
        nextEp[s] = (posInShow.value(v) + 1) % int(episodes[s].size());
        lastShow = s;
    };
    // No commercials: the videos back to back, from where yesterday's last
    // one ended, carrying on each show's episodes and never repeating the
    // show that ended yesterday. No slots, no bumpers, no blocks: the last
    // video may run past midnight (tomorrow starts when it ends).
    if (in) {
        for (int s = 0; s < episodes.size(); ++s) {
            const QString name = m_videos[episodes[s].first()].show;
            const auto it = in->nextEp.constFind(name);
            if (it != in->nextEp.constEnd())
                nextEp[s] = it.value() % int(episodes[s].size());
            if (name == in->lastShow) lastShow = s;
        }
        qint64 t = std::max(in->end, dayStart);
        int g = 0;
        while (t < dayEnd) {
            fillingAt = t;
            const int v = next();
            aired(v);
            const qint64 dur = m_videos[v].durMs;
            out.append(Airing{ t, t + dur, t + dur, v, g++, false, false });
            t += dur;
        }
        if (endState) {
            endState->end = t;
            endState->lastShow = lastShow >= 0 ? m_videos[episodes[lastShow].first()].show : QString();
            endState->nextEp.clear();
            for (int s = 0; s < episodes.size(); ++s)
                endState->nextEp.insert(m_videos[episodes[s].first()].show, nextEp[s]);
        }
        return out;
    }

    // A program's slot: up to the next half-hour mark, or cable-style its
    // length plus about a quarter for ads, rounded up to 5 minutes.
    const bool cable = m_cableChannels.contains(m_channels[channel].name);
    auto slotFor = [&](qint64 dur) -> qint64 {
        if (cable) {
            const qint64 want = dur + dur / 4;
            return std::max<qint64>(1, (want + kCableStepMs - 1) / kCableStepMs) * kCableStepMs;
        }
        return std::max<qint64>(1, (dur + kHalfHourMs - 1) / kHalfHourMs) * kHalfHourMs;
    };
    auto fits = [&](int v, qint64 remaining) {
        const qint64 d = m_videos[v].durMs;
        return d < kShortMs ? remaining >= kHalfHourMs || d <= remaining
                            : slotFor(d) <= remaining;
    };

    // The next bumper from the shuffle-bag (peek leaves it there).
    auto peekBumper = [&]() -> int {
        if (fillPos >= fillBag.size()) { fillBag = shuffled(fillPool, lastFill); fillPos = 0; }
        return fillBag[fillPos];
    };
    auto takeBumper = [&]() -> int {
        const int b = peekBumper();
        ++fillPos;
        lastFill = b;
        return b;
    };

    // The bumpers (each at most once) that together come closest to `room`
    // without going over, in random order: a 0/1 knapsack over whole
    // seconds. Bumpers are tried in a shuffled order, so which of several
    // equally good sets wins changes from break to break.
    auto bestFit = [&](qint64 room) -> QVector<int> {
        const int secs = int(room / 1000);
        if (secs <= 0) return {};
        const QVector<int> cand = shuffled(fillPool, lastFill);
        QVector<int> via(secs + 1, -1);            // sum → candidate that first reached it
        QVector<char> reach(secs + 1, 0);
        reach[0] = 1;
        for (int c = 0; c < cand.size(); ++c) {
            const int d = int((m_videos[cand[c]].durMs + 999) / 1000);
            if (d <= 0 || d > secs) continue;
            for (int s = secs; s >= d; --s)
                if (!reach[s] && reach[s - d]) { reach[s] = 1; via[s] = c; }
        }
        int best = secs;
        while (best > 0 && !reach[best]) --best;
        QVector<int> picks;
        for (int s = best; s > 0; ) {
            const int c = via[s];
            picks << cand[c];
            s -= int((m_videos[cand[c]].durMs + 999) / 1000);
        }
        return shuffled(picks, lastFill);
    };

    // Fill [from, to) with random bumpers, whole ones only: none is cut off
    // by the next program. Bumpers come from the shuffle-bag (a later one
    // that fits when the next is too long) until the last few minutes; those
    // get the set of bumpers that fills them most exactly (bestFit), short
    // ones bookending long ones. What's left after that (only the seconds no
    // combination of the channel's bumpers can fill) stays blank, shown as a
    // black screen: the previous airing's slot covers it. With no bumpers at
    // all, the whole stretch is blank.
    auto fill = [&](qint64 from, qint64 to, int group, bool block) {
        if (from >= to) return;
        qint64 cur = from;
        for (int guard = 0; !fillPool.isEmpty() && cur < to && guard < 2000; ++guard) {
            if (to - cur <= kExactFillMs) {
                // Each bumper at most once per set; a channel with too few to
                // fill the time goes round again with another set.
                const QVector<int> set = bestFit(to - cur);
                if (set.isEmpty()) break;
                for (int b : set) {
                    const qint64 end = cur + m_videos[b].durMs;
                    out.append(Airing{ cur, end, end, b, group, true, block });
                    cur = end;
                    lastFill = b;
                }
                continue;
            }
            peekBumper();                          // refills the bag if it's used up
            int pick = -1;
            for (int j = fillPos; j < fillBag.size(); ++j)
                if (cur + m_videos[fillBag[j]].durMs <= to) { pick = j; break; }
            int b = -1;
            if (pick >= 0) {
                std::swap(fillBag[fillPos], fillBag[pick]);
                b = takeBumper();
            } else if (fillPos > 0) {
                // Only the long ones are left in this round of the bag: any
                // bumper that fits (at random), the bag left as it is.
                const QVector<int> any = shuffled(fillPool, lastFill);
                for (int c : any)
                    if (cur + m_videos[c].durMs <= to) { b = c; break; }
                if (b >= 0) lastFill = b;
            }
            if (b < 0) break;
            const qint64 end = cur + m_videos[b].durMs;
            out.append(Airing{ cur, end, end, b, group, true, block });
            cur = end;
        }
        if (cur < to && !out.isEmpty()) out.last().slotEnd = to;
    };

    // A long program from t to slotEnd: it plays in full with ad breaks.
    auto placeLong = [&](int v, int g, qint64 t, qint64 slotEnd) {
        const qint64 dur = m_videos[v].durMs;
        // Plays in full; bumpers to the end of its slot. Most of
        // that spare time airs as ad breaks inside the video, like real
        // TV; a short stretch (up to kTailMs, a quarter of it at most)
        // plus whatever the breaks can't hold follows it. The breaks go
        // at the video's break points from ad_breaks.json, else evenly
        // through it: every ~8 min in a half-hour show, ~10 in an hour
        // one, ~13 in a movie. Bumpers are dealt to the breaks one at a
        // time in turn, so the breaks come out about even, none longer
        // than kMaxBreakMs, and only whole ones (none is cut short
        // mid-show). A break point that gets no bumper doesn't stop the
        // show; if none does, all of the spare time goes at the end.
        const qint64 spare = slotEnd - t - dur;
        QVector<qint64> points = m_videos[v].breaksMs;
        if (points.isEmpty()) {
            const qint64 every = dur < 40 * kMinuteMs ? 8 * kMinuteMs
                               : dur < 70 * kMinuteMs ? 10 * kMinuteMs
                                                      : 13 * kMinuteMs;
            // Pieces of about `every` (rounded) → one break between each.
            const qint64 n = std::max<qint64>(1, (dur + every / 2) / every - 1);
            for (qint64 k = 1; k <= n; ++k) points << dur * k / (n + 1);
        }
        QVector<QVector<int>> breaks(points.size());
        QVector<qint64> breakLen(points.size(), 0);
        qint64 budget = spare - std::min(kTailMs, spare / 4);
        for (bool more = !fillPool.isEmpty(); more; ) {
            more = false;
            for (int k = 0; k < points.size(); ++k) {
                const qint64 bd = m_videos[peekBumper()].durMs;
                if (bd > budget) { more = false; break; }
                if (breakLen[k] + bd > kMaxBreakMs) continue;   // this break is full
                breaks[k] << takeBumper();
                breakLen[k] += bd;
                budget -= bd;
                more = true;
            }
        }
        qint64 cur = t, pos = 0;     // pos: how far into the video
        for (int k = 0; k < points.size(); ++k) {
            if (breaks[k].isEmpty()) continue;
            const qint64 part = points[k] - pos;
            out.append(Airing{ cur, cur + part, cur + part, v, g, false, false, pos });
            cur += part;
            pos = points[k];
            for (int b : breaks[k]) {
                const qint64 bd = m_videos[b].durMs;
                out.append(Airing{ cur, cur + bd, cur + bd, b, g, true, false });
                cur += bd;
            }
        }
        out.append(Airing{ cur, cur + dur - pos, cur + dur - pos, v, g, false, false, pos });
        fill(cur + dur - pos, slotEnd, g, false);
    };

    qint64 t = dayStart;
    int group = 0;
    while (t < dayEnd) {
        const qint64 remaining = dayEnd - t;
        fillingAt = t;

        if (cable && remaining <= kCablePlanMs) {
            // Cable-style, the last few hours before midnight are planned
            // as a whole so the last program ends right at midnight, not
            // with a long run of ads: as many programs as fit with the
            // least ads (a tenth of their length), then the time left is
            // shared out between them, 5 minutes at a time, as more ads (up
            // to half a program's length each). That comes out about the
            // usual quarter.
            struct Pick { int v; qint64 slot, hi; };
            QVector<Pick> plan;
            qint64 used = 0;
            auto roundUp = [](qint64 ms) { return (ms + kCableStepMs - 1) / kCableStepMs * kCableStepMs; };
            auto loSlot = [&](qint64 d) { return std::max<qint64>(kCableStepMs, roundUp(d + d / 10)); };
            auto hiSlot = [&](qint64 d) {
                return std::max(loSlot(d), (d + d / 2) / kCableStepMs * kCableStepMs);
            };
            for (;;) {
                const qint64 room = remaining - used;
                fillingAt = t + used;
                int w = next();
                if (loSlot(m_videos[w].durMs) > room) {
                    deferred.append(w);
                    w = -1;
                    for (int tries = 0; tries < pool.size() * 2; ++tries) {
                        const int x = fresh();
                        if (loSlot(m_videos[x].durMs) <= room) { w = x; break; }
                        deferred.append(x);
                    }
                    if (w < 0) break;
                }
                aired(w);
                const qint64 d = m_videos[w].durMs;
                plan << Pick{ w, loSlot(d), hiSlot(d) };
                used += plan.last().slot;
            }
            // Share out what's left, then any odd remainder to the last one.
            qint64 spare = remaining - used;
            for (bool more = true; more && spare >= kCableStepMs; ) {
                more = false;
                for (Pick &p : plan) {
                    if (spare < kCableStepMs) break;
                    if (p.slot + kCableStepMs > p.hi) continue;
                    p.slot += kCableStepMs;
                    spare -= kCableStepMs;
                    more = true;
                }
            }
            if (!plan.isEmpty() && spare > 0 && spare < kCableStepMs) {
                plan.last().slot += spare;
                spare = 0;
            }
            for (const Pick &p : plan) {
                placeLong(p.v, group++, t, t + p.slot);
                t += p.slot;
            }
            if (t < dayEnd) fill(t, dayEnd, group++, false);
            break;
        }

        int v = next();
        if (!fits(v, remaining)) {
            // Near midnight: find something that ends by then, never cut.
            deferred.append(v);
            v = -1;
            for (int tries = 0; tries < pool.size() * 2; ++tries) {
                const int w = fresh();
                if (fits(w, remaining)) { v = w; break; }
                deferred.append(w);
            }
            if (v < 0) { fill(t, dayEnd, group++, false); break; }
        }
        aired(v);
        const int g = group++;
        const qint64 dur = m_videos[v].durMs;

        if (dur < kShortMs) {
            // A 30-minute block of shorts. Keep filling with shorts (set-aside
            // ones first) while one could still fit; long videos wait in
            // `deferred`. Bumpers fill what's left of the half hour.
            const qint64 blockEnd = std::min(t + kHalfHourMs, dayEnd);
            qint64 cur = t;
            const qint64 firstEnd = std::min(cur + dur, blockEnd);
            out.append(Airing{ cur, firstEnd, firstEnd, v, g, false, true });
            cur = firstEnd;
            for (int tries = 0; blockEnd - cur >= minShort && tries < pool.size() * 2; ++tries) {
                int w = -1;
                for (int k = 0; k < deferred.size(); ++k) {
                    const qint64 kd = m_videos[deferred[k]].durMs;
                    if (kd < kShortMs && cur + kd <= blockEnd
                        && (oneShow || showOf.value(deferred[k]) != lastShow)) { w = deferred.takeAt(k); break; }
                }
                if (w < 0) {
                    w = fresh();
                    const qint64 wd = m_videos[w].durMs;
                    if (!(wd < kShortMs && cur + wd <= blockEnd)) { deferred.append(w); continue; }
                }
                const qint64 wd = m_videos[w].durMs;
                out.append(Airing{ cur, cur + wd, cur + wd, w, g, false, true });
                cur += wd;
                aired(w);
            }
            fill(cur, blockEnd, g, true);
            t = blockEnd;
        } else {
            const qint64 slotEnd = t + slotFor(dur);
            placeLong(v, g, t, slotEnd);
            t = slotEnd;
        }
    }
    return out;
}

void TvGuideBackend::reroll(bool noCommercials) {
    QString seed;
    do seed = QString::number(QRandomGenerator::global()->generate());
    while (seed == m_rerollSeed);
    m_rerollSeed = seed;
    QFile f(m_dataRoot + "/tv_guide_reroll.txt");
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(seed.toUtf8());
    m_noAds = noCommercials;
    QFile na(m_dataRoot + "/tv_guide_no_ads.txt");
    if (m_noAds) {
        m_noAdsAnchor = QDate::currentDate();
        if (na.open(QIODevice::WriteOnly | QIODevice::Truncate))
            na.write(m_noAdsAnchor.toString(Qt::ISODate).toUtf8());
    } else {
        m_noAdsAnchor = QDate();
        na.remove();
    }
    qInfo("[TvGuide] re-rolled%s", m_noAds ? " (no commercials)" : "");
    m_days.clear();
    m_chain.clear();
    emit scheduleChanged();
}

static QString dayKey(int channel, const QDate &d) {
    return QString::number(channel) + QLatin1Char('|') + d.toString(Qt::ISODate);
}

// Where a no-commercials day starts: the day it was rolled (or earlier)
// starts fresh at midnight; each later day where the one before it ended.
// Days are worked through from the last one known (once per session; the
// states are kept, they're small).
TvGuideBackend::ChainState TvGuideBackend::chainStateAt(int channel, const QDate &day) {
    ChainState st;
    st.end = day.startOfDay().toMSecsSinceEpoch();
    if (!m_noAdsAnchor.isValid() || day <= m_noAdsAnchor) return st;
    QDate from = day;
    while (from > m_noAdsAnchor && !m_chain.contains(dayKey(channel, from)))
        from = from.addDays(-1);
    if (from > m_noAdsAnchor) st = m_chain.value(dayKey(channel, from));
    else st.end = from.startOfDay().toMSecsSinceEpoch();
    for (QDate x = from; x < day; x = x.addDays(1)) {
        ChainState next;
        buildDay(channel, x.startOfDay().toMSecsSinceEpoch(),
                 x.addDays(1).startOfDay().toMSecsSinceEpoch(), &st, &next);
        st = next;
        m_chain.insert(dayKey(channel, x.addDays(1)), st);
    }
    return st;
}

QVector<TvGuideBackend::Airing> TvGuideBackend::daySchedule(int channel, qint64 atMs) {
    const QDate d = QDateTime::fromMSecsSinceEpoch(atMs).date();
    const QString key = dayKey(channel, d);
    auto it = m_days.constFind(key);
    if (it != m_days.constEnd()) return it.value();
    if (m_days.size() > 32) m_days.clear();
    const qint64 dayStart = d.startOfDay().toMSecsSinceEpoch();
    const qint64 dayEnd   = d.addDays(1).startOfDay().toMSecsSinceEpoch();
    QVector<Airing> day;
    // Days before the re-roll keep their commercials: those schedules end
    // exactly at midnight, so the re-roll day starts clean. (Built without
    // commercials, the day before's last video ran past midnight, on top of
    // the re-roll day's first program.)
    if (m_noAds && d >= m_noAdsAnchor) {
        const ChainState st = chainStateAt(channel, d);
        ChainState next;
        day = buildDay(channel, dayStart, dayEnd, &st, &next);
        m_chain.insert(dayKey(channel, d.addDays(1)), next);
    } else {
        day = buildDay(channel, dayStart, dayEnd);
    }
    m_days.insert(key, day);
    return day;
}

int TvGuideBackend::findAiring(const QVector<Airing> &day, qint64 atMs) const {
    // Last airing starting at or before atMs.
    auto it = std::upper_bound(day.begin(), day.end(), atMs,
                               [](qint64 t, const Airing &a) { return t < a.start; });
    if (it == day.begin()) return -1;
    const int i = int(std::distance(day.begin(), it)) - 1;
    return atMs < day[i].slotEnd ? i : -1;
}

QVariantList TvGuideBackend::channels() const {
    QVariantList list;
    for (int i = 0; i < m_channels.size(); ++i)
        list << QVariantMap{ { "index", i }, { "name", m_channels[i].name } };
    return list;
}

// Range [first, last] of the airings in `day` that share i's group.
static void groupRange(const QVector<TvGuideBackend::Airing> &day, int i, int *first, int *last) {
    int f = i, l = i;
    while (f > 0 && day[f - 1].group == day[i].group) --f;
    while (l + 1 < day.size() && day[l + 1].group == day[i].group) ++l;
    *first = f;
    *last = l;
}

// Guide title / subtitle for the program made of airings [f, l].
void TvGuideBackend::programText(const QVector<Airing> &day, int f, int l,
                                 QString *title, QString *subtitle) const {
    if (day[f].block) {
        QStringList shows;
        for (int k = f; k <= l && shows.size() < 3; ++k) {
            if (day[k].bumper) continue;
            const QString s = showTitle(day[k].video);
            if (!shows.contains(s)) shows << s;
        }
        *title = QStringLiteral("SHORTS BLOCK");
        *subtitle = shows.join(QStringLiteral(", "));
        return;
    }
    for (int k = f; k <= l; ++k) {
        if (day[k].bumper) continue;
        const Video &v = m_videos[day[k].video];
        *title = v.show;
        *subtitle = v.show == v.episode ? QString() : v.episode;
        return;
    }
    *title = QStringLiteral("BREAK");
    subtitle->clear();
}

QVariantMap TvGuideBackend::airingAt(int channel, double atMsD) {
    QVariantMap r;
    r["valid"] = false;
    if (!m_ready || channel < 0 || channel >= m_channels.size()) return r;
    const qint64 at = qint64(atMsD);
    QVector<Airing> day = daySchedule(channel, at);
    int i = findAiring(day, at);
    if (i < 0 && m_noAds) {
        // Just after midnight with no commercials: yesterday's last video
        // may still be on.
        const QDate d = QDateTime::fromMSecsSinceEpoch(at).date().addDays(-1);
        day = daySchedule(channel, d.startOfDay().toMSecsSinceEpoch());
        i = findAiring(day, at);
    }
    if (i < 0) return r;
    const Airing a = day[i];
    const Video &v = m_videos[a.video];
    int f = i, l = i;
    groupRange(day, i, &f, &l);
    QString progTitle, progSub;
    programText(day, f, l, &progTitle, &progSub);

    r["valid"]     = true;
    r["blank"]     = at >= a.playEnd;       // only when the channel has no bumpers
    r["bumper"]    = a.bumper;
    r["file"]      = v.path;
    // What the guide shows: the program, or BREAK while bumpers play.
    r["show"]      = a.bumper ? QStringLiteral("BREAK") : (a.block ? v.show : progTitle);
    r["episode"]   = a.bumper ? QString() : v.episode;
    r["title"]     = a.bumper ? m_channels[channel].name
                              : (v.show == v.episode ? v.episode : v.show + QStringLiteral(": ") + v.episode);
    // This airing (what the player plays)…
    r["start"]     = double(a.start);
    r["playEnd"]   = double(a.playEnd);
    r["slotEnd"]   = double(a.slotEnd);
    // Blank time after this airing, before the next program.
    r["gapMs"]     = double(a.slotEnd - a.playEnd);
    // Positions in the file (the second half of a split program starts
    // mid-file): where to start, and where to stop (mpv --end is absolute).
    r["offsetSec"] = double(at - a.start + a.seek) / 1000.0;
    r["playSec"]   = double(a.playEnd - a.start + a.seek) / 1000.0;
    // …and the whole program it belongs to (what the guide shows).
    r["programTitle"] = progTitle;
    r["programStart"] = double(day[f].start);
    r["programEnd"]   = double(day[l].slotEnd);
    // Where the program's last video stops (before any blank time at the
    // end of its slot): the EDL run ends here.
    r["runEnd"]       = double(day[l].playEnd);

    // The rest of this program as one mpv EDL timeline: what's airing now
    // (from the live offset) plus the bumpers after it (and, for a program
    // split by a mid break, its second half), so they play as one
    // run instead of a new player per bumper. Paths use EDL's %length%
    // escaping, so commas/semicolons in names are safe.
    {
        QStringList segs;
        for (int k = i; k <= l; ++k) {
            const qint64 from = (k == i) ? at : day[k].start;
            const qint64 len  = day[k].playEnd - from;
            if (len <= 0) continue;
            const QString path = m_videos[day[k].video].path;
            // Plain concatenation: QString::arg would also expand any "%N" in
            // the file name itself.
            segs << QLatin1Char('%') + QString::number(path.toUtf8().size()) + QLatin1Char('%')
                    + path + QLatin1Char(',')
                    + QString::number(double(from - day[k].start + day[k].seek) / 1000.0, 'f', 3) + QLatin1Char(',')
                    + QString::number(double(len) / 1000.0, 'f', 3);
        }
        r["edl"] = segs.size() > 1 ? QStringLiteral("edl://") + segs.join(QLatin1Char(';')) : QString();
    }
    // Bumpers with side bars to cut: as timeline ranges for the EDL run, and
    // for this file alone (the one-file-at-a-time fallback).
    {
        QStringList ranges;
        double pos = 0;
        for (int k = i; k <= l; ++k) {
            const qint64 from = (k == i) ? at : day[k].start;
            const double len = double(day[k].playEnd - from) / 1000.0;
            if (len <= 0) continue;
            const QString crop = cropFor(day[k].video);
            if (!crop.isEmpty())
                ranges << QString::number(pos, 'f', 3) + QLatin1Char(':')
                          + QString::number(pos + len, 'f', 3) + QLatin1Char(':') + crop;
            pos += len;
        }
        r["cropArgs"] = cropArgs(ranges);
        const QString own = cropFor(a.video);
        r["cropArgsFile"] = cropArgs(own.isEmpty() ? QStringList()
                                     : QStringList{ QStringLiteral("0:999999:") + own });
    }
    // Any Jellyfin stream in what will play: the player passes the token.
    {
        bool remote = false;
        for (int k = i; k <= l && !remote; ++k)
            remote = m_videos[day[k].video].remote;
        r["remote"] = remote;
        // This airing is a Jellyfin program (not a bumper): the info card's
        // QUALITY button applies to it.
        r["remoteProgram"] = !a.bumper && !v.remoteId.isEmpty();
    }

    // Next program: the first airing of the next group.
    Airing n;
    QString nextTitle, nextSub;
    if (l + 1 < day.size()) {
        n = day[l + 1];
        int nf = l + 1, nl = l + 1;
        groupRange(day, l + 1, &nf, &nl);
        programText(day, nf, nl, &nextTitle, &nextSub);
    } else {
        const QVector<Airing> nextDay = daySchedule(channel, day[l].slotEnd);
        if (!nextDay.isEmpty()) {
            n = nextDay.first();
            int nf = 0, nl = 0;
            groupRange(nextDay, 0, &nf, &nl);
            programText(nextDay, nf, nl, &nextTitle, &nextSub);
        }
    }
    r["nextTitle"] = nextTitle;
    r["nextStart"] = double(n.start);
    return r;
}

QVariantList TvGuideBackend::programs(int channel, double fromMsD, double toMsD) {
    QVariantList out;
    if (!m_ready || channel < 0 || channel >= m_channels.size()) return out;
    const qint64 from = qint64(fromMsD), to = qint64(toMsD);

    // The window can cross midnight: walk each day it touches. One program
    // per group (a video plus its bumpers, or a shorts block).
    QDate d = QDateTime::fromMSecsSinceEpoch(from).date();
    // No commercials: the day before's last video can run past midnight.
    if (m_noAds) d = d.addDays(-1);
    const QDate lastDay = QDateTime::fromMSecsSinceEpoch(to - 1).date();
    for (; d <= lastDay; d = d.addDays(1)) {
        const QVector<Airing> day = daySchedule(channel, d.startOfDay().toMSecsSinceEpoch());
        for (int i = 0; i < day.size(); ++i) {
            int f = i, l = i;
            groupRange(day, i, &f, &l);
            const qint64 s = day[f].start, e = day[l].slotEnd;
            i = l;
            if (e <= from || s >= to) continue;
            QString title, subtitle;
            programText(day, f, l, &title, &subtitle);
            out << QVariantMap{
                { "start", double(s) }, { "end", double(e) },
                { "title", title }, { "subtitle", subtitle }, { "block", day[f].block } };
        }
    }
    return out;
}

// ── Preview frames ───────────────────────────────────────────────────────────

void TvGuideBackend::requestPreview(int channel) {
    const QVariantMap a = airingAt(channel, double(QDateTime::currentMSecsSinceEpoch()));
    if (!a.value("valid").toBool() || a.value("blank").toBool()) {
        emit previewReady(channel, QString());
        return;
    }
    const QString ffmpeg = QStandardPaths::findExecutable("ffmpeg");
    if (ffmpeg.isEmpty()) { emit previewReady(channel, QString()); return; }

    if (m_preview) {             // only the latest request matters
        m_preview->disconnect(this);
        m_preview->kill();
        m_preview->deleteLater();
        m_preview = nullptr;
    }
    // Rotate file names so QML's image cache never shows a stale frame.
    const QString out = QDir::tempPath()
        + QStringLiteral("/240mwii-tvguide-%1.jpg").arg(m_previewSerial++ % 4);
    auto *p = new QProcess(this);
    m_preview = p;
    connect(p, &QProcess::finished, this, [this, p, channel, out](int code, QProcess::ExitStatus st) {
        if (m_preview == p) m_preview = nullptr;
        p->deleteLater();
        const bool ok = st == QProcess::NormalExit && code == 0 && QFileInfo(out).size() > 0;
        emit previewReady(channel, ok ? QUrl::fromLocalFile(out).toString() : QString());
    });
    QTimer::singleShot(15000, p, [p]() { p->kill(); });
    QStringList args = { "-nostdin", "-v", "error",
                         "-ss", QString::number(a.value("offsetSec").toDouble(), 'f', 1) };
    QString file = a.value("file").toString();
    // A Jellyfin transcode would start a whole encode on the server for one
    // frame: grab it from the original file instead.
    for (const Video &v : std::as_const(m_videos))
        if (v.remote && v.path == file && !v.stillPath.isEmpty()) { file = v.stillPath; break; }
    if (file.startsWith(QLatin1String("http"))) {
        const JellyfinAuth auth = jellyfinAuth();
        args << "-headers"
             << QStringLiteral("Authorization: MediaBrowser Token=\"%1\"\r\n").arg(auth.token);
    }
    args << "-i" << file
         << "-frames:v" << "1" << "-vf" << "scale=320:-2" << "-q:v" << "5" << "-y" << out;
    p->start(ffmpeg, args);
}

// ── Jellyfin sources ─────────────────────────────────────────────────────────

// The Jellyfin module's sign-in (its jellyfin_auth.json): server, token, user.
TvGuideBackend::JellyfinAuth TvGuideBackend::jellyfinAuth() const {
    JellyfinAuth a;
    QFile f(m_dataRoot + "/jellyfin_auth.json");
    if (!f.open(QIODevice::ReadOnly)) return a;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    a.server = o["serverUrl"].toString().trimmed();
    while (a.server.endsWith(QLatin1Char('/'))) a.server.chop(1);
    a.token = o["accessToken"].toString();
    a.userId = o["userId"].toString();
    a.deviceId = o["deviceId"].toString();
    if (a.token.isEmpty() || a.userId.isEmpty()) a.server.clear();   // not signed in
    return a;
}

QString TvGuideBackend::jellyfinQuality() const {
    QFile f(m_dataRoot + "/config.json");
    if (!f.open(QIODevice::ReadOnly)) return QStringLiteral("480p");
    const QJsonObject modules = QJsonDocument::fromJson(f.readAll()).object()["modules"].toObject();
    // TV Guide > Jellyfin Quality: 480p / 576p / 720p / 1080p transcode on the
    // server to that size and bitrate (much less to send over Wi-Fi; the CRT
    // shows 480 lines anyway); Original sends the file as it is.
    const QString own = modules[kModuleId].toObject()["stream_quality"].toString().trimmed().toLower();
    if (own == QLatin1String("original")) return QStringLiteral("auto");
    if (own == QLatin1String("480p") || own == QLatin1String("576p") || own == QLatin1String("720p")
        || own == QLatin1String("1080p"))
        return own;
    // Same as Jellyfin: its Video Quality, 480p when never set (as there).
    return modules["com.240mp.jellyfin"].toObject()["video_quality"].toString(QStringLiteral("480p"));
}

QString TvGuideBackend::streamQualityLabel() const {
    const QString q = m_streamQuality.isEmpty() ? jellyfinQuality() : m_streamQuality;
    return q == QLatin1String("auto") ? QStringLiteral("ORIGINAL") : q.toUpper();
}

QString TvGuideBackend::cycleStreamQuality() {
    const QString cur = m_streamQuality.isEmpty() ? jellyfinQuality() : m_streamQuality;
    return setStreamQuality(
        cur == QLatin1String("480p") || cur == QLatin1String("576p") ? QStringLiteral("720p")
        : cur == QLatin1String("720p")  ? QStringLiteral("1080p")
        : cur == QLatin1String("1080p") ? QStringLiteral("auto")
                                        : QStringLiteral("480p"));
}

QString TvGuideBackend::setStreamQuality(const QString &quality) {
    m_streamQuality = quality;
    const JellyfinAuth auth = jellyfinAuth();
    if (!auth.server.isEmpty()) {
        for (Video &v : m_videos)
            if (v.remote && !v.remoteId.isEmpty())
                v.path = jellyfinStreamUrl(auth, v.remoteId, m_streamQuality);
    }
    qInfo("[TvGuide] Jellyfin stream quality: %s", qPrintable(m_streamQuality));
    return streamQualityLabel();
}

QString TvGuideBackend::jellyfinStreamUrl(const JellyfinAuth &auth, const QString &id,
                                          const QString &quality) {
    const QString staticUrl = auth.server + QStringLiteral("/Videos/") + id
                              + QStringLiteral("/stream?static=true");
    // Same caps as the Jellyfin module (JellyfinBackend::videoQuality*).
    int height = 480, bitrate = 4000000;
    if (quality == QLatin1String("auto")) return staticUrl;   // Direct Play
    if (quality == QLatin1String("1080p"))     { height = 1080; bitrate = 10000000; }
    else if (quality == QLatin1String("720p")) { height = 720;  bitrate = 6000000; }
    else if (quality == QLatin1String("576p")) { height = 576;  bitrate = 4500000; }

    // HLS, so mpv can start partway in (joining a program live): the server
    // begins encoding at the segment asked for. The token goes in mpv's
    // Authorization header, not the URL.
    const int audioBitrate = 192000;
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("MediaSourceId"), id);
    q.addQueryItem(QStringLiteral("DeviceId"),
                   auth.deviceId.isEmpty() ? QStringLiteral("240mp-tvguide") : auth.deviceId);
    q.addQueryItem(QStringLiteral("PlaySessionId"),
                   QUuid::createUuid().toString(QUuid::Id128));
    q.addQueryItem(QStringLiteral("VideoCodec"), QStringLiteral("h264"));
    q.addQueryItem(QStringLiteral("AudioCodec"), QStringLiteral("aac"));
    q.addQueryItem(QStringLiteral("MaxHeight"), QString::number(height));
    q.addQueryItem(QStringLiteral("VideoBitrate"), QString::number(bitrate - audioBitrate));
    q.addQueryItem(QStringLiteral("AudioBitrate"), QString::number(audioBitrate));
    q.addQueryItem(QStringLiteral("TranscodingMaxAudioChannels"), QStringLiteral("2"));
    q.addQueryItem(QStringLiteral("SegmentContainer"), QStringLiteral("ts"));
    q.addQueryItem(QStringLiteral("BreakOnNonKeyFrames"), QStringLiteral("true"));
    return auth.server + QStringLiteral("/Videos/") + id + QStringLiteral("/master.m3u8?")
           + q.toString(QUrl::FullyEncoded);
}

QNetworkRequest TvGuideBackend::jellyfinRequest(const JellyfinAuth &auth, const QUrl &url) const {
    QNetworkRequest req(url);
    req.setRawHeader("Accept", "application/json");
    req.setRawHeader("Authorization",
        QStringLiteral("MediaBrowser Client=\"240-MP\", Device=\"%1\", DeviceId=\"%2\", Version=\"%3\", Token=\"%4\"")
            .arg(QSysInfo::machineHostName(),
                 auth.deviceId.isEmpty() ? QStringLiteral("240mp-tvguide") : auth.deviceId,
                 QCoreApplication::applicationVersion(), auth.token).toUtf8());
    req.setTransferTimeout(20000);
    return req;
}

bool TvGuideBackend::jellyfinSignedIn() {
    return !jellyfinAuth().server.isEmpty();
}

QString TvGuideBackend::jellyfinToken() {
    const JellyfinAuth a = jellyfinAuth();
    return a.server.isEmpty() ? QString() : a.token;
}

void TvGuideBackend::loadSources() {
    m_sources.clear();
    m_cableChannels.clear();
    QFile f(m_dataRoot + "/tv_guide_sources.json");
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject rootObj = QJsonDocument::fromJson(f.readAll()).object();
    for (const QJsonValue &v : rootObj["cable"].toArray())
        if (!v.toString().isEmpty()) m_cableChannels.insert(v.toString());
    const QJsonObject channels = rootObj["channels"].toObject();
    for (auto it = channels.begin(); it != channels.end(); ++it) {
        QVector<Source> list;
        for (const QJsonValue &v : it.value().toArray()) {
            const QJsonObject o = v.toObject();
            Source s{ o["id"].toString(), o["name"].toString(), o["type"].toString(),
                      o["bumpers"].toBool() };
            if (!s.id.isEmpty()) list << s;
        }
        if (!list.isEmpty()) m_sources.insert(it.key(), list);
    }
}

void TvGuideBackend::saveSources() const {
    QJsonObject channels;
    for (auto it = m_sources.constBegin(); it != m_sources.constEnd(); ++it) {
        QJsonArray arr;
        for (const Source &s : it.value())
            arr << QJsonObject{ { "id", s.id }, { "name", s.name }, { "type", s.type },
                                { "bumpers", s.bumpers } };
        if (!arr.isEmpty()) channels.insert(it.key(), arr);
    }
    QStringList cable(m_cableChannels.begin(), m_cableChannels.end());
    cable.sort(Qt::CaseInsensitive);
    QFile f(m_dataRoot + "/tv_guide_sources.json");
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(QJsonObject{ { "version", 1 }, { "channels", channels },
                                           { "cable", QJsonArray::fromStringList(cable) } }).toJson());
}

QVariantList TvGuideBackend::channelFolders() {
    loadSources();
    QStringList names;
    const QDir rootDir(resolveRoot());
    if (rootDir.exists())
        names = rootDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name | QDir::IgnoreCase);
    const int folders = int(names.size());
    // As in start(): a channel whose folder is gone isn't listed, unless the
    // whole TV Guide folder is missing.
    QStringList extra;
    if (!rootDir.exists()) {
        for (auto it = m_sources.constBegin(); it != m_sources.constEnd(); ++it)
            extra << it.key();
    }
    extra.sort(Qt::CaseInsensitive);
    names << extra;
    QVariantList out;
    for (int i = 0; i < names.size(); ++i)
        out << QVariantMap{ { "name", names[i] },
                            { "sources", int(m_sources.value(names[i]).size()) },
                            { "cable", m_cableChannels.contains(names[i]) },
                            { "folder", i < folders } };
    return out;
}

QVariantList TvGuideBackend::sourcesFor(const QString &channel) {
    loadSources();
    QVariantList out;
    for (const Source &s : m_sources.value(channel))
        out << QVariantMap{ { "id", s.id }, { "name", s.name }, { "type", s.type },
                            { "bumpers", s.bumpers } };
    return out;
}

void TvGuideBackend::addSource(const QString &channel, const QString &id,
                               const QString &name, const QString &type, bool bumpers) {
    if (channel.isEmpty() || id.isEmpty()) return;
    loadSources();
    QVector<Source> &list = m_sources[channel];
    for (const Source &s : list)
        if (s.id == id && s.bumpers == bumpers) return;   // already there
    list << Source{ id, name, type, bumpers };
    saveSources();
    m_ready = false;                               // rescanned next time the guide opens
    emit sourcesChanged();
}

void TvGuideBackend::removeSource(const QString &channel, int index) {
    loadSources();
    auto it = m_sources.find(channel);
    if (it == m_sources.end() || index < 0 || index >= it.value().size()) return;
    it.value().removeAt(index);
    if (it.value().isEmpty()) m_sources.erase(it);
    saveSources();
    m_ready = false;
    emit sourcesChanged();
}

QString TvGuideBackend::channelStyle(const QString &channel) {
    loadSources();
    return m_cableChannels.contains(channel) ? QStringLiteral("cable") : QStringLiteral("grid");
}

void TvGuideBackend::setChannelStyle(const QString &channel, const QString &style) {
    if (channel.isEmpty()) return;
    loadSources();
    const bool cable = style == QLatin1String("cable");
    if (cable == m_cableChannels.contains(channel)) return;
    if (cable) m_cableChannels.insert(channel);
    else m_cableChannels.remove(channel);
    saveSources();
    m_days.clear();                                // new slots from now on
    m_chain.clear();
    m_ready = false;                               // rescanned next time the guide opens
}

// One level of the Jellyfin library, for the sources picker.
void TvGuideBackend::jellyfinBrowse(const QString &parentId, const QString &parentType) {
    const JellyfinAuth auth = jellyfinAuth();
    if (auth.server.isEmpty()) {
        emit jellyfinBrowseFailed(parentId, QStringLiteral("JELLYFIN IS NOT SIGNED IN\n\nSIGN IN FROM THE JELLYFIN MODULE FIRST"));
        return;
    }
    QUrl url;
    QUrlQuery q;
    if (parentId.isEmpty()) {
        url = QUrl(auth.server + "/Users/" + auth.userId + "/Views");
    } else if (parentType == QLatin1String("Playlist")) {
        url = QUrl(auth.server + "/Playlists/" + parentId + "/Items");
        q.addQueryItem("userId", auth.userId);
        q.addQueryItem("Limit", "500");
    } else {
        url = QUrl(auth.server + "/Users/" + auth.userId + "/Items");
        q.addQueryItem("ParentId", parentId);
        q.addQueryItem("SortBy", "SortName");
        q.addQueryItem("SortOrder", "Ascending");
        q.addQueryItem("Fields", "ChildCount");
        q.addQueryItem("Limit", "500");
    }
    q.addQueryItem("EnableImages", "false");
    q.addQueryItem("EnableUserData", "false");
    url.setQuery(q);

    QNetworkReply *reply = m_nam->get(jellyfinRequest(auth, url));
    connect(reply, &QNetworkReply::finished, this, [this, reply, parentId]() {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError) {
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            qWarning("[TvGuide] Jellyfin browse %s failed: HTTP %d, %s",
                     qPrintable(reply->url().toString(QUrl::RemoveQuery)), status,
                     qPrintable(reply->errorString()));
            emit jellyfinBrowseFailed(parentId, QStringLiteral("COULD NOT REACH JELLYFIN")
                                                + (status ? QStringLiteral(" (HTTP %1)").arg(status) : QString())
                                                + QStringLiteral("\n\n") + reply->errorString().toUpper());
            return;
        }
        QVariantList items;
        const QJsonArray arr = QJsonDocument::fromJson(reply->readAll()).object()["Items"].toArray();
        for (const QJsonValue &v : arr) {
            const QJsonObject o = v.toObject();
            const QString type = o["Type"].toString();
            QString info;
            if (type == QLatin1String("Episode")) {
                info = o["SeriesName"].toString();
            } else if (o["IsFolder"].toBool() && o.contains("ChildCount")) {
                info = QString::number(o["ChildCount"].toInt()) + QStringLiteral(" ITEMS");
            } else if (o.contains("ProductionYear")) {
                info = QString::number(o["ProductionYear"].toInt());
            }
            items << QVariantMap{ { "id", o["Id"].toString() },
                                  { "name", o["Name"].toString() },
                                  { "type", type },
                                  { "isFolder", o["IsFolder"].toBool() },
                                  { "info", info } };
        }
        emit jellyfinBrowseReady(parentId, items);
    });
}

// Jellyfin item list → [{ id, show, episode, durMs, path }] (playable videos only).
QJsonArray TvGuideBackend::parseRemoteItems(const QByteArray &body) {
    static const QStringList kVideoTypes = { "Episode", "Movie", "Video", "MusicVideo" };
    QJsonArray out;
    const QJsonArray arr = QJsonDocument::fromJson(body).object()["Items"].toArray();
    for (const QJsonValue &v : arr) {
        const QJsonObject o = v.toObject();
        const QString type = o["Type"].toString();
        const double ticks = o["RunTimeTicks"].toDouble();
        if (!kVideoTypes.contains(type) || ticks <= 0
            || o["LocationType"].toString() == QLatin1String("Virtual"))
            continue;
        const QString name = o["Name"].toString();
        QString show = name, episode = name;
        if (type == QLatin1String("Episode") && !o["SeriesName"].toString().isEmpty()) {
            show = o["SeriesName"].toString();
            if (o.contains("ParentIndexNumber") && o.contains("IndexNumber"))
                episode = QStringLiteral("S%1E%2 %3")
                              .arg(o["ParentIndexNumber"].toInt(), 2, 10, QLatin1Char('0'))
                              .arg(o["IndexNumber"].toInt(), 2, 10, QLatin1Char('0'))
                              .arg(name);
        }
        out << QJsonObject{ { "id", o["Id"].toString() }, { "show", show },
                            { "episode", episode }, { "durMs", ticks / 10000.0 },
                            { "path", o["Path"].toString() } };
    }
    return out;
}

// Fetch every source's videos (all levels below it) for this scan.
void TvGuideBackend::startRemote() {
    m_remotePending = 0;
    m_remoteDown.clear();
    if (!m_remoteLoaded) { loadRemoteCache(); m_remoteLoaded = true; }
    if (m_sources.isEmpty()) return;
    const JellyfinAuth auth = jellyfinAuth();
    if (auth.server.isEmpty()) return;

    QHash<QString, QString> wanted;                // id → type
    for (const QVector<Source> &list : std::as_const(m_sources))
        for (const Source &s : list) wanted.insert(s.id, s.type);

    // Asked fresh every time the guide opens: a source the server doesn't
    // return (server off, network down) keeps the list it gave last time, so
    // the schedule doesn't change (Re-roll is there for a new one).
    for (auto it = wanted.constBegin(); it != wanted.constEnd(); ++it)
        m_remoteDown.insert(it.key());             // until its reply arrives

    for (auto it = wanted.constBegin(); it != wanted.constEnd(); ++it) {
        const QString id = it.key();
        QUrl url;
        QUrlQuery q;
        static const QStringList kSingleTypes = { "Episode", "Movie", "Video", "MusicVideo" };
        if (it.value() == QLatin1String("Playlist")) {
            url = QUrl(auth.server + "/Playlists/" + id + "/Items");
            q.addQueryItem("userId", auth.userId);
        } else if (kSingleTypes.contains(it.value())) {
            // A single episode / movie added on its own: just that item.
            url = QUrl(auth.server + "/Users/" + auth.userId + "/Items");
            q.addQueryItem("Ids", id);
        } else {
            url = QUrl(auth.server + "/Users/" + auth.userId + "/Items");
            q.addQueryItem("ParentId", id);
            q.addQueryItem("Recursive", "true");
            q.addQueryItem("IncludeItemTypes", "Episode,Movie,Video,MusicVideo");
            q.addQueryItem("IsMissing", "false");
            // Episodes in airing order (season, then episode); others by name.
            q.addQueryItem("SortBy", "SeriesSortName,ParentIndexNumber,IndexNumber,SortName");
        }
        q.addQueryItem("Fields", "Path");          // matched against ad_breaks.json
        q.addQueryItem("EnableImages", "false");
        q.addQueryItem("EnableUserData", "false");
        url.setQuery(q);

        ++m_remotePending;
        QNetworkRequest req = jellyfinRequest(auth, url);
        req.setTransferTimeout(6000);              // don't hold the guide up for long
        QNetworkReply *reply = m_nam->get(req);
        connect(reply, &QNetworkReply::finished, this, [this, reply, id]() {
            reply->deleteLater();
            if (reply->error() == QNetworkReply::NoError) {
                m_remoteItems.insert(id, parseRemoteItems(reply->readAll()));
                m_remoteDown.remove(id);
                saveRemoteCache();
            } else {
                qWarning("[TvGuide] Jellyfin source %s: HTTP %d, %s (using its saved list)",
                         qPrintable(id),
                         reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt(),
                         qPrintable(reply->errorString()));
            }
            --m_remotePending;
            maybeFinish();
        });
    }
}

// Each source's last item list, so a server that's down doesn't change the
// schedule: { "<source id>": [{ id, show, episode, durMs }] }
void TvGuideBackend::loadRemoteCache() {
    QFile f(m_dataRoot + "/tv_guide_remote.json");
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = o.begin(); it != o.end(); ++it)
        if (!m_remoteItems.contains(it.key()))
            m_remoteItems.insert(it.key(), it.value().toArray());
}

void TvGuideBackend::saveRemoteCache() const {
    // Only sources still in use, so removed ones don't pile up.
    QSet<QString> used;
    for (const QVector<Source> &list : m_sources)
        for (const Source &s : list) used.insert(s.id);
    QJsonObject o;
    for (auto it = m_remoteItems.begin(); it != m_remoteItems.end(); ++it)
        if (used.contains(it.key())) o.insert(it.key(), it.value());
    QFile f(m_dataRoot + "/tv_guide_remote.json");
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(o).toJson(QJsonDocument::Compact));
}

// ── Side bars on bumpers ─────────────────────────────────────────────────────
// A 4:3 commercial saved in a widescreen file has black bars left and right;
// on a 4:3 screen it then shows as a small box. After each scan, local bumpers
// not checked yet go through ffmpeg's cropdetect one at a time (first 20 s,
// lowest priority, so the guide and playback aren't held up); the bars found
// are cut off when the bumper plays. Results: tv_guide_crops.json, by path,
// size and date, so each file is only checked once.
void TvGuideBackend::loadCrops() {
    m_crops.clear();
    QFile f(m_dataRoot + "/tv_guide_crops.json");
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject files = QJsonDocument::fromJson(f.readAll()).object()["files"].toObject();
    for (auto it = files.begin(); it != files.end(); ++it) {
        const QJsonObject e = it.value().toObject();
        CropEntry c;
        c.size  = qint64(e["s"].toDouble());
        c.mtime = qint64(e["m"].toDouble());
        c.crop  = e["c"].toString();
        m_crops.insert(it.key(), c);
    }
}

void TvGuideBackend::saveCrops() const {
    QJsonObject files;
    for (auto it = m_crops.begin(); it != m_crops.end(); ++it)
        files.insert(it.key(), QJsonObject{ { "s", double(it.value().size) },
                                            { "m", double(it.value().mtime) },
                                            { "c", it.value().crop } });
    QFile f(m_dataRoot + "/tv_guide_crops.json");
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(QJsonObject{ { "version", 1 }, { "files", files } }).toJson(QJsonDocument::Compact));
}

void TvGuideBackend::startCropScan() {
    if (!m_cropsLoaded) { loadCrops(); m_cropsLoaded = true; }
    m_cropQueue.clear();
    for (const Channel &ch : std::as_const(m_channels)) {
        for (int b : ch.bumpers) {
            const Video &v = m_videos[b];
            if (v.remote) continue;                    // Jellyfin bumpers aren't checked
            const QFileInfo fi(v.path);
            const auto c = m_crops.constFind(v.path);
            if (c != m_crops.constEnd() && c->size == fi.size()
                && c->mtime == fi.lastModified().toSecsSinceEpoch())
                continue;
            if (!m_cropQueue.contains(v.path)) m_cropQueue << v.path;
        }
    }
    if (!m_cropProc) cropNext();
}

void TvGuideBackend::cropNext() {
    if (m_cropQueue.isEmpty()) return;
    const QString path = m_cropQueue.takeFirst();
    auto *p = new QProcess(this);
    m_cropProc = p;
    p->setProcessChannelMode(QProcess::MergedChannels);
    auto done = [this, p, path]() {
        if (p->property("handled").toBool()) return;
        p->setProperty("handled", true);
        const QFileInfo fi(path);
        CropEntry c;
        c.size  = fi.size();
        c.mtime = fi.lastModified().toSecsSinceEpoch();
        c.crop  = parseCrop(QString::fromUtf8(p->readAll()));   // "" when unreadable too
        m_crops.insert(path, c);
        saveCrops();
        if (!c.crop.isEmpty())
            qInfo("[TvGuide] side bars on %s: cut to %s", qPrintable(fi.fileName()), qPrintable(c.crop));
        p->deleteLater();
        if (m_cropProc == p) m_cropProc = nullptr;
        cropNext();
    };
    connect(p, &QProcess::finished, this, done);
    connect(p, &QProcess::errorOccurred, this, [done](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) done();
    });
    QTimer::singleShot(90000, p, [p]() { p->kill(); });
    QStringList args{ "-hide_banner", "-nostdin", "-t", "20", "-i", path,
                      "-an", "-sn", "-dn", "-vf", "cropdetect=limit=24:round=2:reset=0",
                      "-f", "null", "-" };
    if (!QStandardPaths::findExecutable("nice").isEmpty()) {
        args.prepend(QStringLiteral("ffmpeg"));
        args.prepend(QStringLiteral("19"));
        args.prepend(QStringLiteral("-n"));
        p->start(QStringLiteral("nice"), args);
    } else {
        p->start(QStringLiteral("ffmpeg"), args);
    }
}

// cropdetect with reset=0 grows one box around everything that isn't black
// over the whole run, so fades and dark scenes don't count. Only bars on the
// sides of a full-height 4:3 picture are cut (the picture keeps its full
// height); anything else is left alone.
QString TvGuideBackend::parseCrop(const QString &log) {
    static const QRegularExpression streamRe(
        QStringLiteral(R"(Stream #\d+:\d+.*?: Video: .*?\s(\d{2,5})x(\d{2,5})[\s,](?:\[SAR (\d+):(\d+))?)"));
    static const QRegularExpression cropRe(QStringLiteral(R"(crop=(\d+):(\d+):(\d+):(\d+))"));
    const QRegularExpressionMatch sm = streamRe.match(log);
    if (!sm.hasMatch()) return QString();
    const int W = sm.captured(1).toInt(), H = sm.captured(2).toInt();
    double sar = 1.0;
    if (!sm.captured(3).isEmpty() && sm.captured(4).toInt() > 0)
        sar = sm.captured(3).toDouble() / sm.captured(4).toDouble();
    if (sar <= 0) sar = 1.0;
    QRegularExpressionMatch last;
    for (auto it = cropRe.globalMatch(log); it.hasNext(); ) last = it.next();
    if (!last.hasMatch() || W <= 0 || H <= 0) return QString();
    const int w = last.captured(1).toInt(), h = last.captured(2).toInt();
    const int x = last.captured(3).toInt();
    if (w <= W / 3 || w > W * 9 / 10) return QString();   // no side bars (or nearly all black)
    if (h < H * 9 / 10) return QString();                 // bars top and bottom too: leave it
    const double aspect = w * sar / H;
    if (aspect < 1.15 || aspect > 1.5) return QString();  // not a 4:3 picture
    return QStringLiteral("%1x%2+%3+0").arg(w).arg(H).arg(x);
}

QString TvGuideBackend::cropFor(int video) const {
    if (video < 0 || video >= m_videos.size()) return QString();
    const Video &v = m_videos[video];
    if (v.remote) return QString();
    const auto c = m_crops.constFind(v.path);
    return c == m_crops.constEnd() ? QString() : c->crop;
}

// mpv args that load the crop script with "from:to:WxH+X+Y;…" (seconds on
// the player's timeline); none when nothing needs cutting.
QStringList TvGuideBackend::cropArgs(const QStringList &ranges) const {
    if (ranges.isEmpty()) return {};
    return { QStringLiteral("--script=") + m_appRoot + QStringLiteral("/scripts/mpv-tvguide-crop.lua"),
             QStringLiteral("--script-opts-append=tvcrop=") + ranges.join(QLatin1Char(';')) };
}

// ── Guide music ──────────────────────────────────────────────────────────────
static const QStringList kAudioExts = {
    "mp3", "wav", "flac", "m4a", "ogg", "opus", "aac", "wma", "m3u", "m3u8"
};

// A toggle from the TV Guide's settings ("ON"/"OFF", or a bool).
// Volume Leveling: evens out the jumps between shows, commercials and
// bumpers, which come from all over and were mixed to different levels.
// dynaudnorm raises quiet passages and lowers loud ones gradually (250 ms
// frames, smoothed over 11 of them, about 2.75 s; it looks that far ahead,
// so a loud commercial is turned down as it starts), at most 8x gain so
// near-silence isn't pumped up into hiss. A limiter after it catches the
// odd sharp peak. Appended (--af-append) so a user's own --af in mpv.conf
// still applies.
QStringList TvGuideBackend::volumeLevelingArgs() const {
    if (!moduleToggle("volume_leveling", true)) return {};
    return {
        QStringLiteral("--af-append=lavfi=[dynaudnorm=f=250:g=11:p=0.9:m=8]"),
        QStringLiteral("--af-append=lavfi=[alimiter=limit=0.9:level=0]"),
    };
}

// mpv waits for 5 s of video before carrying on after a stall (default 1 s,
// which on a weak link gives a stutter of short stops), and gives a slow
// server 30 s before giving up.
QStringList TvGuideBackend::streamArgs() const {
    return {
        QStringLiteral("--cache=yes"),
        QStringLiteral("--cache-pause-wait=5"),
        QStringLiteral("--network-timeout=30"),
    };
}

bool TvGuideBackend::moduleToggle(const char *key, bool def) const {
    QFile f(m_dataRoot + "/config.json");
    if (!f.open(QIODevice::ReadOnly)) return def;
    const QJsonValue v = QJsonDocument::fromJson(f.readAll()).object()["modules"].toObject()
                             [kModuleId].toObject()[QLatin1String(key)];
    if (v.isBool()) return v.toBool();
    if (v.isString()) {
        const QString s = v.toString().trimmed().toLower();
        if (s == QLatin1String("on") || s == QLatin1String("true")) return true;
        if (s == QLatin1String("off") || s == QLatin1String("false")) return false;
    }
    return def;
}

QString TvGuideBackend::musicRoot() const {
    QFile f(m_dataRoot + "/config.json");
    if (f.open(QIODevice::ReadOnly)) {
        const QString own = QJsonDocument::fromJson(f.readAll()).object()["modules"].toObject()
                                [kModuleId].toObject()["music_directory"].toString();
        if (!own.isEmpty()) return own;
    }
    return QStringLiteral("/mnt/ssd/tvguidemusic");
}

void TvGuideBackend::startMusic() {
    stopMusic();
    if (!moduleToggle("guide_music", true)) return;

    const QString root = musicRoot();
    QStringList files, links;
    QDirIterator it(root, QDir::Files, QDirIterator::Subdirectories);
    while (it.hasNext()) {
        const QString p = it.next();
        const QFileInfo fi(p);
        if (fi.fileName().startsWith(QLatin1Char('.'))) continue;
        const QString ext = fi.suffix().toLower();
        if (kAudioExts.contains(ext)) {
            files << p;
        } else if (ext == QLatin1String("txt")) {
            // One link per line; anything else (notes, # comments) is ignored.
            QFile t(p);
            if (!t.open(QIODevice::ReadOnly | QIODevice::Text)) continue;
            for (const QString &line : QString::fromUtf8(t.readAll()).split(QLatin1Char('\n'))) {
                const QString l = line.trimmed();
                if (l.startsWith(QLatin1String("http://")) || l.startsWith(QLatin1String("https://")))
                    links << l;
            }
        }
    }
    std::sort(files.begin(), files.end(), [](const QString &a, const QString &b) {
        return QString::compare(a, b, Qt::CaseInsensitive) < 0;
    });
    if (files.isEmpty() && links.isEmpty()) {
        qInfo("[TvGuide] no guide music in %s", qPrintable(root));
        return;
    }
    if (links.isEmpty() || links == m_ytLinks) {
        playMusic(files, links.isEmpty() ? QStringList() : m_ytTracks);
        return;
    }

    // List the songs behind the links once per session (a few seconds), so a
    // shuffle mixes songs rather than whole playlists. Local files start
    // meanwhile only if there are no links: switching players mid-song would
    // sound broken.
    const QString ytdlp = ytdlp::locate(m_dataRoot);
    if (ytdlp.isEmpty()) {
        qWarning("[TvGuide] yt-dlp not found: YouTube guide music skipped");
        playMusic(files, {});
        return;
    }
    const int serial = m_musicSerial;
    auto *p = new QProcess(this);
    m_musicList = p;
    connect(p, &QProcess::finished, this, [this, p, serial, files, links]() {
        p->deleteLater();
        if (m_musicList == p) m_musicList = nullptr;
        QStringList tracks;
        for (const QString &line : QString::fromUtf8(p->readAllStandardOutput()).split(QLatin1Char('\n'))) {
            const QString id = line.trimmed();
            if (!id.isEmpty() && id != QLatin1String("NA"))
                tracks << QStringLiteral("https://www.youtube.com/watch?v=") + id;
        }
        if (tracks.isEmpty()) {
            qWarning("[TvGuide] couldn't list the YouTube guide music links");
            tracks = links;                    // let mpv try the links as they are
        } else {
            m_ytLinks = links;
            m_ytTracks = tracks;
        }
        if (serial == m_musicSerial) playMusic(files, tracks);   // guide still open
    });
    QTimer::singleShot(60000, p, [p]() { p->kill(); });
    QStringList args{ "--flat-playlist", "--ignore-errors", "--no-warnings", "--print", "%(id)s" };
    args << links;
    p->start(ytdlp, args);
}

void TvGuideBackend::playMusic(const QStringList &files, const QStringList &youtube) {
    QStringList entries = files + youtube;
    if (entries.isEmpty()) return;
    const QString bin = mpvbin::locate();
    if (bin.isEmpty()) {
        qWarning("[TvGuide] mpv not found: no guide music");
        return;
    }
    // Shuffled here (fresh every time the guide opens) rather than by mpv, so
    // songs from different playlists mix.
    if (moduleToggle("music_shuffle", true)) {
        QRandomGenerator *rng = QRandomGenerator::global();
        for (int i = int(entries.size()) - 1; i > 0; --i)
            std::swap(entries[i], entries[int(rng->bounded(quint32(i + 1)))]);
    }
    QStringList args{ "--no-video", "--loop-playlist=inf", "--no-terminal", "--really-quiet",
                      "--prefetch-playlist=yes", "--ytdl-format=bestaudio/best",
                      // Measures loudness for the STARFIELD screen saver
                      // (af-metadata/ssviz); doesn't change the sound.
                      "--af-append=@ssviz:lavfi=[astats=metadata=1:reset=1]" };
    args << QStringLiteral("--volume=") + QString::number(musicVolume());
    // IPC for volume / skip while it plays.
    const QString sock = QDir::tempPath() + QStringLiteral("/240mp-guide-music.sock");
    args << QStringLiteral("--input-ipc-server=") + sock;
    const QString ytdlp = youtube.isEmpty() ? QString() : ytdlp::locate(m_dataRoot);
    if (!ytdlp.isEmpty() && !ytdlp.contains(QLatin1Char(',')))
        args << QStringLiteral("--script-opts=ytdl_hook-ytdl_path=") + ytdlp;
    args << QStringLiteral("--");            // entries never read as options
    args << entries;
    m_music = new QProcess(this);
    m_music->start(bin, args);
    connectMusicIpc(m_musicSerial, 0);
    qInfo("[TvGuide] guide music: %lld file(s), %lld YouTube song(s)",
          static_cast<long long>(files.size()), static_cast<long long>(youtube.size()));
}

void TvGuideBackend::stopMusic() {
    ++m_musicSerial;
    m_musicIpcBuf.clear();
    setMusicLevel(0);
    if (m_musicIpc) {
        m_musicIpc->disconnect(this);
        m_musicIpc->abort();
        m_musicIpc->deleteLater();
        m_musicIpc = nullptr;
    }
    if (m_musicList) {
        m_musicList->disconnect(this);
        m_musicList->kill();
        m_musicList->deleteLater();
        m_musicList = nullptr;
    }
    if (!m_music) return;
    if (m_music->state() != QProcess::NotRunning) {
        m_music->terminate();
        if (!m_music->waitForFinished(1000)) {
            m_music->kill();
            m_music->waitForFinished(500);
        }
    }
    m_music->deleteLater();
    m_music = nullptr;
}

// Guide music volume: its own, saved in tv_guide_music_volume.txt. Until it's
// first changed, the TV Guide player's saved volume (else 100).
int TvGuideBackend::musicVolume() {
    if (m_musicVolume >= 0) return m_musicVolume;
    m_musicVolume = 100;
    QFile own(m_dataRoot + "/tv_guide_music_volume.txt");
    bool ok = false;
    if (own.open(QIODevice::ReadOnly)) {
        const int v = QString::fromUtf8(own.readAll()).trimmed().toInt(&ok);
        if (ok) m_musicVolume = std::clamp(v, 0, 100);
    }
    if (!ok) {
        QFile f(m_dataRoot + "/config.json");
        if (f.open(QIODevice::ReadOnly)) {
            const QJsonValue v = QJsonDocument::fromJson(f.readAll()).object()["app"].toObject()["player_volume"];
            const int pv = v.isString() ? v.toString().toInt(&ok) : v.toInt(-1);
            if ((v.isString() ? ok : pv >= 0)) m_musicVolume = std::clamp(pv, 0, 100);
        }
    }
    return m_musicVolume;
}

void TvGuideBackend::setMusicLevel(double level) {
    if (qFuzzyCompare(level + 1.0, m_musicLevel + 1.0)) return;
    m_musicLevel = level;
    emit musicLevelChanged();
}

static constexpr int kLevelRequestId = 7701;

void TvGuideBackend::setMusicLevelWanted(bool wanted) {
    m_levelWanted = wanted;
    if (!m_levelTimer) {
        m_levelTimer = new QTimer(this);
        m_levelTimer->setInterval(70);
        connect(m_levelTimer, &QTimer::timeout, this, [this]() {
            if (!m_musicIpc || m_musicIpc->state() != QLocalSocket::ConnectedState) {
                setMusicLevel(0);
                return;
            }
            m_musicIpc->write(QJsonDocument(QJsonObject{
                { "command", QJsonArray{ "get_property", "af-metadata/ssviz" } },
                { "request_id", kLevelRequestId } }).toJson(QJsonDocument::Compact) + '\n');
            m_musicIpc->flush();
        });
    }
    if (wanted) {
        m_levelTimer->start();
    } else {
        m_levelTimer->stop();
        setMusicLevel(0);
    }
}

// mpv's replies, one JSON object per line. The level reply's data is the
// filter's metadata, e.g. { "lavfi.astats.Overall.RMS_level": "-23.5" } (dB,
// "-inf" in silence).
void TvGuideBackend::readMusicIpc() {
    if (!m_musicIpc) return;
    m_musicIpcBuf += m_musicIpc->readAll();
    if (m_musicIpcBuf.size() > 65536) m_musicIpcBuf.clear();   // never a reply that big
    for (int nl; (nl = int(m_musicIpcBuf.indexOf('\n'))) >= 0; ) {
        const QByteArray line = m_musicIpcBuf.left(nl);
        m_musicIpcBuf.remove(0, nl + 1);
        if (!m_levelWanted || !line.contains("request_id")) continue;
        const QJsonObject o = QJsonDocument::fromJson(line).object();
        if (o.value("request_id").toInt() != kLevelRequestId) continue;
        bool ok = false;
        const double db = o.value("data").toObject()
                              .value("lavfi.astats.Overall.RMS_level").toString().toDouble(&ok);
        setMusicLevel(ok ? std::clamp(std::pow(10.0, db / 20.0), 0.0, 1.0) : 0.0);
    }
}

int TvGuideBackend::musicVolumeStep(int delta) {
    m_musicVolume = std::clamp(musicVolume() + delta, 0, 100);
    QFile f(m_dataRoot + "/tv_guide_music_volume.txt");
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QByteArray::number(m_musicVolume));
    musicCommand(QJsonArray{ "set_property", "volume", m_musicVolume });
    return m_musicVolume;
}

void TvGuideBackend::musicSkip(int direction) {
    musicCommand(QJsonArray{ direction < 0 ? "playlist-prev" : "playlist-next", "force" });
}

void TvGuideBackend::musicCommand(const QJsonArray &command) {
    if (!m_musicIpc || m_musicIpc->state() != QLocalSocket::ConnectedState) return;
    m_musicIpc->write(QJsonDocument(QJsonObject{ { "command", command } }).toJson(QJsonDocument::Compact) + '\n');
    m_musicIpc->flush();
}

// mpv makes its socket a moment after it starts: try for a few seconds.
void TvGuideBackend::connectMusicIpc(int serial, int attempt) {
    if (serial != m_musicSerial || !m_music || m_music->state() == QProcess::NotRunning) return;
    if (!m_musicIpc) {
        m_musicIpc = new QLocalSocket(this);
        // Replies: only the music level is read; the rest are dropped.
        connect(m_musicIpc, &QLocalSocket::readyRead, this, &TvGuideBackend::readMusicIpc);
    }
    if (m_musicIpc->state() == QLocalSocket::ConnectedState) return;
    m_musicIpc->abort();
    m_musicIpc->connectToServer(QDir::tempPath() + QStringLiteral("/240mp-guide-music.sock"));
    if (m_musicIpc->waitForConnected(50)) return;
    if (attempt < 40)
        QTimer::singleShot(150, this, [this, serial, attempt]() { connectMusicIpc(serial, attempt + 1); });
}
