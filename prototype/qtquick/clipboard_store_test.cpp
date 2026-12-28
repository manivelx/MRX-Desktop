#include "clipboard_store.h"

#include <QCoreApplication>
#include <QTemporaryDir>

#include <cstdio>

static int failures = 0;
#define CHECK(x) do { if (!(x)) { std::fprintf(stderr, "failed: %s (line %d)\n", #x, __LINE__); ++failures; } } while (0)

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QTemporaryDir dir;
    const QString live = dir.filePath(QStringLiteral("ram/history.json"));
    const QString disk = dir.filePath(QStringLiteral("ssd/history.json"));

    {
        ClipboardStore store(live, disk);
        CHECK(store.entries().isEmpty());
        CHECK(store.add(QStringLiteral("one")));
        CHECK(!store.add(QStringLiteral("one"))); // the newest repeated
        CHECK(!store.add(QStringLiteral("   "))); // blank
        // 150 copies fill the list to its cap; nothing touches the SSD file.
        for (int i = 0; i < 150; ++i)
            store.add(QStringLiteral("item %1").arg(i));
        CHECK(store.entries().size() == ClipboardStore::kMaximumEntries);
        CHECK(store.entries().first() == QLatin1String("item 149"));
        CHECK(!store.entries().contains(QStringLiteral("one"))); // the oldest was dropped
        CHECK(QFile::exists(live));
        CHECK(!QFile::exists(disk));
        // A copy that is already in the list moves to the front instead of repeating.
        store.add(QStringLiteral("item 100"));
        CHECK(store.entries().first() == QLatin1String("item 100"));
        CHECK(store.entries().count(QStringLiteral("item 100")) == 1);
        CHECK(store.entries().size() == ClipboardStore::kMaximumEntries);
    }
    // A restarted shell finds the RAM copy and has not written the disk yet.
    {
        ClipboardStore store(live, disk);
        CHECK(store.entries().size() == ClipboardStore::kMaximumEntries);
        CHECK(store.dirty());
        CHECK(!QFile::exists(disk));
        store.persist(); // the one write, at exit
        CHECK(QFile::exists(disk));
        CHECK(!store.dirty());
    }
    // After a reboot the RAM copy is gone and the disk file is used. A second persist is a no-op.
    QFile::remove(live);
    {
        ClipboardStore store(live, disk);
        CHECK(store.entries().size() == ClipboardStore::kMaximumEntries);
        CHECK(store.entries().first() == QLatin1String("item 100"));
        CHECK(!store.dirty());
        QFile::remove(disk);
        store.persist(); // nothing changed, so nothing is written
        CHECK(!QFile::exists(disk));
        // Clearing removes the history everywhere at once.
        store.add(QStringLiteral("secret"));
        store.persist();
        CHECK(QFile::exists(disk));
        store.clear();
        CHECK(store.entries().isEmpty());
    }
    {
        ClipboardStore store(live, disk);
        CHECK(store.entries().isEmpty());
    }
    return failures == 0 ? 0 : 1;
}
