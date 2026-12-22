#pragma once

#include <QCoreApplication>
#include <QSocketNotifier>
#include <QTimer>

#include <csignal>
#include <cstdlib>
#include <fcntl.h>
#include <unistd.h>

namespace quit_on_signal_detail {
inline int pipeFds[2] = {-1, -1};
inline volatile std::sig_atomic_t requested = 0;
inline void onSignal(int) {
    if (requested) // a second signal means "now"
        _exit(0);
    requested = 1;
    const char byte = 1;
    const ssize_t ignored = ::write(pipeFds[1], &byte, 1);
    (void)ignored;
}
} // namespace quit_on_signal_detail

// SIGTERM, SIGHUP and SIGINT quit the application normally, so work done on aboutToQuit (such as
// the one write of the clipboard history) runs when the session ends. Without this a plain
// `kill` ends the process at once. If quitting takes longer than `graceMs`, the process exits
// anyway so a logout or shutdown never waits on it.
inline void quitOnTerminationSignals(QCoreApplication *app, int graceMs = 1500) {
    using namespace quit_on_signal_detail;
    if (::pipe2(pipeFds, O_CLOEXEC | O_NONBLOCK) != 0)
        return;
    struct sigaction action {};
    action.sa_handler = onSignal;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    for (const int signal : {SIGTERM, SIGHUP, SIGINT})
        sigaction(signal, &action, nullptr);
    auto *notifier = new QSocketNotifier(pipeFds[0], QSocketNotifier::Read, app);
    QObject::connect(notifier, &QSocketNotifier::activated, app, [app, graceMs] {
        char byte;
        const ssize_t ignored = ::read(pipeFds[0], &byte, 1);
        (void)ignored;
        QTimer::singleShot(graceMs, app, [] { std::_Exit(0); });
        QCoreApplication::quit();
    });
}
