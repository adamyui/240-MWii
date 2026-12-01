#include "TvGuideBackend.h"

#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>

#include <algorithm>

static const char *kModuleId = "com.240mp.tv_guide";
static const QStringList kVideoExts = {
    "mp4", "mkv", "avi", "mov", "m4v", "webm", "wmv", "flv", "mpg", "mpeg",
    "ts", "m2ts", "vob"
};

TvGuideBackend::TvGuideBackend(const QString &appRoot, const QString &dataRoot, QObject *parent)
    : QObject(parent), m_appRoot(appRoot), m_dataRoot(dataRoot)
{
}

TvGuideBackend::~TvGuideBackend() {
    if (m_preview) m_preview->kill();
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

    const QDir rootDir(m_root);
    if (!rootDir.exists()) {
        m_ready = false;
        emit readyChanged();
        emit errorOccurred(QStringLiteral("NO TV GUIDE FOLDER FOUND\n\nCREATE ONE FOLDER PER CHANNEL IN:\n") + m_root);
        return;
    }
    if (QStandardPaths::findExecutable("ffprobe").isEmpty()) {
        m_ready = false;
        emit readyChanged();
        emit errorOccurred(QStringLiteral("FFMPEG IS NOT INSTALLED\n\nRUN: SUDO APT INSTALL FFMPEG"));
        return;
    }

    m_videos.clear();
    m_channels.clear();
    m_days.clear();
    m_probeQueue.clear();
    loadCache();

    const QStringList channelDirs = rootDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot,
                                                      QDir::Name | QDir::IgnoreCase);
    for (const QString &chName : channelDirs) {
        const QString chPath = rootDir.absoluteFilePath(chName);
        QStringList files;
        QDirIterator it(chPath, QDir::Files, QDirIterator::Subdirectories);
        while (it.hasNext()) {
            const QString p = it.next();
            const QFileInfo fi(p);
            if (fi.fileName().startsWith(QLatin1Char('.'))) continue;
            if (kVideoExts.contains(fi.suffix().toLower())) files << p;
        }
        std::sort(files.begin(), files.end(), [](const QString &a, const QString &b) {
            return QString::compare(a, b, Qt::CaseInsensitive) < 0;
        });

        Channel ch;
        ch.name = chName;
        const QDir chDir(chPath);
        for (const QString &p : files) {
            const QFileInfo fi(p);
            Video v;
            v.path = p;
            const QStringList parts = chDir.relativeFilePath(p).split(QLatin1Char('/'));
            v.episode = cleanName(fi.fileName());
            v.show = parts.size() > 1 ? parts.first() : v.episode;

            const qint64 size  = fi.size();
            const qint64 mtime = fi.lastModified().toSecsSinceEpoch();
            const auto c = m_cache.constFind(p);
            if (c != m_cache.constEnd() && c->size == size && c->mtime == mtime)
                v.durMs = c->durMs;            // known (0 = unreadable, skipped)
            else
                m_probeQueue << p;
            ch.videos << int(m_videos.size());
            m_videos << v;
        }
        if (!ch.videos.isEmpty()) m_channels << ch;
    }

    m_probeTotal = int(m_probeQueue.size());
    m_probeDone = 0;
    if (m_probeTotal == 0) { finishScan(); return; }
    m_scanning = true;
    emit scanProgress(0, m_probeTotal);
    for (int i = 0; i < kMaxProbes; ++i) probeNext();
}

void TvGuideBackend::probeNext() {
    if (m_probeQueue.isEmpty()) {
        if (m_probeActive == 0 && m_scanning) finishScan();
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
    QVector<Channel> kept;
    for (Channel ch : m_channels) {
        QVector<int> playable;
        for (int i : ch.videos)
            if (m_videos[i].durMs > 0) playable << i;
        ch.videos = playable;
        if (!ch.videos.isEmpty()) kept << ch;
    }
    m_channels = kept;
    m_days.clear();
    m_ready = !m_channels.isEmpty();
    emit readyChanged();
    if (!m_ready)
        emit errorOccurred(QStringLiteral("NO PLAYABLE VIDEOS FOUND IN\n") + m_root);
}

// ── Schedules ────────────────────────────────────────────────────────────────

// FNV-1a: a seed that's the same on every run (Qt's own hashing is randomized).
static quint32 stableSeed(const QString &s) {
    quint32 h = 2166136261u;
    for (char c : s.toUtf8()) { h ^= quint8(c); h *= 16777619u; }
    return h;
}

QVector<TvGuideBackend::Airing>
TvGuideBackend::buildDay(int channel, qint64 dayStart, qint64 dayEnd) const {
    QVector<Airing> out;
    const QVector<int> &pool = m_channels[channel].videos;
    if (pool.isEmpty()) return out;

    const QString date = QDateTime::fromMSecsSinceEpoch(dayStart).date().toString(Qt::ISODate);
    QRandomGenerator rng(stableSeed(m_channels[channel].name + QLatin1Char('|') + date));

    // Shuffle-bag: every video plays once before any repeats. Videos set aside
    // while filling a shorts block wait in `deferred` and air next.
    QVector<int> bag, deferred;
    int bagPos = 0, last = -1;
    qint64 minShort = 0;
    for (int i : pool)
        if (m_videos[i].durMs < kShortMs && (minShort == 0 || m_videos[i].durMs < minShort))
            minShort = m_videos[i].durMs;
    auto reshuffle = [&]() {
        bag = pool;
        for (int i = int(bag.size()) - 1; i > 0; --i)
            std::swap(bag[i], bag[int(rng.bounded(quint32(i + 1)))]);
        if (bag.size() > 1 && bag[0] == last) std::swap(bag[0], bag[1]);   // no back-to-back repeat
        bagPos = 0;
    };
    auto fresh = [&]() -> int {
        if (bagPos >= bag.size()) reshuffle();
        return bag[bagPos++];
    };
    auto next = [&]() -> int {
        return deferred.isEmpty() ? fresh() : deferred.takeFirst();
    };

    qint64 t = dayStart;
    int blockId = 0;
    while (t < dayEnd) {
        const int v = next();
        last = v;
        const qint64 dur = m_videos[v].durMs;
        if (dur < kShortMs) {
            // A 30-minute block of shorts. Keep filling with shorts (set-aside
            // ones first) while one could still fit; long videos wait in
            // `deferred` and air right after the block. Leftover time is blank.
            const qint64 blockEnd = std::min(t + kHalfHourMs, dayEnd);
            const int id = blockId++;
            qint64 cur = t;
            out.append(Airing{ cur, std::min(cur + dur, blockEnd), std::min(cur + dur, blockEnd), v, id });
            cur += dur;
            for (int tries = 0; blockEnd - cur >= minShort && tries < pool.size() * 2; ++tries) {
                int w = -1;
                for (int k = 0; k < deferred.size(); ++k) {
                    const qint64 kd = m_videos[deferred[k]].durMs;
                    if (kd < kShortMs && cur + kd <= blockEnd) { w = deferred.takeAt(k); break; }
                }
                if (w < 0) {
                    w = fresh();
                    const qint64 wd = m_videos[w].durMs;
                    if (!(wd < kShortMs && cur + wd <= blockEnd)) { deferred.append(w); continue; }
                }
                const qint64 wd = m_videos[w].durMs;
                out.append(Airing{ cur, cur + wd, cur + wd, w, id });
                cur += wd;
                last = w;
            }
            out.last().slotEnd = blockEnd;
            t = blockEnd;
        } else {
            // Slot = length rounded to the nearest half hour (at least one).
            const qint64 slots = std::max<qint64>(1, qRound64(double(dur) / double(kHalfHourMs)));
            const qint64 slotEnd = std::min(t + slots * kHalfHourMs, dayEnd);
            out.append(Airing{ t, std::min(t + dur, slotEnd), slotEnd, v, -1 });
            t = slotEnd;
        }
    }
    return out;
}

QVector<TvGuideBackend::Airing> TvGuideBackend::daySchedule(int channel, qint64 atMs) {
    const QDate d = QDateTime::fromMSecsSinceEpoch(atMs).date();
    const QString key = QString::number(channel) + QLatin1Char('|') + d.toString(Qt::ISODate);
    auto it = m_days.constFind(key);
    if (it != m_days.constEnd()) return it.value();
    if (m_days.size() > 32) m_days.clear();
    const qint64 dayStart = d.startOfDay().toMSecsSinceEpoch();
    const qint64 dayEnd   = d.addDays(1).startOfDay().toMSecsSinceEpoch();
    const QVector<Airing> day = buildDay(channel, dayStart, dayEnd);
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

QVariantMap TvGuideBackend::airingAt(int channel, double atMsD) {
    QVariantMap r;
    r["valid"] = false;
    if (!m_ready || channel < 0 || channel >= m_channels.size()) return r;
    const qint64 at = qint64(atMsD);
    const QVector<Airing> day = daySchedule(channel, at);
    const int i = findAiring(day, at);
    if (i < 0) return r;
    const Airing a = day[i];
    const Video &v = m_videos[a.video];

    r["valid"]     = true;
    r["blank"]     = at >= a.playEnd;
    r["file"]      = v.path;
    r["show"]      = v.show;
    r["episode"]   = v.episode;
    r["title"]     = v.show == v.episode ? v.episode : v.show + QStringLiteral(": ") + v.episode;
    r["start"]     = double(a.start);
    r["playEnd"]   = double(a.playEnd);
    r["slotEnd"]   = double(a.slotEnd);
    r["offsetSec"] = double(at - a.start) / 1000.0;
    r["playSec"]   = double(a.playEnd - a.start) / 1000.0;

    Airing n;
    if (i + 1 < day.size()) {
        n = day[i + 1];
    } else {
        const QVector<Airing> nextDay = daySchedule(channel, a.slotEnd);
        if (!nextDay.isEmpty()) n = nextDay.first();
    }
    r["nextTitle"] = n.video >= 0 ? showTitle(n.video) : QString();
    r["nextStart"] = double(n.start);
    return r;
}

QVariantList TvGuideBackend::programs(int channel, double fromMsD, double toMsD) {
    QVariantList out;
    if (!m_ready || channel < 0 || channel >= m_channels.size()) return out;
    const qint64 from = qint64(fromMsD), to = qint64(toMsD);

    // The window can cross midnight: walk each day it touches.
    QDate d = QDateTime::fromMSecsSinceEpoch(from).date();
    const QDate lastDay = QDateTime::fromMSecsSinceEpoch(to - 1).date();
    for (; d <= lastDay; d = d.addDays(1)) {
        const QVector<Airing> day = daySchedule(channel, d.startOfDay().toMSecsSinceEpoch());
        for (int i = 0; i < day.size(); ++i) {
            const Airing &a = day[i];
            if (a.slotEnd <= from || a.start >= to) continue;
            if (a.block >= 0) {
                // A whole block of shorts is one program, from its first short.
                int first = i;
                while (first > 0 && day[first - 1].block == a.block) --first;
                int lastI = i;
                while (lastI + 1 < day.size() && day[lastI + 1].block == a.block) ++lastI;
                QStringList shows;
                for (int k = first; k <= lastI && shows.size() < 3; ++k) {
                    const QString s = showTitle(day[k].video);
                    if (!shows.contains(s)) shows << s;
                }
                out << QVariantMap{
                    { "start", double(day[first].start) }, { "end", double(day[lastI].slotEnd) },
                    { "title", QStringLiteral("SHORTS BLOCK") },
                    { "subtitle", shows.join(QStringLiteral(", ")) }, { "block", true } };
                i = lastI;
            } else {
                const Video &v = m_videos[a.video];
                out << QVariantMap{
                    { "start", double(a.start) }, { "end", double(a.slotEnd) },
                    { "title", v.show },
                    { "subtitle", v.show == v.episode ? QString() : v.episode },
                    { "block", false } };
            }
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
    p->start(ffmpeg, { "-nostdin", "-v", "error",
                       "-ss", QString::number(a.value("offsetSec").toDouble(), 'f', 1),
                       "-i", a.value("file").toString(),
                       "-frames:v", "1", "-vf", "scale=320:-2", "-q:v", "5", "-y", out });
}
