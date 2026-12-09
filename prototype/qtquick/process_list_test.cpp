#include "process_list.h"

#include <cstdio>
#include <cstdlib>

#define CHECK(cond)                                                               \
    do {                                                                          \
        if (!(cond)) {                                                            \
            std::fprintf(stderr, "FAILED %s:%d %s\n", __FILE__, __LINE__, #cond); \
            std::exit(1);                                                         \
        }                                                                         \
    } while (0)

int main() {
    const QByteArray sample =
        "    1  0.0  0.1 systemd\n"
        " 4242 37.5  2.0 firefox\n"
        " 4300  5.1 10.2 code helper\n"
        "garbage line\n"
        " 4400  x  1.0 broken\n"
        "\n";
    const QVariantList rows = parseProcessList(sample);
    // pid 1, the garbage and the broken lines are dropped.
    CHECK(rows.size() == 2);
    CHECK(rows.at(0).toMap().value("pid").toInt() == 4242);
    CHECK(rows.at(0).toMap().value("cpu").toDouble() == 37.5);
    CHECK(rows.at(1).toMap().value("name").toString() == QStringLiteral("code helper"));
    CHECK(parseProcessList(sample, 1).size() == 1);
    // /proc/<pid>/stat: the name may hold spaces and a bracket.
    CHECK(parseStatTicks("12 (my (odd) app) S 1 12 12 0 -1 4194560 100 0 0 0 30 12 0 0 20 0 1 0 5 1 1 18446744073709551615") == 42);
    CHECK(parseStatTicks("garbage") == -1);
    CHECK(parseTotalTicks("cpu  100 0 50 800 10 0 5 0 0 0\ncpu0 1 2 3\n") == 965);
    CHECK(parseTotalTicks("intr 5\n") == -1);
    std::puts("process-list ok");
    return 0;
}
