#include "fileops.h"
#include <QGuiApplication>
#include <QtCore>
#include <cstdio>
#include <map>

static std::map<std::string, void (*)()> &cases() { static std::map<std::string, void (*)()> c; return c; }
struct Add { Add(const char *n, void (*f)()) { cases()[n] = f; } };
#define CASE(name) static void name(); static const Add add_##name(#name, name); static void name()
static int failures = 0;
static void check(bool ok, const char *what) { if (!ok) { printf("  %s\n", what); fflush(stdout); ++failures; } }
static void wait(int ms) { QEventLoop l; QTimer::singleShot(ms, &l, &QEventLoop::quit); l.exec(); }
static bool writeFile(const QString &path, const QByteArray &data) { QFile f(path); return f.open(QIODevice::WriteOnly) && f.write(data) == data.size(); }

CASE(new_folder_during_a_copy)
{
    QTemporaryDir d;
    QDir(d.path()).mkdir(QStringLiteral("phone"));
    writeFile(d.path() + "/a", "x");
    FileOps o;
    o.setRoot(d.path() + "/phone");
    o.copy({d.path() + "/a"}, d.path() + "/phone");
    wait(200);
    check(o.busy(), "the copy did not start");
    o.mkdir(d.path() + "/phone", QStringLiteral("n"));   // Enter in the name prompt
    o.rename(d.path() + "/phone", QStringLiteral("m"));
    check(o.busy(), "the running copy was marked finished");
    wait(2000);
}

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("mrx"));
    app.setApplicationName(QStringLiteral("regress"));
    if (argc < 2) return 2;
    if (QByteArray(argv[1]) == "--list") { for (const auto &c : cases()) puts(c.first.c_str()); return 0; }
    const auto it = cases().find(argv[1]);
    if (it == cases().end()) return 2;
    it->second();
    return failures ? 1 : 0;
}
