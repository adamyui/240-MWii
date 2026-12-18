#pragma once

#include <QHash>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

// 240-MWii: Wi-Fi status and networks, through NetworkManager's nmcli.
//
// Settings shows a pixel signal icon from `connected` / `signal`, and its
// Wi-Fi screen lists `networks` and joins them. Every nmcli call runs
// asynchronously, so a slow scan or connect never blocks the UI.
//
// Controlling NetworkManager from the app's service needs permission; the
// installer (install-from-source.sh) adds a polkit rule for the app's user.
// Without nmcli (macOS, a desktop without NetworkManager) `available` stays
// false and Settings hides all of it.
class WifiManager : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool available READ available NOTIFY statusChanged)
    Q_PROPERTY(bool radioOn READ radioOn NOTIFY statusChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY statusChanged)
    Q_PROPERTY(bool connecting READ connecting NOTIFY statusChanged)
    Q_PROPERTY(QString ssid READ ssid NOTIFY statusChanged)
    Q_PROPERTY(int signal READ signal NOTIFY statusChanged)
    Q_PROPERTY(QString device READ device NOTIFY statusChanged)
    Q_PROPERTY(bool scanning READ scanning NOTIFY networksChanged)
    Q_PROPERTY(QVariantList networks READ networks NOTIFY networksChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)

public:
    explicit WifiManager(QObject *parent = nullptr);

    bool available() const { return m_available; }
    bool radioOn() const { return m_radioOn; }
    bool connected() const { return m_connected; }
    bool connecting() const { return m_connecting; }
    QString ssid() const { return m_ssid; }
    int signal() const { return m_signal; }
    QString device() const { return m_device; }
    bool scanning() const { return m_scanning; }
    QVariantList networks() const { return m_networks; }
    bool busy() const { return m_busy; }

    // Status now (also refreshed every few seconds by itself).
    Q_INVOKABLE void refresh();
    // Look for networks; `networks` updates when done:
    //   [{ ssid, signal (0-100), secure (bool), security, active, known }]
    Q_INVOKABLE void scan();
    // Join a network. A password replaces any saved one; with none, a saved
    // network uses its saved password and an open one just connects.
    // Ends with connectFinished(ok, message).
    Q_INVOKABLE void connectTo(const QString &ssid, const QString &password);
    Q_INVOKABLE void disconnectWifi();
    // Delete the saved password / settings for a network.
    Q_INVOKABLE void forget(const QString &ssid);
    Q_INVOKABLE void setRadio(bool on);
    // Check the connection end to end; ends with checkFinished(result):
    //   { ip, gateway, dns, router, internet, names }
    // ip / gateway / dns: addresses ("" if none); router: the router answers
    // a ping; internet: 1.1.1.1 answers a ping; names: a name lookup works.
    Q_INVOKABLE void checkConnection();

signals:
    void statusChanged();
    void networksChanged();
    void busyChanged();
    void connectFinished(bool ok, const QString &message);
    void actionFinished(bool ok, const QString &message);
    void checkFinished(const QVariantMap &result);

private:
    using Done = std::function<void(int exitCode, const QString &out, const QString &err)>;
    void nmcli(const QStringList &args, Done done, int timeoutMs = 15000);
    static QStringList splitTerse(const QString &line);
    static QString friendlyError(const QString &err);
    void setBusy(bool b);
    // Saved Wi-Fi profiles: SSID → connection UUIDs. Then `then`.
    void loadKnown(std::function<void()> then);

    QTimer m_poll;
    bool m_available = false;
    bool m_radioOn = false;
    bool m_connected = false;
    bool m_connecting = false;
    QString m_ssid;
    int m_signal = 0;
    QString m_device;
    bool m_scanning = false;
    bool m_busy = false;
    bool m_refreshing = false;
    bool m_checking = false;
    QVariantList m_networks;
    QMultiHash<QString, QString> m_known;     // SSID → UUID
};
