#include "CompanionServer.h"

#include "../AppCore.h"
#include "../input/InputManager.h"
#include "../modules/tv_guide/TvGuideBackend.h"
#include "../player/MpvController.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QFile>
#include <QHostAddress>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRandomGenerator>
#include <QTcpServer>
#include <QTcpSocket>
#include <QUrl>
#include <QUrlQuery>
#include <QVariantMap>

static constexpr int kMaxConnections  = 32;
static constexpr int kMaxHeaderBytes  = 16 * 1024;
static constexpr int kMaxBodyBytes    = 8 * 1024;
static constexpr int kRequestMs       = 10000;         // whole request, start to end
static constexpr int kCodeMs          = 2 * 60 * 1000; // how long a pairing code lasts
static constexpr int kMaxTries        = 5;
static constexpr int kLockMs          = 60 * 1000;     // after kMaxTries wrong codes
static constexpr int kMaxPhones       = 32;

static qint64 nowMs() { return QDateTime::currentMSecsSinceEpoch(); }

static QString hashOf(const QByteArray &token) {
    return QString::fromLatin1(QCryptographicHash::hash(token, QCryptographicHash::Sha256).toHex());
}

CompanionServer::CompanionServer(const QString &appRoot, const QString &dataRoot, AppCore *appCore,
                                 MpvController *mpv, InputManager *input, TvGuideBackend *guide,
                                 QObject *parent)
    : QObject(parent)
    , m_appRoot(appRoot)
    , m_dataRoot(dataRoot)
    , m_appCore(appCore)
    , m_mpv(mpv)
    , m_input(input)
    , m_guide(guide)
    , m_server(new QTcpServer(this))
{
    m_codeTimer.setSingleShot(true);
    m_codeTimer.setInterval(kCodeMs);
    connect(&m_codeTimer, &QTimer::timeout, this, [this]() { setCode(QString()); });

    connect(m_server, &QTcpServer::newConnection, this, &CompanionServer::onNewConnection);

    connect(m_guide, &TvGuideBackend::readyChanged, this, [this]() {
        ++m_guideRev;
        m_guideScan.clear();
        if (m_guide->ready()) m_guideError.clear();
    });
    connect(m_guide, &TvGuideBackend::scheduleChanged, this, [this]() { ++m_guideRev; });
    connect(m_guide, &TvGuideBackend::errorOccurred, this,
            [this](const QString &message) {
        m_guideError = message.section(QStringLiteral("\n\n"), 0, 0);   // without the folder's path
    });
    connect(m_guide, &TvGuideBackend::scanProgress, this, [this](int done, int total) {
        m_guideScan = QStringLiteral("READING VIDEO LENGTHS %1 / %2").arg(done).arg(total);
    });

    connect(m_appCore, &AppCore::appSettingChanged, this,
            [this](const QString &key, const QString &value) {
        if (key == QLatin1String("phone_app")) applySetting(value);
    });
    loadTokens();
    applySetting(m_appCore->get_setting(QString(), QStringLiteral("phone_app")).toString());
}

void CompanionServer::applySetting(const QString &value) {
    if (value == QLatin1String("ON")) {
        if (m_server->isListening()) return;
        if (m_server->listen(QHostAddress::AnyIPv4, kPort))
            qInfo("[Companion] phone app on port %d", int(kPort));
        else
            qWarning("[Companion] can't listen on port %d: %s", int(kPort),
                     qPrintable(m_server->errorString()));
        return;
    }
    // OFF: stop answering and forget every phone.
    m_server->close();
    const QList<QTcpSocket *> open = m_buffers.keys();
    for (QTcpSocket *s : open) s->abort();
    setCode(QString());
    if (!m_tokenHashes.isEmpty()) {
        m_tokenHashes.clear();
        saveTokens();
    }
}

// ── HTTP ────────────────────────────────────────────────────────────────────

bool CompanionServer::isHomeAddress(const QHostAddress &addr) {
    if (addr.isLoopback()) return true;
    static const char *const nets[] = { "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
                                        "169.254.0.0/16" };
    for (const char *n : nets)
        if (addr.isInSubnet(QHostAddress::parseSubnet(QString::fromLatin1(n)))) return true;
    return false;
}

bool CompanionServer::isAllowedHost(const QByteArray &hostHeader) {
    const QString host = QString::fromLatin1(hostHeader).section(QLatin1Char(':'), 0, 0).toLower();
    if (host == QLatin1String("localhost") || host.endsWith(QLatin1String(".local"))) return true;
    return QHostAddress(host).protocol() == QAbstractSocket::IPv4Protocol;
}

void CompanionServer::onNewConnection() {
    while (QTcpSocket *sock = m_server->nextPendingConnection()) {
        connect(sock, &QTcpSocket::disconnected, this, [this, sock]() {
            m_buffers.remove(sock);
            sock->deleteLater();
        });
        if (m_buffers.size() >= kMaxConnections || !isHomeAddress(sock->peerAddress())) {
            sock->abort();
            continue;
        }
        m_buffers.insert(sock, QByteArray());
        connect(sock, &QTcpSocket::readyRead, this, [this, sock]() { onReadable(sock); });
        QTimer::singleShot(kRequestMs, sock, [sock]() { sock->abort(); });
        if (sock->bytesAvailable() > 0) onReadable(sock);
    }
}

void CompanionServer::onReadable(QTcpSocket *sock) {
    auto it = m_buffers.find(sock);
    if (it == m_buffers.end()) { sock->readAll(); return; }   // already answered
    it.value() += sock->readAll();
    const QByteArray buf = it.value();

    const int headEnd = int(buf.indexOf("\r\n\r\n"));
    if (headEnd < 0) {
        if (buf.size() > kMaxHeaderBytes) sock->abort();
        return;
    }
    if (headEnd > kMaxHeaderBytes) { sock->abort(); return; }

    Request r;
    const QList<QByteArray> lines = buf.left(headEnd).split('\n');
    const QList<QByteArray> first = lines.first().trimmed().split(' ');
    if (first.size() != 3) { sock->abort(); return; }
    r.method = first[0];
    const QUrl url = QUrl::fromEncoded(first[1]);
    r.path = url.path();
    r.query = url.query();
    for (int i = 1; i < lines.size(); ++i) {
        const int colon = int(lines[i].indexOf(':'));
        if (colon > 0)
            r.headers.insert(lines[i].left(colon).trimmed().toLower(), lines[i].mid(colon + 1).trimmed());
    }
    bool ok = true;
    const int bodyLen = r.headers.contains("content-length")
                        ? r.headers.value("content-length").toInt(&ok) : 0;
    if (!ok || bodyLen < 0 || bodyLen > kMaxBodyBytes) { sock->abort(); return; }
    if (buf.size() < headEnd + 4 + bodyLen) return;           // more to come
    r.body = buf.mid(headEnd + 4, bodyLen);

    m_buffers.erase(it);                                      // one request per connection
    handle(sock, r);
}

void CompanionServer::send(QTcpSocket *sock, int status, const QByteArray &type,
                           const QByteArray &body, const QList<QByteArray> &extraHeaders) {
    const char *reason = status == 200 ? "OK" : status == 400 ? "Bad Request"
                       : status == 401 ? "Unauthorized" : status == 403 ? "Forbidden"
                       : status == 404 ? "Not Found" : status == 409 ? "Conflict"
                       : status == 429 ? "Too Many Requests" : "Error";
    QByteArray out = "HTTP/1.1 " + QByteArray::number(status) + ' ' + reason + "\r\n";
    out += "Content-Type: " + type + "\r\n";
    out += "Content-Length: " + QByteArray::number(body.size()) + "\r\n";
    out += "Connection: close\r\n"
           "X-Content-Type-Options: nosniff\r\n"
           "Referrer-Policy: no-referrer\r\n"
           "Content-Security-Policy: default-src 'self'; frame-ancestors 'none'\r\n";
    for (const QByteArray &h : extraHeaders) out += h + "\r\n";
    out += "\r\n";
    out += body;
    sock->write(out);
    sock->disconnectFromHost();                               // closes once it's written
}

void CompanionServer::sendJson(QTcpSocket *sock, int status, const QJsonObject &obj,
                               const QList<QByteArray> &extraHeaders) {
    QList<QByteArray> headers = extraHeaders;
    headers << "Cache-Control: no-store";
    send(sock, status, "application/json; charset=utf-8",
         QJsonDocument(obj).toJson(QJsonDocument::Compact), headers);
}

void CompanionServer::handle(QTcpSocket *sock, const Request &r) {
    if (!isAllowedHost(r.headers.value("host"))) {
        send(sock, 403, "text/plain", "Open this by the Pi's IP address.");
        return;
    }
    if (r.path.startsWith(QLatin1String("/api/"))) {
        handleApi(sock, r);
        return;
    }

    // Only these files, by exact name.
    struct File { const char *path; const char *file; const char *type; bool keep; };
    static const File files[] = {
        { "/",                     "companion/index.html",            "text/html; charset=utf-8", false },
        { "/app.js",               "companion/app.js",                "text/javascript; charset=utf-8", false },
        { "/app.css",              "companion/app.css",               "text/css; charset=utf-8", false },
        { "/manifest.webmanifest", "companion/manifest.webmanifest",  "application/manifest+json", false },
        { "/icon.svg",             "companion/icon.svg",              "image/svg+xml", true },
        { "/font.ttf",             "assets/fonts/VCR_OSD_MONO_1.001.ttf", "font/ttf", true },
    };
    if (r.method == "GET") {
        for (const File &f : files) {
            if (r.path != QLatin1String(f.path)) continue;
            QFile in(m_appRoot + QLatin1Char('/') + QLatin1String(f.file));
            if (!in.open(QIODevice::ReadOnly)) break;
            send(sock, 200, f.type, in.readAll(),
                 { f.keep ? QByteArray("Cache-Control: max-age=604800")
                          : QByteArray("Cache-Control: no-cache") });
            return;
        }
    }
    send(sock, 404, "text/plain", "Not found");
}

void CompanionServer::handleApi(QTcpSocket *sock, const Request &r) {
    const bool post = r.method == "POST";
    if (!post && r.method != "GET") { sendJson(sock, 400, {}); return; }
    QJsonObject body;
    if (post) {
        // Only the app's own page may send commands, not another web site.
        const QByteArray origin = r.headers.value("origin");
        if ((!origin.isEmpty() && origin != "http://" + r.headers.value("host"))
            || !r.headers.value("content-type").startsWith("application/json")) {
            sendJson(sock, 403, {});
            return;
        }
        body = QJsonDocument::fromJson(r.body).object();
    }

    const bool paired = isPaired(r);
    if (!post && r.path == QLatin1String("/api/hello")) {
        sendJson(sock, 200, { { "paired", paired } });
    } else if (post && r.path == QLatin1String("/api/pair/start")) {
        startPairing(sock);
    } else if (post && r.path == QLatin1String("/api/pair/finish")) {
        finishPairing(sock, body);
    } else if (!paired) {
        sendJson(sock, 401, { { "error", "NOT PAIRED" } });
    } else if (!post && r.path == QLatin1String("/api/state")) {
        sendJson(sock, 200, state());
    } else if (!post && r.path == QLatin1String("/api/guide")) {
        sendJson(sock, 200, guide(QUrlQuery(r.query)));
    } else if (!post && r.path == QLatin1String("/api/episodes")) {
        QString json;
        if (m_root)
            QMetaObject::invokeMethod(m_root.data(), "companionEpisodes", Q_RETURN_ARG(QString, json));
        sendJson(sock, 200, QJsonDocument::fromJson(json.toUtf8()).object());
    } else if (post && r.path == QLatin1String("/api/command")) {
        const QString why = runCommand(body);
        if (why.isEmpty()) sendJson(sock, 200, { { "ok", true } });
        else sendJson(sock, 409, { { "error", why } });
    } else {
        sendJson(sock, 404, {});
    }
}

// ── Pairing ─────────────────────────────────────────────────────────────────

void CompanionServer::loadTokens() {
    QFile f(m_dataRoot + QStringLiteral("/phone_app.json"));
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonArray list = QJsonDocument::fromJson(f.readAll()).object().value("phones").toArray();
    for (const QJsonValue &v : list)
        if (!v.toString().isEmpty()) m_tokenHashes.insert(v.toString());
}

void CompanionServer::saveTokens() const {
    QFile f(m_dataRoot + QStringLiteral("/phone_app.json"));
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        qWarning("[Companion] can't save paired phones: %s", qPrintable(f.errorString()));
        return;
    }
    f.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
    QJsonArray list;
    for (const QString &h : m_tokenHashes) list.append(h);
    f.write(QJsonDocument(QJsonObject{ { "phones", list } }).toJson());
}

bool CompanionServer::isPaired(const Request &r) const {
    const QList<QByteArray> cookies = r.headers.value("cookie").split(';');
    for (const QByteArray &c : cookies) {
        const QByteArray t = c.trimmed();
        if (t.startsWith("mp240=") && m_tokenHashes.contains(hashOf(t.mid(6)))) return true;
    }
    return false;
}

void CompanionServer::setCode(const QString &code) {
    if (code.isEmpty()) m_codeTimer.stop();
    if (code == m_code) return;
    m_code = code;
    // Over a video mpv draws it (mpv-companion.lua); else Main.qml does.
    if (m_mpv->isPlaying())
        m_mpv->scriptMessage({ QStringLiteral("companion-code"), m_code });
    emit pairingCodeChanged();
}

void CompanionServer::startPairing(QTcpSocket *sock) {
    if (nowMs() < m_lockedUntilMs) {
        sendJson(sock, 429, { { "error", "TOO MANY WRONG CODES. WAIT A MINUTE." } });
        return;
    }
    // A code already up stays the code, so asking again can't buy more tries.
    if (m_code.isEmpty()) {
        m_badTries = 0;
        setCode(QStringLiteral("%1").arg(QRandomGenerator::system()->bounded(1000000), 6, 10,
                                         QLatin1Char('0')));
        m_codeTimer.start();
    }
    sendJson(sock, 200, { { "ok", true } });
}

void CompanionServer::finishPairing(QTcpSocket *sock, const QJsonObject &body) {
    if (m_code.isEmpty()) {
        sendJson(sock, 409, { { "error", "THAT CODE RAN OUT. GET A NEW ONE." }, { "expired", true } });
        return;
    }
    if (body.value("code").toString() != m_code) {
        if (++m_badTries >= kMaxTries) {
            m_lockedUntilMs = nowMs() + kLockMs;
            setCode(QString());
            sendJson(sock, 429, { { "error", "TOO MANY WRONG CODES. WAIT A MINUTE." },
                                  { "expired", true } });
            return;
        }
        sendJson(sock, 409, { { "error", "WRONG CODE" } });
        return;
    }
    if (m_tokenHashes.size() >= kMaxPhones) {
        sendJson(sock, 409, { { "error", "TOO MANY PHONES. TURN PHONE APP OFF AND ON." } });
        return;
    }
    QByteArray raw(32, '\0');
    for (int i = 0; i < raw.size(); ++i)
        raw[i] = char(QRandomGenerator::system()->bounded(256));
    const QByteArray token = raw.toHex();
    m_tokenHashes.insert(hashOf(token));
    saveTokens();
    setCode(QString());
    sendJson(sock, 200, { { "ok", true } },
             { "Set-Cookie: mp240=" + token
               + "; Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict" });
}

// ── State ───────────────────────────────────────────────────────────────────

QJsonObject CompanionServer::qmlInfo() const {
    QString json;
    if (m_root)
        QMetaObject::invokeMethod(m_root.data(), "companionInfo", Q_RETURN_ARG(QString, json));
    return QJsonDocument::fromJson(json.toUtf8()).object();
}

QString CompanionServer::callQml(const char *method, int arg) const {
    QString why;
    if (!m_root || !QMetaObject::invokeMethod(m_root.data(), method, Q_RETURN_ARG(QString, why),
                                              Q_ARG(int, arg)))
        return QStringLiteral("NOT READY");
    return why;
}

QJsonObject CompanionServer::state() {
    const QJsonObject info = qmlInfo();
    const QVariantMap mpv = m_mpv->companionState();
    const bool playing = m_mpv->isPlaying();
    const int channel = info.value("guideChannel").toInt(-1);
    const bool live = channel >= 0;

    QJsonObject s;
    s["now"]      = double(nowMs());
    s["theme"]    = info.value("theme");
    s["module"]   = info.value("module");
    s["playing"]  = playing;
    s["live"]     = live;
    s["guideRev"] = m_guideRev;
    s["sleep"]    = m_mpv->sleepMinutesLeft();

    if (playing) {
        s["paused"]   = m_mpv->paused();
        s["volume"]   = m_mpv->currentVolume();
        s["muted"]    = mpv.value("muted").toBool();
        s["audio"]    = mpv.value("audio").toString();
        s["sub"]      = mpv.value("sub").toString();
        s["hasSub"]   = mpv.value("hasSub").toBool();
        s["cropped"]  = mpv.value("cropped").toBool();
        s["canCrop"]  = !m_mpv->cropButtonHidden();
        s["quality"]  = mpv.value("quality").toString();
    }
    if (playing && !live) {
        s["position"] = m_mpv->position();
        s["duration"] = m_mpv->duration();
        const QString title = info.value("title").toString();
        s["title"]    = title.isEmpty() ? mpv.value("title").toString() : title;
        s["show"]     = info.value("show");
        s["skip"]     = info.value("skip").toBool();
        s["episodes"] = info.value("episodes").toBool();
    }
    if (live) {
        s["channel"] = channel;
        const QVariantMap a = m_guide->airingAt(channel, double(nowMs()));
        // Picked field by field: the map also holds file paths and stream URLs.
        if (a.value("valid").toBool()) {
            QJsonObject p;
            p["title"]   = a.value("programTitle").toString();
            p["episode"] = a.value("bumper").toBool() ? QString() : a.value("episode").toString();
            p["break"]   = a.value("bumper").toBool() || a.value("blank").toBool();
            p["start"]   = a.value("programStart").toDouble();
            p["end"]     = a.value("programEnd").toDouble();
            p["next"]    = a.value("nextTitle").toString();
            p["nextStart"] = a.value("nextStart").toDouble();
            s["airing"]  = p;
            if (playing)
                s["quality"] = a.value("remoteProgram").toBool() ? m_guide->streamQualityLabel()
                                                                 : QString();
        }
    }
    return s;
}

// The guide is normally read when the TV Guide opens on the TV; a phone
// asking first starts the same scan (at most once a minute).
void CompanionServer::ensureGuide() {
    if (m_guide->ready() || nowMs() - m_guideStartedMs < 60000) return;
    m_guideStartedMs = nowMs();
    m_guideError.clear();
    m_guide->start();
}

QJsonObject CompanionServer::guide(const QUrlQuery &q) {
    ensureGuide();
    QJsonObject out;
    out["rev"] = m_guideRev;
    const QVariantList channels = m_guide->channels();
    if (!m_guide->ready() || channels.isEmpty()) {
        out["ready"] = false;
        out["message"] = !m_guideError.isEmpty() ? m_guideError
                       : !m_guideScan.isEmpty()  ? m_guideScan
                                                 : QStringLiteral("LOADING THE GUIDE");
        return out;
    }
    // Within a day either side of now, 24 hours at most.
    const double day = 24.0 * 3600 * 1000;
    const double now = double(nowMs());
    bool ok = false;
    double from = q.queryItemValue(QStringLiteral("from")).toDouble(&ok);
    from = ok ? qBound(now - day, from, now + day) : now;
    const int hours = qBound(1, q.queryItemValue(QStringLiteral("hours")).toInt(), 24);
    const double to = from + hours * 3600.0 * 1000;

    QJsonArray list;
    for (int i = 0; i < channels.size(); ++i) {
        QJsonArray progs;
        const QVariantList ps = m_guide->programs(i, from, to);
        for (const QVariant &v : ps) {
            const QVariantMap p = v.toMap();
            QJsonObject o;
            o["s"] = p.value("start").toDouble();
            o["e"] = p.value("end").toDouble();
            o["t"] = p.value("title").toString();
            o["d"] = p.value("subtitle").toString();
            progs.append(o);
        }
        list.append(QJsonObject{ { "name", channels[i].toMap().value("name").toString() },
                                 { "programs", progs } });
    }
    out["ready"]    = true;
    out["from"]     = from;
    out["to"]       = to;
    out["noAds"]    = m_guide->noCommercials();
    out["channels"] = list;
    return out;
}

// ── Commands ────────────────────────────────────────────────────────────────

QString CompanionServer::runCommand(const QJsonObject &c) {
    const QString cmd = c.value("cmd").toString();

    // Remote buttons: the same as a gamepad's.
    if (cmd == QLatin1String("key")) {
        static const QSet<QString> keys = { "up", "down", "left", "right", "select", "back",
                                            "channel_up", "channel_down", "volume_up", "volume_down" };
        const QString key = c.value("key").toString();
        if (!keys.contains(key)) return QStringLiteral("UNKNOWN KEY");
        m_input->triggerAction(key);
        return {};
    }
    if (cmd == QLatin1String("tune")) {
        // By name: the numbers can shift when the guide is read again.
        const QString name = c.value("name").toString();
        const QVariantList channels = m_guide->channels();
        for (int i = 0; i < channels.size(); ++i)
            if (channels[i].toMap().value("name").toString() == name)
                return callQml("companionTune", i);
        return QStringLiteral("NO SUCH CHANNEL");
    }
    if (cmd == QLatin1String("home"))
        return callQml("companionHome", 0);
    if (cmd == QLatin1String("sleep")) {
        m_mpv->cycleSleepTimer();
        return {};
    }
    if (cmd == QLatin1String("reroll")) {
        if (!m_guide->ready()) return QStringLiteral("THE GUIDE ISN'T READY");
        m_guide->reroll(c.value("noCommercials").toBool());
        return {};
    }

    // The rest is for a playing video.
    if (!m_mpv->isPlaying()) return QStringLiteral("NOTHING IS PLAYING");
    const bool live = qmlInfo().value("guideChannel").toInt(-1) >= 0;

    if (cmd == QLatin1String("mute")) {
        m_mpv->sendKey(QStringLiteral("MUTE"));
    } else if (cmd == QLatin1String("audio") || cmd == QLatin1String("sub")
               || cmd == QLatin1String("crop")) {
        if (cmd == QLatin1String("crop") && m_mpv->cropButtonHidden())
            return QStringLiteral("CROP DOESN'T WORK HERE");
        m_mpv->scriptMessage({ QStringLiteral("companion-press"), cmd });
    } else if (cmd == QLatin1String("quality")) {
        emit m_mpv->qualityRequested(QString());   // the next one
    } else if (cmd == QLatin1String("stop")) {
        // Live TV has no stop: Back goes to the guide.
        if (live) m_input->triggerAction(QStringLiteral("back"));
        else m_mpv->sendKey(QStringLiteral("STOP"));
    } else if (live) {
        return QStringLiteral("THIS IS LIVE TV");
    } else if (cmd == QLatin1String("pause")) {
        m_mpv->sendKey(QStringLiteral("PLAYPAUSE"));
    } else if (cmd == QLatin1String("seek") || cmd == QLatin1String("jump")) {
        const double target = cmd == QLatin1String("seek")
            ? c.value("ms").toDouble() : m_mpv->position() + c.value("ms").toDouble();
        const int end = m_mpv->duration();
        if (end <= 0) return QStringLiteral("CAN'T SEEK YET");
        m_mpv->seekTo(int(qBound(0.0, target, double(qMax(0, end - 1000)))));
    } else if (cmd == QLatin1String("skip")) {
        emit m_mpv->skipRequested();
    } else if (cmd == QLatin1String("episode")) {
        emit m_mpv->episodeJumpRequested(c.value("id").toString());
    } else {
        return QStringLiteral("UNKNOWN COMMAND");
    }
    return {};
}
