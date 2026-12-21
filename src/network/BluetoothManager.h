#pragma once

#include <QObject>
#include <QSet>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <functional>

class QProcess;

// 240-MWii: Bluetooth on/off, pairing and paired devices, through BlueZ's
// bluetoothctl (like WifiManager with nmcli).
//
// Settings shows a Bluetooth row next to Wi-Fi; its screen turns Bluetooth
// on and off, scans for devices in pairing mode and lists them with the
// paired ones. Pairing uses the NoInputNoOutput agent ("just works"), which
// suits controllers, headphones, speakers and remotes; a device that wants a
// code typed in can't pair from here. A new pairing is also trusted (so it
// reconnects by itself) and connected.
//
// Every bluetoothctl call runs asynchronously. Talking to BlueZ needs the
// "bluetooth" group, which the installer adds the app's user to. Without
// bluetoothctl or an adapter (disabled in config.txt, say) `available`
// stays false and Settings hides it.
class BluetoothManager : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool available READ available NOTIFY statusChanged)
    Q_PROPERTY(bool powered READ powered NOTIFY statusChanged)
    Q_PROPERTY(bool scanning READ scanning NOTIFY statusChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY statusChanged)
    // Names of the connected devices.
    Q_PROPERTY(QStringList connectedNames READ connectedNames NOTIFY statusChanged)
    // [{ mac, name, paired, connected }]: connected first, then paired, then
    // the rest found by a scan (unnamed ones left out), by name.
    Q_PROPERTY(QVariantList devices READ devices NOTIFY devicesChanged)

public:
    explicit BluetoothManager(QObject *parent = nullptr);
    ~BluetoothManager() override;

    bool available() const { return m_available; }
    bool powered() const { return m_powered; }
    bool scanning() const { return m_scanProc != nullptr; }
    bool busy() const { return m_busy; }
    QStringList connectedNames() const { return m_connectedNames; }
    QVariantList devices() const { return m_devices; }

    // Status and the device list now (also refreshed every few seconds).
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void setPowered(bool on);
    // Look for devices in pairing mode for ~30 s; the list fills in as they
    // turn up.
    Q_INVOKABLE void scan();
    Q_INVOKABLE void stopScan();
    // Pair, trust and connect a new device; actionFinished(ok, message).
    Q_INVOKABLE void pair(const QString &mac);
    Q_INVOKABLE void connectDevice(const QString &mac);
    Q_INVOKABLE void disconnectDevice(const QString &mac);
    // Unpair and drop the device.
    Q_INVOKABLE void forget(const QString &mac);

signals:
    void statusChanged();
    void devicesChanged();
    void actionFinished(bool ok, const QString &message);

private:
    using Done = std::function<void(int exitCode, const QString &out)>;
    void btctl(const QStringList &args, Done done, int timeoutMs = 10000);
    // Devices as "MAC → name" from `bluetoothctl devices [filter]` output.
    static QList<QPair<QString, QString>> parseDevices(const QString &out);
    static QString clean(const QString &out);           // without colour codes
    static QString friendlyError(const QString &out);
    QString nameOf(const QString &mac) const;
    void setBusy(bool b);

    QTimer m_poll;
    bool m_available = false;
    bool m_powered = false;
    bool m_busy = false;
    bool m_refreshing = false;
    QProcess *m_scanProc = nullptr;
    QStringList m_connectedNames;
    QVariantList m_devices;
};
