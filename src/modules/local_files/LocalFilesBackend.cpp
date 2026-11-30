#include "LocalFilesBackend.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QVariantMap>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <QUrl>

// supported image types
static const QStringList kImageExts = {
    "jpg", "jpeg", "png", "gif", "webp", "bmp", "tif", "tiff"
};
// supported playlist types
static const QStringList kPlaylistExts = { 
    "m3u", "m3u8" 
};
// full list of supported playback types (combo of video, image and playlist)
static const QStringList kMediaExts =
    QStringList{ "mp4", "mkv", "avi", "mov", "m4v", "webm", "wmv", "flv", "f4v", "mpg", "mpeg", "vob" }
    + kImageExts
    + kPlaylistExts;

LocalFilesBackend::LocalFilesBackend(const QString &appRoot, const QString &dataRoot, QObject *parent)
    : QObject(parent), m_appRoot(appRoot), m_dataRoot(dataRoot), m_mediaRoot(dataRoot + "/media")
{
    // Resolve the configured media directory (falls back to the dataRoot/media default).
    QFile f(m_dataRoot + "/config.json");
    if (f.open(QIODevice::ReadOnly)) {
        QJsonObject cfg = QJsonDocument::fromJson(f.readAll()).object();
        QString dir = cfg["modules"].toObject()["com.240mp.local_files"].toObject()
                          ["media_directory"].toString();
        if (!dir.isEmpty())
            setMediaRoot(dir);
    }
}

bool LocalFilesBackend::isImage(const QString &path) const {
    return kImageExts.contains(QFileInfo(path).suffix().toLower());
}

bool LocalFilesBackend::isPlaylist(const QString &path) const {
    return kPlaylistExts.contains(QFileInfo(path).suffix().toLower());
}

// True if an .m3u/.m3u8 references at least one image entry. Used to decide whether
// the slideshow-redraw mpv script is needed (see MpvController::loadAndPlay): mpv's
// KMS output won't repaint consecutive same-size stills without it.
bool LocalFilesBackend::playlistContainsImages(const QString &path) const {
    if (!isPlaylist(path))
        return false;
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return false;
    while (!f.atEnd()) {
        const QString line = QString::fromUtf8(f.readLine()).trimmed();
        if (line.isEmpty() || line.startsWith('#'))
            continue;
        if (isImage(line))
            return true;
    }
    return false;
}

QString LocalFilesBackend::historyFilePath() const {
    return m_dataRoot + "/local_files_history.json";
}

QVariantMap LocalFilesBackend::loadHistory() const {
    QFile file(historyFilePath());
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QJsonDocument::fromJson(file.readAll()).object().toVariantMap();
}

void LocalFilesBackend::saveHistory(const QVariantMap &history) {
    QFile file(historyFilePath());
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return;
    file.write(QJsonDocument(QJsonObject::fromVariantMap(history)).toJson(QJsonDocument::Compact));
}

QVariantMap LocalFilesBackend::getSavedPosition(const QString &filePath) {
    const QVariant val = loadHistory().value(filePath);
    if (!val.isValid())
        return {};
    if (val.canConvert<QVariantMap>()) {
        QVariantMap entry = val.toMap();
        if (!entry.contains("plPos")) entry["plPos"] = -1;
        return entry;
    }
    // Legacy: plain int stored (pos only)
    return {{"pos", val.toInt()}, {"plPos", -1}};
}

void LocalFilesBackend::savePosition(const QString &filePath, int positionMs, int playlistPos) {
    QVariantMap history = loadHistory();
    QVariantMap entry;
    entry["pos"]   = positionMs;
    entry["plPos"] = playlistPos;
    history[filePath] = entry;
    saveHistory(history);
}

void LocalFilesBackend::clearPosition(const QString &filePath) {
    QVariantMap history = loadHistory();
    history.remove(filePath);
    saveHistory(history);
}

void LocalFilesBackend::get_auto_subtitles_options() {
    QVariantList options;
    QVariantMap forced; forced["id"] = "forced"; forced["label"] = "Forced Only"; forced["old"] = false;
    QVariantMap on;     on["id"] = "on";         on["label"] = "On";              on["old"] = true;
    QVariantMap off;    off["id"] = "off";       off["label"] = "Off";
    options << forced << on << off;
    emit dynamicOptionsReady("auto_subtitles", options);
}

void LocalFilesBackend::get_resume_playback_options() {
    QVariantList options;
    QVariantMap ask; ask["id"] = "ask"; ask["label"] = "Ask";
    QVariantMap yes; yes["id"] = "yes"; yes["label"] = "Always";
    QVariantMap no;  no["id"]  = "no";  no["label"]  = "Never";
    options << ask << yes << no;
    emit dynamicOptionsReady("resume_playback", options);
}

void LocalFilesBackend::get_shuffle_playback_options() {
    QVariantList options;
    QVariantMap ask; ask["id"] = "ask"; ask["label"] = "Ask";
    QVariantMap yes; yes["id"] = "yes"; yes["label"] = "Always"; yes["old"] = true;
    QVariantMap no;  no["id"]  = "no";  no["label"]  = "Never";  no["old"]  = false;
    options << ask << yes << no;
    emit dynamicOptionsReady("shuffle_playback", options);
}

void LocalFilesBackend::get_image_duration_options() {
    QVariantList options;
    QVariantMap five;   five["id"]   = "5";  five["label"]   = "5 Seconds";
    QVariantMap ten;    ten["id"]    = "10"; ten["label"]    = "10 Seconds";
    QVariantMap thirty; thirty["id"] = "30"; thirty["label"] = "30 Seconds";
    QVariantMap sixty;  sixty["id"]  = "60"; sixty["label"]  = "60 Seconds";
    options << five << ten << thirty << sixty;
    emit dynamicOptionsReady("image_duration", options);
}

void LocalFilesBackend::get_subtitle_languages() {
    QStringList addedLabels;
    QVariantList options;

    QFile file(m_appRoot + "/modules/local_files/iso639-1.json");
    if (!file.open(QIODevice::ReadOnly))
        return;

    options.append(QVariantMap{{"id","-"},{"label","Any"}});

    QVariantList locList = QJsonDocument::fromJson(file.readAll()).toVariant().toList();
    for (const QVariant loc : locList)
    {
        QVariantMap langOption = QVariantMap{{"id",loc.toJsonObject()["id"].toString()},{"label",loc.toJsonObject()["label"].toString()}};
        if (langOption["label"].toString() == "" || addedLabels.contains(langOption["label"].toString())) continue;
        addedLabels.append(langOption["label"].toString());
        options.append(langOption);
    }

    emit dynamicOptionsReady("sub_lang", options);
}

QString LocalFilesBackend::mediaRoot() const {
    return m_mediaRoot;
}

void LocalFilesBackend::setMediaRoot(const QString &path) {
    // An empty (reset) setting means back to the dataRoot/media default.
    m_mediaRoot = path.isEmpty() ? m_dataRoot + "/media" : path;
    QDir().mkpath(m_mediaRoot);
    qDebug("[LocalFiles] media root: %s", qPrintable(m_mediaRoot));
}

void LocalFilesBackend::onSettingChanged(const QString &moduleId, const QString &key, const QVariant &value) {
    if (moduleId == QLatin1String("com.240mp.local_files") && key == QLatin1String("media_directory"))
        setMediaRoot(value.toString());
}

// ── Artwork for the tile UI (240-MWii) ─────────────────────────────────────────
// Kodi / tinyMediaManager file names, so artwork those tools download works:
//   folder art   poster.jpg, folder.jpg, cover.jpg (in the folder)
//   season art   season01-poster.jpg / season-specials-poster.jpg (in the show)
//   video art    <video>-thumb.jpg, <video>.jpg, <video>-poster.jpg
//                (make-thumbnails.sh writes <video>-thumb.jpg)
// Artwork files are hidden from the listing so they don't show up as photos.
static const QStringList kArtExts = { "jpg", "jpeg", "png" };
static const QStringList kFolderArt = { "poster", "folder", "cover" };

static QString findArt(const QDir &dir, const QStringList &stems) {
    for (const QString &stem : stems)
        for (const QString &ext : kArtExts) {
            const QString p = dir.absoluteFilePath(stem + QLatin1Char('.') + ext);
            if (QFileInfo::exists(p)) return p;
        }
    return QString();
}

static QString artUrl(const QString &path) {
    return path.isEmpty() ? QString() : QUrl::fromLocalFile(path).toString();
}

// Season folders ("Season 1", "Season 01", "S01", "Specials") can take their
// art from the show folder, Kodi style.
static QString seasonArt(const QDir &showDir, const QString &folderName) {
    static const QRegularExpression re(QStringLiteral("^(?:season|s)\\s*0*(\\d+)$"),
                                       QRegularExpression::CaseInsensitiveOption);
    const auto m = re.match(folderName.trimmed());
    if (m.hasMatch()) {
        const int n = m.captured(1).toInt();
        return findArt(showDir, { QStringLiteral("season%1-poster").arg(n, 2, 10, QLatin1Char('0')) });
    }
    if (folderName.compare(QLatin1String("specials"), Qt::CaseInsensitive) == 0)
        return findArt(showDir, { QStringLiteral("season-specials-poster") });
    return QString();
}

static bool isArtworkFile(const QString &fileName, const QSet<QString> &videoStems) {
    const QFileInfo fi(fileName);
    if (!kArtExts.contains(fi.suffix().toLower())) return false;
    const QString stem = fi.completeBaseName().toLower();
    static const QStringList named = { "poster", "folder", "cover", "fanart", "banner",
                                       "landscape", "logo", "clearlogo", "clearart", "disc" };
    if (named.contains(stem)) return true;
    for (const char *suffix : { "-thumb", "-poster", "-fanart", "-landscape", "-banner" })
        if (stem.endsWith(QLatin1String(suffix))) return true;
    static const QRegularExpression season(QStringLiteral("^season(\\d+|-specials|-all)-(poster|banner|fanart|landscape)$"));
    if (season.match(stem).hasMatch()) return true;
    return videoStems.contains(stem);   // "<video>.jpg" beside its video
}

QVariantList LocalFilesBackend::getItems(const QString &path) {
    QVariantList result;
    QDir dir(path);
    if (!dir.exists()) {
        qWarning("[LocalFiles] directory not found: %s", qPrintable(path));
        return result;
    }
    // Validate against the media root lexically (absolutePath cleans "." / ".."
    // without resolving symlinks) so intentional symlinks placed inside the media
    // root are followed, while ".." traversal out of the root is still blocked.
    QString clean = QDir(path).absolutePath();
    QString root  = QDir(m_mediaRoot).absolutePath();
    bool inside = (clean == root) ||
                  clean.startsWith(root.endsWith('/') ? root : root + '/');
    if (!inside) {
        qWarning("[LocalFiles] path escapes media root: %s", qPrintable(path));
        return result;
    }

    for (const QString &name : dir.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
        if (isPlaylist(name)) {
            QString innerPath = dir.absoluteFilePath(name) + "/" + name;
            if (QFileInfo::exists(innerPath)) {
                QVariantMap item;
                item["name"]     = name;
                item["path"]     = innerPath;
                item["isFolder"] = false;
                result.append(item);
                continue;
            }
        }
        QVariantMap item;
        item["name"]     = name;
        item["path"]     = dir.absoluteFilePath(name);
        item["isFolder"] = true;
        QString art = findArt(QDir(dir.absoluteFilePath(name)), kFolderArt);
        if (art.isEmpty()) art = seasonArt(dir, name);
        item["thumb"]     = artUrl(art);
        item["thumbKind"] = QStringLiteral("poster");
        result.append(item);
    }

    const QStringList files = dir.entryList(QDir::Files, QDir::Name);
    QSet<QString> videoStems;
    for (const QString &name : files) {
        const QFileInfo fi(name);
        const QString ext = fi.suffix().toLower();
        if (kMediaExts.contains(ext) && !kImageExts.contains(ext) && !kPlaylistExts.contains(ext))
            videoStems.insert(fi.completeBaseName().toLower());
    }
    // A folder holding one video is a movie folder: its poster stands in for
    // the video's own art.
    const QString folderPoster = videoStems.size() == 1 ? findArt(dir, kFolderArt) : QString();

    for (const QString &name : files) {
        const QString ext = QFileInfo(name).suffix().toLower();
        if (!kMediaExts.contains(ext)) continue;
        if (isArtworkFile(name, videoStems)) continue;
        QVariantMap item;
        item["name"]     = name;
        item["path"]     = dir.absoluteFilePath(name);
        item["isFolder"] = false;
        if (kImageExts.contains(ext)) {
            item["thumb"]     = artUrl(dir.absoluteFilePath(name));   // a photo is its own tile
            item["thumbKind"] = QStringLiteral("still");
        } else if (!kPlaylistExts.contains(ext)) {
            const QString stem = QFileInfo(name).completeBaseName();
            QString art = findArt(dir, { stem + QStringLiteral("-thumb"), stem });
            QString kind = QStringLiteral("still");
            if (art.isEmpty()) {
                art = findArt(dir, { stem + QStringLiteral("-poster") });
                if (art.isEmpty()) art = folderPoster;
                kind = QStringLiteral("poster");
            }
            item["thumb"]     = artUrl(art);
            item["thumbKind"] = kind;
        }
        result.append(item);
    }
    return result;
}
