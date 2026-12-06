#pragma once

#include "process_list.h"

#include <QObject>
#include <QProcess>
#include <QTimer>
#include <QVariantList>

#include <csignal>
#include <sys/types.h>
#include <unistd.h>

// Small helpers behind the Processes panel and the OCR key. Every external
// program is started with fixed arguments; nothing the user types reaches a shell.
class SystemTools final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList processes READ processes NOTIFY processesChanged)

public:
    using QObject::QObject;
    QVariantList processes() const { return processes_; }

    Q_INVOKABLE void refreshProcesses() {
        if (running_)
            return;
        running_ = new QProcess(this);
        connect(running_, &QProcess::finished, this, [this] {
            processes_ = parseProcessList(running_->readAllStandardOutput());
            running_->deleteLater();
            running_ = nullptr;
            emit processesChanged();
        });
        running_->start(QStringLiteral("ps"),
                        {QStringLiteral("-u"), QString::number(getuid()), QStringLiteral("-o"),
                         QStringLiteral("pid=,pcpu=,pmem=,comm="), QStringLiteral("--sort=-pcpu")});
    }

    // Politely ask one of the user's own processes to stop.
    Q_INVOKABLE void terminate(int pid) {
        if (pid > 1 && pid != getpid())
            ::kill(static_cast<pid_t>(pid), SIGTERM);
        QTimer::singleShot(400, this, &SystemTools::refreshProcesses);
    }

    // Drag a region, read its text with tesseract and put it on the clipboard.
    Q_INVOKABLE void runOcr() {
        static const char script[] =
            "f=$(mktemp --suffix=.png) || exit 1\n"
            "maim -s \"$f\" || { rm -f \"$f\"; exit 0; }\n"
            "text=$(tesseract \"$f\" - 2>/dev/null)\n"
            "rm -f \"$f\"\n"
            "if [ -n \"$text\" ]; then\n"
            "  printf %s \"$text\" | xclip -selection clipboard\n"
            "  notify-send 'Text copied' \"$(printf %s \"$text\" | head -c 120)\"\n"
            "else\n"
            "  notify-send 'No text found'\n"
            "fi\n";
        QProcess::startDetached(QStringLiteral("sh"), {QStringLiteral("-c"), QString::fromLatin1(script)});
    }

signals:
    void processesChanged();

private:
    QVariantList processes_;
    QProcess *running_ = nullptr;
};
