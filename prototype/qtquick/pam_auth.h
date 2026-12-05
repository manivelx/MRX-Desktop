#pragma once

#include <security/pam_appl.h>

#include <QByteArray>
#include <QFile>
#include <QString>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <string>

// Password check against the system PAM stack. The service name is the first of
// /etc/pam.d/mrx-lock, system-auth or login that exists. With no match PAM falls
// back to its "other" policy, which normally denies, so a missing file never
// unlocks the screen.
namespace mrxpam {

inline const char *serviceName() {
    for (const char *name : {"mrx-lock", "system-auth", "login"}) {
        if (QFile::exists(QStringLiteral("/etc/pam.d/") + QLatin1String(name)))
            return name;
    }
    return "mrx-lock";
}

struct Secret {
    std::string password;
};

inline int converse(int count, const struct pam_message **messages,
                    struct pam_response **responses, void *data) {
    if (count <= 0 || count > PAM_MAX_NUM_MSG)
        return PAM_CONV_ERR;
    auto *replies = static_cast<pam_response *>(std::calloc(count, sizeof(pam_response)));
    if (!replies)
        return PAM_BUF_ERR;
    const auto *secret = static_cast<const Secret *>(data);
    for (int i = 0; i < count; ++i) {
        const int style = messages[i]->msg_style;
        if (style == PAM_PROMPT_ECHO_OFF || style == PAM_PROMPT_ECHO_ON) {
            replies[i].resp = strdup(secret->password.c_str());
            if (!replies[i].resp) {
                for (int j = 0; j < i; ++j)
                    std::free(replies[j].resp);
                std::free(replies);
                return PAM_BUF_ERR;
            }
        }
    }
    *responses = replies;
    return PAM_SUCCESS;
}

// True when the user's password is accepted. Blocks; call it off the GUI thread.
inline bool authenticate(const QString &user, const QString &password) {
#ifdef MRX_LOCK_TESTING
    // Test builds only: a fixed password so the locker can run without PAM.
    (void)user;
    return password == QLatin1String("mrx-test");
#else
    Secret secret{password.toUtf8().toStdString()};
    pam_conv conversation{converse, &secret};
    pam_handle_t *handle = nullptr;
    const QByteArray userBytes = user.toUtf8();
    if (pam_start(serviceName(), userBytes.constData(), &conversation, &handle) != PAM_SUCCESS)
        return false;
    int result = pam_authenticate(handle, 0);
    if (result == PAM_SUCCESS)
        result = pam_acct_mgmt(handle, 0);
    if (result == PAM_SUCCESS)
        pam_setcred(handle, PAM_REFRESH_CRED);
    pam_end(handle, result);
    std::fill(secret.password.begin(), secret.password.end(), '\0');
    return result == PAM_SUCCESS;
#endif
}

}  // namespace mrxpam
