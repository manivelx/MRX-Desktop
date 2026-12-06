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
    std::puts("process-list ok");
    return 0;
}
