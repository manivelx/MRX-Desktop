#pragma once
#include <QAbstractListModel>
#include <QVariantMap>

struct DeviceInfo {
    QString id, name, type, iconName;
    bool reachable = false, paired = false, pairRequested = false, pairRequestedByPeer = false;
    int battery = -1;            // percent, -1 when unknown
    bool charging = false;
    QString cellType;
    int cellStrength = -1;       // 0..4, -1 when unknown
    QStringList plugins;         // loaded plugins
    QStringList supported;       // plugins the device advertises
    QVariantList sims;           // one entry per SIM: {name, type, strength}
    bool operator==(const DeviceInfo &o) const {
        return id == o.id && name == o.name && type == o.type && iconName == o.iconName && reachable == o.reachable
            && paired == o.paired && pairRequested == o.pairRequested && pairRequestedByPeer == o.pairRequestedByPeer
            && battery == o.battery && charging == o.charging && cellType == o.cellType && cellStrength == o.cellStrength
            && plugins == o.plugins && supported == o.supported && sims == o.sims;
    }
};

class DeviceModel : public QAbstractListModel {
    Q_OBJECT
public:
    enum Roles { IdRole = Qt::UserRole + 1, NameRole, TypeRole, ReachableRole, PairedRole,
                 PairRequestedRole, PairRequestedByPeerRole, BatteryRole, ChargingRole,
                 CellTypeRole, CellStrengthRole, StateRole };
    explicit DeviceModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : m_items.size(); }
    QVariant data(const QModelIndex &i, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int indexOf(const QString &id) const;
    const DeviceInfo *find(const QString &id) const;
    bool upsert(const DeviceInfo &d);   // true when something actually changed
    void remove(const QString &id);
    void retain(const QStringList &ids);
    void clear();
    QStringList ids() const;
    QVariantMap toMap(const QString &id) const;

private:
    void reorder();
    QList<DeviceInfo> m_items;
};

struct NotificationInfo {
    QString publicId, appName, title, text, ticker, replyId;
    bool dismissable = true, silent = false;
    bool operator==(const NotificationInfo &o) const {
        return publicId == o.publicId && appName == o.appName && title == o.title && text == o.text
            && ticker == o.ticker && replyId == o.replyId && dismissable == o.dismissable && silent == o.silent;
    }
};

class NotificationModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
public:
    enum Roles { IdRole = Qt::UserRole + 1, AppRole, TitleRole, TextRole, ReplyIdRole, DismissableRole };
    explicit NotificationModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : m_items.size(); }
    QVariant data(const QModelIndex &i, int role) const override;
    QHash<int, QByteArray> roleNames() const override;
    void setAll(const QList<NotificationInfo> &items);
    void upsert(const NotificationInfo &n);
    void remove(const QString &publicId);
    void clear() { setAll({}); }
signals:
    void countChanged();
private:
    QList<NotificationInfo> m_items;
};

struct CommandInfo { QString key, name, command; bool operator==(const CommandInfo &o) const { return key == o.key && name == o.name && command == o.command; } };

class CommandModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
public:
    enum Roles { KeyRole = Qt::UserRole + 1, NameRole, CommandRole };
    explicit CommandModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : m_items.size(); }
    QVariant data(const QModelIndex &i, int role) const override;
    QHash<int, QByteArray> roleNames() const override;
    void setAll(const QList<CommandInfo> &items);
signals:
    void countChanged();
private:
    QList<CommandInfo> m_items;
};
