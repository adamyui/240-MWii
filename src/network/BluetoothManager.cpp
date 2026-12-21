#include "BluetoothManager.h"

#include <QCollator>
#include <QHash>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QVariantMap>
#include <algorithm>
#include <memory>

static const int kScanSec = 30;

BluetoothManager::BluetoothManager(QObject *parent) : QObject(parent) {
    if (QStandardPaths::findExecutable(QStringLiteral("bluetoothctl")).isEmpty()) {
        qInfo("[Bluetooth] bluetoothctl not found: Bluetooth settings hidden");
        return;
    }
    m_poll.setInterval(6000);
    connect(&m_poll, &QTimer::timeout, this, &BluetoothManager::refresh);
    m_poll.start();
    refresh();
}

BluetoothManager::~BluetoothManager() {
    if (m_scanProc) {
        m_scanProc->disconnect(this);
        m_scanProc->kill();
        m_scanProc->waitForFinished(500);
    }
}

// ── bluetoothctl plumbing ───────────────────────────────────────────────────

void BluetoothManager::btctl(const QStringList &args, Done done, int timeoutMs) {
    auto *p = new QProcess(this);
    p->setProgram(QStringLiteral("bluetoothctl"));
    p->setArguments(args);
    p->setProcessChannelMode(QProcess::MergedChannels);
    p->setStandardInputFile(QProcess::nullDevice());   // never waits for a typed answer
    auto finished = std::make_shared<bool>(false);
    auto *timer = new QTimer(p);
    timer->setSingleShot(true);
    connect(timer, &QTimer::timeout, p, [p, finished, done]() {
        if (*finished) return;
        *finished = true;
        const QString out = clean(QString::fromUtf8(p->readAll()));
        p->kill();
        done(-1, out + QStringLiteral("\nTimed out"));
        p->deleteLater();
    });
    connect(p, &QProcess::finished, this, [p, finished, done](int code, QProcess::ExitStatus st) {
        if (*finished) return;
        *finished = true;
        done(st == QProcess::NormalExit ? code : -1, clean(QString::fromUtf8(p->readAll())));
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [p, finished, done](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart || *finished) return;
        *finished = true;
        done(-1, QStringLiteral("bluetoothctl failed to start"));
        p->deleteLater();
    });
    timer->start(timeoutMs);
    p->start();
}

// bluetoothctl colours its output, and may echo a prompt: strip both.
QString BluetoothManager::clean(const QString &out) {
    static const QRegularExpression ansi(QStringLiteral("\\x1B\\[[0-9;?]*[A-Za-z]|\\x01|\\x02"));
    QString s = out;
    s.remove(ansi);
    return s;
}

QList<QPair<QString, QString>> BluetoothManager::parseDevices(const QString &out) {
    static const QRegularExpression re(
        QStringLiteral("Device ([0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5}) ?(.*)$"));
    QList<QPair<QString, QString>> list;
    for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
        // "[NEW] Device …" from a scan, or a plain "Device …" line.
        if (line.contains(QLatin1String("[DEL]"))) continue;
        const QRegularExpressionMatch m = re.match(line.trimmed());
        if (m.hasMatch())
            list << qMakePair(m.captured(1).toUpper(), m.captured(2).trimmed());
    }
    return list;
}

QString BluetoothManager::friendlyError(const QString &out) {
    const QString e = out;
    auto has = [&e](const char *s) { return e.contains(QLatin1String(s), Qt::CaseInsensitive); };
    if (has("Access denied") || has("Not authorized") || has("AccessDenied"))
        return QStringLiteral("Not allowed - re-run install-from-source.sh");
    if (has("not available") || has("DoesNotExist"))
        return QStringLiteral("Not found - put it in pairing mode and scan again");
    if (has("AuthenticationFailed") || has("AuthenticationCanceled") || has("AuthenticationRejected"))
        return QStringLiteral("Pairing failed - is it in pairing mode?");
    if (has("Blocked") || has("NotReady") || has("Not Ready"))
        return QStringLiteral("Bluetooth is off or blocked");
    if (has("page-timeout") || has("ConnectionAttemptFailed") || has("Timed out") || has("timeout"))
        return QStringLiteral("Couldn't reach it - is it on and nearby?");
    if (has("profile-unavailable") || has("NotAvailable"))
        return QStringLiteral("Paired, but it has nothing to connect here");
    if (has("No default controller"))
        return QStringLiteral("No Bluetooth adapter");
    // The last line that says "Failed …", else the last line.
    const QStringList lines = e.split(QLatin1Char('\n'), Qt::SkipEmptyParts);
    for (int i = int(lines.size()) - 1; i >= 0; --i)
        if (lines[i].contains(QLatin1String("Fail"), Qt::CaseInsensitive))
            return lines[i].trimmed().left(60);
    return lines.isEmpty() ? QStringLiteral("Failed") : lines.last().trimmed().left(60);
}

void BluetoothManager::setBusy(bool b) {
    if (m_busy == b) return;
    m_busy = b;
    emit statusChanged();
}

QString BluetoothManager::nameOf(const QString &mac) const {
    for (const QVariant &v : m_devices) {
        const QVariantMap d = v.toMap();
        if (d.value("mac").toString() == mac) return d.value("name").toString();
    }
    return mac;
}

// ── Status ──────────────────────────────────────────────────────────────────

void BluetoothManager::refresh() {
    if (m_refreshing) return;
    m_refreshing = true;
    QPointer<BluetoothManager> self(this);
    btctl({ "show" }, [self](int, const QString &out) {
        if (!self) return;
        const bool avail = out.contains(QLatin1String("Controller "))
                           && !out.contains(QLatin1String("No default controller"));
        const bool powered = out.contains(QLatin1String("Powered: yes"));
        if (!avail) {
            const bool changed = self->m_available || self->m_powered
                                 || !self->m_connectedNames.isEmpty() || !self->m_devices.isEmpty();
            self->m_available = false;
            self->m_powered = false;
            self->m_connectedNames.clear();
            self->m_devices.clear();
            self->m_refreshing = false;
            if (changed) { emit self->statusChanged(); emit self->devicesChanged(); }
            return;
        }
        // Every device BlueZ knows (paired ones and any a scan just found),
        // then which are paired and which connected.
        self->btctl({ "devices" }, [self, powered](int, const QString &all) {
            if (!self) return;
            self->btctl({ "devices", "Paired" }, [self, powered, all](int, const QString &pairedOut) {
                if (!self) return;
                self->btctl({ "devices", "Connected" }, [self, powered, all, pairedOut](int, const QString &connOut) {
                    if (!self) return;
                    QSet<QString> paired, connected;
                    for (const auto &d : parseDevices(pairedOut)) paired.insert(d.first);
                    for (const auto &d : parseDevices(connOut)) connected.insert(d.first);
                    static const QRegularExpression macName(
                        QStringLiteral("^[0-9A-Fa-f]{2}([-:][0-9A-Fa-f]{2}){5}$"));
                    QVariantList list;
                    QStringList names;
                    for (const auto &d : parseDevices(all)) {
                        const bool isPaired = paired.contains(d.first);
                        const bool isConn = connected.contains(d.first);
                        // Nameless devices found by a scan are mostly phones
                        // and beacons nearby: leave them out.
                        const bool nameless = d.second.isEmpty() || macName.match(d.second).hasMatch();
                        if (nameless && !isPaired && !isConn) continue;
                        const QString name = nameless ? d.first : d.second;
                        list << QVariantMap{ { "mac", d.first }, { "name", name },
                                             { "paired", isPaired }, { "connected", isConn } };
                        if (isConn) names << name;
                    }
                    QCollator coll;
                    coll.setNumericMode(true);
                    coll.setCaseSensitivity(Qt::CaseInsensitive);
                    std::stable_sort(list.begin(), list.end(), [&coll](const QVariant &a, const QVariant &b) {
                        const QVariantMap x = a.toMap(), y = b.toMap();
                        const int rx = x.value("connected").toBool() ? 0 : x.value("paired").toBool() ? 1 : 2;
                        const int ry = y.value("connected").toBool() ? 0 : y.value("paired").toBool() ? 1 : 2;
                        if (rx != ry) return rx < ry;
                        return coll.compare(x.value("name").toString(), y.value("name").toString()) < 0;
                    });
                    const bool statusDiffers = !self->m_available || powered != self->m_powered
                                               || names != self->m_connectedNames;
                    const bool listChanged = list != self->m_devices;
                    self->m_available = true;
                    self->m_powered = powered;
                    self->m_connectedNames = names;
                    self->m_devices = list;
                    self->m_refreshing = false;
                    if (statusDiffers) emit self->statusChanged();
                    if (listChanged) emit self->devicesChanged();
                });
            });
        });
    });
}

// ── Actions ─────────────────────────────────────────────────────────────────

void BluetoothManager::setPowered(bool on) {
    if (!on) stopScan();
    setBusy(true);
    QPointer<BluetoothManager> self(this);
    btctl({ "power", on ? "on" : "off" }, [self, on](int, const QString &out) {
        if (!self) return;
        self->setBusy(false);
        const bool ok = out.contains(QLatin1String("succeeded"));
        emit self->actionFinished(ok, ok ? (on ? QStringLiteral("Bluetooth on") : QStringLiteral("Bluetooth off"))
                                         : friendlyError(out));
        self->refresh();
        if (ok && on) self->scan();
    });
}

void BluetoothManager::scan() {
    if (m_scanProc || !m_available) return;
    if (!m_powered) {
        emit actionFinished(false, QStringLiteral("Turn Bluetooth on first"));
        return;
    }
    // Discovery lasts as long as this bluetoothctl runs; the list is
    // refreshed every couple of seconds meanwhile.
    auto *p = new QProcess(this);
    m_scanProc = p;
    p->setProcessChannelMode(QProcess::MergedChannels);
    p->setStandardInputFile(QProcess::nullDevice());
    connect(p, &QProcess::readyRead, p, [p]() { p->readAll(); });   // not needed: devices lists them
    auto done = [this, p]() {
        if (m_scanProc != p) return;
        m_scanProc = nullptr;
        p->deleteLater();
        m_poll.setInterval(6000);
        emit statusChanged();
        refresh();
    };
    connect(p, &QProcess::finished, this, done);
    connect(p, &QProcess::errorOccurred, this, [done](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) done();
    });
    p->start(QStringLiteral("bluetoothctl"),
             { "--timeout", QString::number(kScanSec), "scan", "on" });
    m_poll.setInterval(2500);
    emit statusChanged();
}

void BluetoothManager::stopScan() {
    if (!m_scanProc) return;
    QProcess *p = m_scanProc;
    m_scanProc = nullptr;
    p->disconnect(this);
    p->terminate();           // discovery ends with the client
    QTimer::singleShot(1000, p, [p]() { p->kill(); });
    connect(p, &QProcess::finished, p, &QObject::deleteLater);
    m_poll.setInterval(6000);
    emit statusChanged();
}

void BluetoothManager::pair(const QString &mac) {
    if (m_busy) return;
    // Discovery running alongside makes some controllers fail to pair. Found
    // devices stay known for a while after it stops.
    stopScan();
    setBusy(true);
    const QString name = nameOf(mac);
    QPointer<BluetoothManager> self(this);
    btctl({ "--agent", "NoInputNoOutput", "--timeout", "30", "pair", mac },
          [self, mac, name](int, const QString &out) {
        if (!self) return;
        const bool paired = out.contains(QLatin1String("Pairing successful"))
                            || out.contains(QLatin1String("AlreadyExists"));
        if (!paired) {
            self->setBusy(false);
            emit self->actionFinished(false, friendlyError(out));
            self->refresh();
            return;
        }
        // Trusted, so it reconnects by itself (a controller switched on, say).
        self->btctl({ "trust", mac }, [self, mac, name](int, const QString &) {
            if (!self) return;
            self->btctl({ "--timeout", "20", "connect", mac }, [self, name](int, const QString &out) {
                if (!self) return;
                self->setBusy(false);
                const bool conn = out.contains(QLatin1String("Connection successful"))
                                  || out.contains(QLatin1String("AlreadyConnected"));
                emit self->actionFinished(true, conn ? QStringLiteral("Paired and connected: ") + name
                                                     : QStringLiteral("Paired: ") + name);
                self->refresh();
            }, 25000);
        });
    }, 35000);
}

void BluetoothManager::connectDevice(const QString &mac) {
    if (m_busy) return;
    stopScan();
    setBusy(true);
    const QString name = nameOf(mac);
    QPointer<BluetoothManager> self(this);
    btctl({ "--timeout", "20", "connect", mac }, [self, name](int, const QString &out) {
        if (!self) return;
        self->setBusy(false);
        const bool ok = out.contains(QLatin1String("Connection successful"))
                        || out.contains(QLatin1String("AlreadyConnected"));
        emit self->actionFinished(ok, ok ? QStringLiteral("Connected: ") + name : friendlyError(out));
        self->refresh();
    }, 25000);
}

void BluetoothManager::disconnectDevice(const QString &mac) {
    if (m_busy) return;
    setBusy(true);
    const QString name = nameOf(mac);
    QPointer<BluetoothManager> self(this);
    btctl({ "disconnect", mac }, [self, name](int, const QString &out) {
        if (!self) return;
        self->setBusy(false);
        const bool ok = out.contains(QLatin1String("Successful disconnected"))
                        || out.contains(QLatin1String("successful"), Qt::CaseInsensitive);
        emit self->actionFinished(ok, ok ? QStringLiteral("Disconnected: ") + name : friendlyError(out));
        self->refresh();
    });
}

void BluetoothManager::forget(const QString &mac) {
    if (m_busy) return;
    setBusy(true);
    const QString name = nameOf(mac);
    QPointer<BluetoothManager> self(this);
    btctl({ "remove", mac }, [self, name](int, const QString &out) {
        if (!self) return;
        self->setBusy(false);
        const bool ok = out.contains(QLatin1String("has been removed"));
        emit self->actionFinished(ok, ok ? QStringLiteral("Forgot ") + name : friendlyError(out));
        self->refresh();
    });
}
