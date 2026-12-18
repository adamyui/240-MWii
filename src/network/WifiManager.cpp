#include "WifiManager.h"

#include <QHash>
#include <QHostInfo>
#include <QPointer>
#include <QProcess>
#include <QStandardPaths>
#include <QVariantMap>
#include <algorithm>
#include <memory>

WifiManager::WifiManager(QObject *parent) : QObject(parent) {
    if (QStandardPaths::findExecutable(QStringLiteral("nmcli")).isEmpty()) {
        qInfo("[WifiManager] nmcli not found: Wi-Fi settings hidden");
        return;
    }
    m_poll.setInterval(5000);
    connect(&m_poll, &QTimer::timeout, this, &WifiManager::refresh);
    m_poll.start();
    refresh();
}

// ── nmcli plumbing ──────────────────────────────────────────────────────────

void WifiManager::nmcli(const QStringList &args, Done done, int timeoutMs) {
    auto *p = new QProcess(this);
    p->setProgram(QStringLiteral("nmcli"));
    p->setArguments(args);
    auto finished = std::make_shared<bool>(false);
    auto *timer = new QTimer(p);
    timer->setSingleShot(true);
    connect(timer, &QTimer::timeout, p, [p, finished, done]() {
        if (*finished) return;
        *finished = true;
        p->kill();
        done(-1, QString(), QStringLiteral("Timed out"));
        p->deleteLater();
    });
    connect(p, &QProcess::finished, this, [p, finished, done](int code, QProcess::ExitStatus st) {
        if (*finished) return;
        *finished = true;
        const QString out = QString::fromUtf8(p->readAllStandardOutput());
        const QString err = QString::fromUtf8(p->readAllStandardError());
        done(st == QProcess::NormalExit ? code : -1, out, err);
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [p, finished, done](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart || *finished) return;
        *finished = true;
        done(-1, QString(), QStringLiteral("nmcli failed to start"));
        p->deleteLater();
    });
    timer->start(timeoutMs);
    p->start();
}

// One line of `nmcli -t` output: fields split on ':', with "\:" and "\\"
// standing for a literal colon and backslash.
QStringList WifiManager::splitTerse(const QString &line) {
    QStringList out;
    QString cur;
    for (int i = 0; i < line.size(); ++i) {
        const QChar c = line[i];
        if (c == QLatin1Char('\\') && i + 1 < line.size()) { cur += line[++i]; continue; }
        if (c == QLatin1Char(':')) { out << cur; cur.clear(); continue; }
        cur += c;
    }
    out << cur;
    return out;
}

// nmcli's error text → something short for the screen.
QString WifiManager::friendlyError(const QString &err) {
    const QString e = err.trimmed();
    if (e.contains(QLatin1String("Secrets were required"), Qt::CaseInsensitive)
        || e.contains(QLatin1String("802-1x"), Qt::CaseInsensitive)
        || e.contains(QLatin1String("psk"), Qt::CaseInsensitive))
        return QStringLiteral("Wrong password?");
    if (e.contains(QLatin1String("Not authorized"), Qt::CaseInsensitive)
        || e.contains(QLatin1String("Insufficient privileges"), Qt::CaseInsensitive))
        return QStringLiteral("Not allowed - re-run install-from-source.sh");
    if (e.contains(QLatin1String("No network with SSID"), Qt::CaseInsensitive))
        return QStringLiteral("Network not found - scan again");
    if (e.contains(QLatin1String("Timed out"), Qt::CaseInsensitive)
        || e.contains(QLatin1String("timeout"), Qt::CaseInsensitive))
        return QStringLiteral("Timed out - weak signal?");
    if (e.contains(QLatin1String("IP configuration"), Qt::CaseInsensitive))
        return QStringLiteral("Joined, but got no address from the router");
    QString line = e.section(QLatin1Char('\n'), 0, 0);
    line.remove(QStringLiteral("Error: "));
    return line.isEmpty() ? QStringLiteral("Failed") : line.left(60);
}

void WifiManager::setBusy(bool b) {
    if (m_busy == b) return;
    m_busy = b;
    emit busyChanged();
}

// ── Status ──────────────────────────────────────────────────────────────────

void WifiManager::refresh() {
    if (m_refreshing) return;
    m_refreshing = true;
    QPointer<WifiManager> self(this);
    nmcli({ "-t", "radio", "wifi" }, [self](int code, const QString &out, const QString &) {
        if (!self) return;
        const bool radio = code == 0 && out.trimmed() == QLatin1String("enabled");
        self->nmcli({ "-t", "-f", "DEVICE,TYPE,STATE", "device", "status" },
                    [self, radio](int code, const QString &out, const QString &) {
            if (!self) return;
            QString dev, state;
            if (code == 0) {
                for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                    const QStringList f = splitTerse(line);
                    if (f.size() >= 3 && f[1] == QLatin1String("wifi")) { dev = f[0]; state = f[2]; break; }
                }
            }
            const bool avail = !dev.isEmpty();
            const bool conn = state == QLatin1String("connected");
            const bool connecting = state.startsWith(QLatin1String("connecting"));
            if (!conn) {
                const bool changed = avail != self->m_available || radio != self->m_radioOn
                    || self->m_connected || connecting != self->m_connecting
                    || dev != self->m_device || self->m_signal != 0 || !self->m_ssid.isEmpty();
                self->m_available = avail; self->m_radioOn = radio; self->m_connected = false;
                self->m_connecting = connecting; self->m_device = dev;
                self->m_signal = 0; self->m_ssid.clear();
                self->m_refreshing = false;
                if (changed) emit self->statusChanged();
                return;
            }
            // Connected: the network and its strength from the cached scan.
            self->nmcli({ "-t", "-f", "IN-USE,SSID,SIGNAL", "device", "wifi", "list", "--rescan", "no" },
                        [self, radio, dev](int code, const QString &out, const QString &) {
                if (!self) return;
                QString ssid; int sig = 0;
                if (code == 0) {
                    for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                        const QStringList f = splitTerse(line);
                        if (f.size() >= 3 && f[0].trimmed() == QLatin1String("*")) {
                            ssid = f[1]; sig = f[2].toInt(); break;
                        }
                    }
                }
                const bool changed = !self->m_available || radio != self->m_radioOn
                    || !self->m_connected || self->m_connecting || dev != self->m_device
                    || sig != self->m_signal || ssid != self->m_ssid;
                self->m_available = true; self->m_radioOn = radio; self->m_connected = true;
                self->m_connecting = false; self->m_device = dev;
                self->m_signal = sig; self->m_ssid = ssid;
                self->m_refreshing = false;
                if (changed) emit self->statusChanged();
            });
        });
    });
}

// ── Connection check ────────────────────────────────────────────────────────

void WifiManager::checkConnection() {
    if (!m_available || m_checking || m_device.isEmpty()) return;
    m_checking = true;
    QPointer<WifiManager> self(this);
    nmcli({ "-t", "-f", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", "device", "show", m_device },
          [self](int code, const QString &out, const QString &) {
        if (!self) return;
        auto r = std::make_shared<QVariantMap>();
        QString ip, gw, dns;
        if (code == 0) {
            for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                const int c = line.indexOf(QLatin1Char(':'));
                if (c < 0) continue;
                const QString key = line.left(c), val = line.mid(c + 1).trimmed();
                if (key.startsWith(QLatin1String("IP4.ADDRESS")) && ip.isEmpty()) ip = val.section(QLatin1Char('/'), 0, 0);
                else if (key == QLatin1String("IP4.GATEWAY")) gw = val;
                else if (key.startsWith(QLatin1String("IP4.DNS")) && dns.isEmpty()) dns = val;
            }
        }
        (*r)[QStringLiteral("ip")] = ip;
        (*r)[QStringLiteral("gateway")] = gw;
        (*r)[QStringLiteral("dns")] = dns;
        qInfo("[WifiManager] check: ip %s gateway %s dns %s", qPrintable(ip), qPrintable(gw), qPrintable(dns));

        // Three tests at once; report when all are in.
        auto left = std::make_shared<int>(3);
        auto done = [self, r, left](const char *key, bool ok) {
            if (!self) return;
            (*r)[QString::fromLatin1(key)] = ok;
            qInfo("[WifiManager] check: %s %s", key, ok ? "ok" : "FAILED");
            if (--*left) return;
            self->m_checking = false;
            emit self->checkFinished(*r);
        };
        auto ping = [self, done](const QString &host, const char *key) {
            if (host.isEmpty()) { done(key, false); return; }
            auto *p = new QProcess(self);
            QObject::connect(p, &QProcess::finished, self, [p, done, key](int c, QProcess::ExitStatus st) {
                done(key, st == QProcess::NormalExit && c == 0);
                p->deleteLater();
            });
            QObject::connect(p, &QProcess::errorOccurred, self, [p, done, key](QProcess::ProcessError e) {
                if (e != QProcess::FailedToStart) return;
                done(key, false);
                p->deleteLater();
            });
            p->start(QStringLiteral("ping"), { "-c", "2", "-W", "2", host });
        };
        ping(gw, "router");
        ping(QStringLiteral("1.1.1.1"), "internet");
        QHostInfo::lookupHost(QStringLiteral("deb.debian.org"), self.data(), [done](const QHostInfo &h) {
            done("names", h.error() == QHostInfo::NoError && !h.addresses().isEmpty());
        });
    });
}

// ── Saved networks ──────────────────────────────────────────────────────────

void WifiManager::loadKnown(std::function<void()> then) {
    QPointer<WifiManager> self(this);
    nmcli({ "-t", "-f", "UUID,TYPE", "connection", "show" },
          [self, then](int code, const QString &out, const QString &) {
        if (!self) return;
        QStringList uuids;
        if (code == 0) {
            for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                const QStringList f = splitTerse(line);
                if (f.size() >= 2 && f[1] == QLatin1String("802-11-wireless")) uuids << f[0];
            }
        }
        // Each profile's SSID (its name may differ, e.g. "preconfigured").
        auto known = std::make_shared<QMultiHash<QString, QString>>();
        auto left = std::make_shared<int>(int(uuids.size()));
        if (uuids.isEmpty()) { self->m_known.clear(); then(); return; }
        for (const QString &u : uuids) {
            self->nmcli({ "-g", "802-11-wireless.ssid", "connection", "show", "uuid", u },
                        [self, then, known, left, u](int code, const QString &out, const QString &) {
                if (!self) return;
                if (code == 0) {
                    const QStringList f = splitTerse(out.trimmed());
                    if (!f.isEmpty() && !f.join(QLatin1Char(':')).isEmpty())
                        known->insert(f.join(QLatin1Char(':')), u);
                }
                if (--*left == 0) { self->m_known = *known; then(); }
            });
        }
    });
}

// ── Scan ────────────────────────────────────────────────────────────────────

void WifiManager::scan() {
    if (!m_available || m_scanning) return;
    m_scanning = true;
    emit networksChanged();
    QPointer<WifiManager> self(this);
    loadKnown([self]() {
        if (!self) return;
        self->nmcli({ "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "device", "wifi", "list", "--rescan", "yes" },
                    [self](int code, const QString &out, const QString &) {
            if (!self) return;
            QHash<QString, QVariantMap> best;
            if (code == 0) {
                for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                    const QStringList f = splitTerse(line);
                    if (f.size() < 4 || f[1].isEmpty()) continue;   // hidden networks
                    const bool active = f[0].trimmed() == QLatin1String("*");
                    const int sig = f[2].toInt();
                    const QString sec = f[3].trimmed();
                    auto it = best.find(f[1]);
                    if (it != best.end()) {
                        if (active) it->insert(QStringLiteral("active"), true);
                        if (it->value(QStringLiteral("signal")).toInt() >= sig) continue;
                    }
                    QVariantMap n;
                    n[QStringLiteral("ssid")] = f[1];
                    n[QStringLiteral("signal")] = sig;
                    n[QStringLiteral("security")] = sec;
                    n[QStringLiteral("secure")] = !sec.isEmpty() && sec != QLatin1String("--");
                    n[QStringLiteral("active")] = active || (it != best.end()
                                                  && it->value(QStringLiteral("active")).toBool());
                    n[QStringLiteral("known")] = self->m_known.contains(f[1]);
                    best.insert(f[1], n);
                }
            }
            QList<QVariantMap> list = best.values();
            std::sort(list.begin(), list.end(), [](const QVariantMap &a, const QVariantMap &b) {
                const bool aa = a.value(QStringLiteral("active")).toBool();
                const bool ba = b.value(QStringLiteral("active")).toBool();
                if (aa != ba) return aa;
                const int as = a.value(QStringLiteral("signal")).toInt();
                const int bs = b.value(QStringLiteral("signal")).toInt();
                if (as != bs) return as > bs;
                return a.value(QStringLiteral("ssid")).toString().compare(
                           b.value(QStringLiteral("ssid")).toString(), Qt::CaseInsensitive) < 0;
            });
            self->m_networks.clear();
            for (const QVariantMap &n : list) self->m_networks << n;
            self->m_scanning = false;
            emit self->networksChanged();
            self->refresh();
        }, 30000);
    });
}

// ── Actions ─────────────────────────────────────────────────────────────────

void WifiManager::connectTo(const QString &ssid, const QString &password) {
    if (!m_available || m_busy || ssid.isEmpty()) return;
    setBusy(true);
    QPointer<WifiManager> self(this);
    auto finish = [self, ssid](int code, const QString &out, const QString &err) {
        if (!self) return;
        self->setBusy(false);
        const bool ok = code == 0;
        qInfo("[WifiManager] connect to '%s': %s", qPrintable(ssid),
              ok ? "ok" : qPrintable((err + out).trimmed()));
        emit self->connectFinished(ok, ok ? QStringLiteral("Connected to ") + ssid
                                          : friendlyError(err.isEmpty() ? out : err));
        self->refresh();
        self->scan();
    };
    loadKnown([self, ssid, password, finish]() {
        if (!self) return;
        const QStringList uuids = self->m_known.values(ssid);
        if (password.isEmpty() && !uuids.isEmpty()) {
            // Saved: bring its profile up.
            self->nmcli({ "--wait", "40", "connection", "up", "uuid", uuids.first() }, finish, 50000);
            return;
        }
        // New (or a new password): drop old profiles for it, then join.
        auto join = [self, ssid, password, finish]() {
            if (!self) return;
            QStringList args = { "--wait", "40", "device", "wifi", "connect", ssid };
            if (!password.isEmpty()) args << "password" << password;
            if (!self->m_device.isEmpty()) args << "ifname" << self->m_device;
            self->nmcli(args, finish, 50000);
        };
        if (uuids.isEmpty() || password.isEmpty()) { join(); return; }
        auto left = std::make_shared<int>(int(uuids.size()));
        for (const QString &u : uuids)
            self->nmcli({ "connection", "delete", "uuid", u },
                        [left, join](int, const QString &, const QString &) {
                if (--*left == 0) join();
            });
    });
}

void WifiManager::disconnectWifi() {
    if (!m_available || m_device.isEmpty() || m_busy) return;
    setBusy(true);
    QPointer<WifiManager> self(this);
    nmcli({ "device", "disconnect", m_device }, [self](int code, const QString &out, const QString &err) {
        if (!self) return;
        self->setBusy(false);
        emit self->actionFinished(code == 0, code == 0 ? QStringLiteral("Disconnected")
                                                       : friendlyError(err.isEmpty() ? out : err));
        self->refresh();
        self->scan();
    });
}

void WifiManager::forget(const QString &ssid) {
    if (!m_available || m_busy) return;
    setBusy(true);
    QPointer<WifiManager> self(this);
    loadKnown([self, ssid]() {
        if (!self) return;
        const QStringList uuids = self->m_known.values(ssid);
        if (uuids.isEmpty()) {
            self->setBusy(false);
            emit self->actionFinished(true, QStringLiteral("Nothing saved for ") + ssid);
            return;
        }
        auto left = std::make_shared<int>(int(uuids.size()));
        auto okAll = std::make_shared<bool>(true);
        for (const QString &u : uuids)
            self->nmcli({ "connection", "delete", "uuid", u },
                        [self, ssid, left, okAll](int code, const QString &, const QString &) {
                if (!self) return;
                if (code != 0) *okAll = false;
                if (--*left) return;
                self->setBusy(false);
                emit self->actionFinished(*okAll, *okAll ? QStringLiteral("Forgot ") + ssid
                                                         : QStringLiteral("Couldn't forget ") + ssid);
                self->refresh();
                self->scan();
            });
    });
}

void WifiManager::setRadio(bool on) {
    if (m_busy) return;
    setBusy(true);
    QPointer<WifiManager> self(this);
    nmcli({ "radio", "wifi", on ? "on" : "off" }, [self, on](int code, const QString &out, const QString &err) {
        if (!self) return;
        self->setBusy(false);
        emit self->actionFinished(code == 0, code == 0 ? (on ? QStringLiteral("Wi-Fi on") : QStringLiteral("Wi-Fi off"))
                                                       : friendlyError(err.isEmpty() ? out : err));
        self->refresh();
        if (on) QTimer::singleShot(3000, self.data(), [self]() { if (self) self->scan(); });
    });
}
