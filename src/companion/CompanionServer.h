#pragma once

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QString>
#include <QTimer>

class AppCore;
class InputManager;
class MpvController;
class QHostAddress;
class QTcpServer;
class QTcpSocket;
class QUrlQuery;
class TvGuideBackend;

// 240-MWii phone app: a small web server the phone's screens (companion/) and
// their commands go through. Settings > Phone App turns it on (OFF by
// default); nothing listens while it's off.
//
//   GET  /                   the app itself (a fixed list of files)
//   GET  /api/hello          { paired }
//   POST /api/pair/start     show a 6-digit code on the TV
//   POST /api/pair/finish    { code } → a cookie that stays paired
//   GET  /api/state          what's on, the player, the theme (polled ~1/s)
//   GET  /api/guide          ?from=<ms>&hours=<n> every channel's programs
//   GET  /api/episodes       the playing show's episodes
//   POST /api/command        { cmd, … }
//
// Who can use it: only addresses on the home network are answered, the Host
// header must be an IP address or a .local name (no DNS rebinding), and all
// but hello / pair need the cookie. Only hashes of the cookies are kept
// (<dataRoot>/phone_app.json). File paths, stream URLs and sign-in tokens are
// never sent.
class CompanionServer : public QObject {
    Q_OBJECT
    // The code to show on the TV while a phone is pairing, else empty.
    Q_PROPERTY(QString pairingCode READ pairingCode NOTIFY pairingCodeChanged)

public:
    static constexpr quint16 kPort = 2400;

    CompanionServer(const QString &appRoot, const QString &dataRoot, AppCore *appCore,
                    MpvController *mpv, InputManager *input, TvGuideBackend *guide,
                    QObject *parent = nullptr);

    QString pairingCode() const { return m_code; }
    // Main.qml's window: companionInfo() / companionTune() / … live there.
    void setRootObject(QObject *root) { m_root = root; }

private:
    struct Request {
        QByteArray method;
        QString path;
        QString query;
        QHash<QByteArray, QByteArray> headers;   // lower-case names
        QByteArray body;
    };

    void applySetting(const QString &value);
    void onNewConnection();
    void onReadable(QTcpSocket *sock);
    void handle(QTcpSocket *sock, const Request &r);
    void handleApi(QTcpSocket *sock, const Request &r);
    void send(QTcpSocket *sock, int status, const QByteArray &type, const QByteArray &body,
              const QList<QByteArray> &extraHeaders = {});
    void sendJson(QTcpSocket *sock, int status, const QJsonObject &obj,
                  const QList<QByteArray> &extraHeaders = {});

    static bool isHomeAddress(const QHostAddress &addr);
    static bool isAllowedHost(const QByteArray &hostHeader);

    // Pairing
    void loadTokens();
    void saveTokens() const;
    bool isPaired(const Request &r) const;
    void startPairing(QTcpSocket *sock);
    void finishPairing(QTcpSocket *sock, const QJsonObject &body);
    void setCode(const QString &code);

    // What the phone sees
    QJsonObject qmlInfo() const;
    QJsonObject state();
    QJsonObject guide(const QUrlQuery &q);
    void ensureGuide();
    QString runCommand(const QJsonObject &c);    // "" = done, else why not
    QString callQml(const char *method, int arg) const;

    QString m_appRoot;
    QString m_dataRoot;
    AppCore *m_appCore;
    MpvController *m_mpv;
    InputManager *m_input;
    TvGuideBackend *m_guide;
    QPointer<QObject> m_root;

    QTcpServer *m_server;
    QHash<QTcpSocket *, QByteArray> m_buffers;

    QSet<QString> m_tokenHashes;
    QString m_code;
    QTimer m_codeTimer;
    int m_badTries = 0;
    qint64 m_lockedUntilMs = 0;

    int m_guideRev = 1;          // steps on every new schedule / rescan
    qint64 m_guideStartedMs = 0;
    QString m_guideError;
    QString m_guideScan;

signals:
    void pairingCodeChanged();
};
