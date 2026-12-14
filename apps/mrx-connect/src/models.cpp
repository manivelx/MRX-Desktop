#include "models.h"
#include <algorithm>

// ---- DeviceModel ----------------------------------------------------------
QHash<int, QByteArray> DeviceModel::roleNames() const
{
    return {{IdRole, "id"}, {NameRole, "name"}, {TypeRole, "type"}, {ReachableRole, "reachable"},
            {PairedRole, "paired"}, {PairRequestedRole, "pairRequested"},
            {PairRequestedByPeerRole, "pairRequestedByPeer"}, {BatteryRole, "battery"},
            {ChargingRole, "charging"}, {CellTypeRole, "cellType"}, {CellStrengthRole, "cellStrength"},
            {StateRole, "state"}};
}

static QString stateOf(const DeviceInfo &d)
{
    if (d.pairRequestedByPeer) return QStringLiteral("incoming");
    if (d.pairRequested) return QStringLiteral("requested");
    if (d.paired) return d.reachable ? QStringLiteral("connected") : QStringLiteral("offline");
    return QStringLiteral("available");
}

QVariant DeviceModel::data(const QModelIndex &i, int role) const
{
    if (!i.isValid() || i.row() >= m_items.size()) return {};
    const DeviceInfo &d = m_items.at(i.row());
    switch (role) {
    case IdRole: return d.id;
    case NameRole: return d.name;
    case TypeRole: return d.type;
    case ReachableRole: return d.reachable;
    case PairedRole: return d.paired;
    case PairRequestedRole: return d.pairRequested;
    case PairRequestedByPeerRole: return d.pairRequestedByPeer;
    case BatteryRole: return d.battery;
    case ChargingRole: return d.charging;
    case CellTypeRole: return d.cellType;
    case CellStrengthRole: return d.cellStrength;
    case StateRole: return stateOf(d);
    }
    return {};
}

int DeviceModel::indexOf(const QString &id) const
{
    for (int i = 0; i < m_items.size(); ++i)
        if (m_items.at(i).id == id) return i;
    return -1;
}

const DeviceInfo *DeviceModel::find(const QString &id) const
{
    const int i = indexOf(id);
    return i < 0 ? nullptr : &m_items.at(i);
}

// Connected devices first, then offline paired ones, then the rest; names break ties.
static int rank(const DeviceInfo &d)
{
    if (d.paired && d.reachable) return 0;
    if (d.pairRequestedByPeer) return 1;
    if (d.paired) return 2;
    return 3;
}

// Reorders with row moves, never a model reset, so the list does not rebuild (and flicker).
void DeviceModel::reorder()
{
    QList<DeviceInfo> sorted = m_items;
    std::stable_sort(sorted.begin(), sorted.end(), [](const DeviceInfo &a, const DeviceInfo &b) {
        if (rank(a) != rank(b)) return rank(a) < rank(b);
        return a.name.toLower() < b.name.toLower();
    });
    for (int i = 0; i < sorted.size(); ++i) {
        if (m_items[i].id == sorted[i].id) continue;
        int j = i + 1;
        while (j < m_items.size() && m_items[j].id != sorted[i].id) ++j;
        if (j >= m_items.size()) break;
        beginMoveRows({}, j, j, {}, i);
        m_items.move(j, i);
        endMoveRows();
    }
}

bool DeviceModel::upsert(const DeviceInfo &d)
{
    const int old = indexOf(d.id);
    if (old >= 0) {
        if (m_items[old] == d) return false;
        m_items[old] = d;
        emit dataChanged(index(old), index(old));
    } else {
        beginInsertRows({}, m_items.size(), m_items.size());
        m_items.append(d);
        endInsertRows();
    }
    reorder();
    return true;
}

void DeviceModel::remove(const QString &id)
{
    const int i = indexOf(id);
    if (i < 0) return;
    beginRemoveRows({}, i, i);
    m_items.removeAt(i);
    endRemoveRows();
}

void DeviceModel::retain(const QStringList &ids)
{
    for (const QString &id : this->ids())
        if (!ids.contains(id)) remove(id);
}

void DeviceModel::clear()
{
    beginResetModel();
    m_items.clear();
    endResetModel();
}

QStringList DeviceModel::ids() const
{
    QStringList out;
    for (const DeviceInfo &d : m_items) out << d.id;
    return out;
}

QVariantMap DeviceModel::toMap(const QString &id) const
{
    const DeviceInfo *d = find(id);
    if (!d) return {};
    return {{"id", d->id}, {"name", d->name}, {"type", d->type}, {"reachable", d->reachable},
            {"paired", d->paired}, {"pairRequested", d->pairRequested},
            {"pairRequestedByPeer", d->pairRequestedByPeer}, {"battery", d->battery},
            {"charging", d->charging}, {"cellType", d->cellType}, {"cellStrength", d->cellStrength},
            {"plugins", d->plugins}, {"supported", d->supported}, {"sims", d->sims}, {"state", stateOf(*d)}};
}

// ---- NotificationModel ------------------------------------------------------
QHash<int, QByteArray> NotificationModel::roleNames() const
{
    return {{IdRole, "publicId"}, {AppRole, "appName"}, {TitleRole, "title"}, {TextRole, "text"},
            {ReplyIdRole, "replyId"}, {DismissableRole, "dismissable"}};
}

QVariant NotificationModel::data(const QModelIndex &i, int role) const
{
    if (!i.isValid() || i.row() >= m_items.size()) return {};
    const NotificationInfo &n = m_items.at(i.row());
    switch (role) {
    case IdRole: return n.publicId;
    case AppRole: return n.appName;
    case TitleRole: return n.title.isEmpty() ? n.ticker : n.title;
    case TextRole: return n.text;
    case ReplyIdRole: return n.replyId;
    case DismissableRole: return n.dismissable;
    }
    return {};
}

void NotificationModel::setAll(const QList<NotificationInfo> &items)
{
    if (items == m_items) return;
    beginResetModel();
    m_items = items;
    endResetModel();
    emit countChanged();
}

void NotificationModel::upsert(const NotificationInfo &n)
{
    for (int i = 0; i < m_items.size(); ++i) {
        if (m_items[i].publicId == n.publicId) {
            if (m_items[i] == n) return;
            m_items[i] = n;
            emit dataChanged(index(i), index(i));
            return;
        }
    }
    beginInsertRows({}, 0, 0);
    m_items.prepend(n);
    endInsertRows();
    emit countChanged();
}

void NotificationModel::remove(const QString &publicId)
{
    for (int i = 0; i < m_items.size(); ++i) {
        if (m_items[i].publicId == publicId) {
            beginRemoveRows({}, i, i);
            m_items.removeAt(i);
            endRemoveRows();
            emit countChanged();
            return;
        }
    }
}

// ---- CommandModel -----------------------------------------------------------
QHash<int, QByteArray> CommandModel::roleNames() const
{
    return {{KeyRole, "key"}, {NameRole, "name"}, {CommandRole, "command"}};
}

QVariant CommandModel::data(const QModelIndex &i, int role) const
{
    if (!i.isValid() || i.row() >= m_items.size()) return {};
    const CommandInfo &c = m_items.at(i.row());
    switch (role) {
    case KeyRole: return c.key;
    case NameRole: return c.name;
    case CommandRole: return c.command;
    }
    return {};
}

void CommandModel::setAll(const QList<CommandInfo> &items)
{
    if (items == m_items) return;
    beginResetModel();
    m_items = items;
    endResetModel();
    emit countChanged();
}
