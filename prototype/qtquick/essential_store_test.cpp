#include "essential_store.h"

#include <QCoreApplication>
#include <QTemporaryDir>

#include <cstdio>
#include <cstdlib>

#define CHECK(cond)                                                               \
    do {                                                                          \
        if (!(cond)) {                                                            \
            std::fprintf(stderr, "FAILED %s:%d %s\n", __FILE__, __LINE__, #cond); \
            std::exit(1);                                                         \
        }                                                                         \
    } while (0)

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QTemporaryDir dir;
    const QString path = dir.filePath(QStringLiteral("sub/essential.json"));
    {
        EssentialStore store(path);
        CHECK(store.addNote(QStringLiteral("   ")) == 0);
        const int first = store.addNote(QStringLiteral("Buy milk and bread"));
        const int second = store.addNote(QStringLiteral("Call the bank"));
        CHECK(first > 0 && second > first);
        CHECK(store.notes().size() == 2);
        // Newest first, and search needs every word.
        CHECK(store.notes().first().toMap().value(QStringLiteral("id")).toInt() == second);
        CHECK(store.searchNotes(QStringLiteral("milk bread")).size() == 1);
        CHECK(store.searchNotes(QStringLiteral("milk bank")).isEmpty());
        CHECK(store.searchNotes(QString()).size() == 2);
        const int app1 = store.addApp(QStringLiteral("water"));
        CHECK(app1 > second);
        CHECK(store.addApp(QStringLiteral("unknown")) == 0);
        store.setPinned(app1, true);
        store.setData(app1, QStringLiteral("count"), 3);
        store.setGlyphMode(QStringLiteral("face"));
        store.setGlyphMode(QStringLiteral("nonsense"));
        store.setGlyphStyle(QStringLiteral("strip"));
        store.setWidgetsHidden(true);
    }
    {
        EssentialStore again(path);
        CHECK(again.notes().size() == 2);
        CHECK(again.apps().size() == 1);
        const QVariantMap app1 = again.apps().first().toMap();
        CHECK(app1.value(QStringLiteral("pinned")).toBool());
        CHECK(app1.value(QStringLiteral("data")).toMap().value(QStringLiteral("count")).toInt() == 3);
        CHECK(again.glyphMode() == QStringLiteral("face"));
        CHECK(again.glyphStyle() == QStringLiteral("strip"));
        CHECK(again.widgetsHidden());
        // Ids keep growing after a reload.
        CHECK(again.addNote(QStringLiteral("later")) > app1.value(QStringLiteral("id")).toInt());
        again.removeNote(again.notes().first().toMap().value(QStringLiteral("id")).toInt());
        again.removeApp(app1.value(QStringLiteral("id")).toInt());
        CHECK(again.apps().isEmpty());
    }
    {
        // A damaged file starts empty instead of crashing.
        QFile bad(path);
        CHECK(bad.open(QIODevice::WriteOnly));
        bad.write("{not json");
        bad.close();
        EssentialStore broken(path);
        CHECK(broken.notes().isEmpty());
    }
    std::puts("essential-store ok");
    return 0;
}
