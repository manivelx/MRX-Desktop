#include <QGuiApplication>
#include <QQuickView>
#include <QByteArray>
#include <QUrl>
#include <QColor>
#include <QVariant>
#include <QVariantMap>
#include "ipc_client.h"
#include <QQmlEngine>
#include <QQuickWindow>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QSurfaceFormat>
#include <QTimer>
#include <QDebug>
#include <QSGRendererInterface>
#include <QtGui/qnativeinterface.h>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <memory>
#include <functional>
#include <utility>
#include <QKeyEvent>
#include <QMouseEvent>

#include <xcb/xcb.h>
#include <xcb/xproto.h>

namespace {

class X11SurfaceAdapter {
public:
    X11SurfaceAdapter() {
        int screenNumber = 0;
        xcb_connection_t *discovery = xcb_connect(nullptr, &screenNumber);
        if (!discovery || xcb_connection_has_error(discovery)) {
            qWarning() << "[MRX-X11] Could not open the startup atom-discovery connection";
            if (discovery)
                xcb_disconnect(discovery);
            return;
        }

        const xcb_setup_t *setup = xcb_get_setup(discovery);
        xcb_screen_iterator_t it = xcb_setup_roots_iterator(setup);
        for (int i = 0; i < screenNumber && it.rem; ++i)
            xcb_screen_next(&it);
        if (it.rem) {
            screenWidth_ = it.data->width_in_pixels;
            screenHeight_ = it.data->height_in_pixels;
        }

        atoms_.strutPartial = internAtom(discovery, "_NET_WM_STRUT_PARTIAL");
        atoms_.strutLegacy = internAtom(discovery, "_NET_WM_STRUT");
        atoms_.desktop = internAtom(discovery, "_NET_WM_DESKTOP");
        atoms_.state = internAtom(discovery, "_NET_WM_STATE");
        atoms_.stateSticky = internAtom(discovery, "_NET_WM_STATE_STICKY");
        atoms_.stateAbove = internAtom(discovery, "_NET_WM_STATE_ABOVE");
        atoms_.stateSkipTaskbar = internAtom(discovery, "_NET_WM_STATE_SKIP_TASKBAR");
        atoms_.stateSkipPager = internAtom(discovery, "_NET_WM_STATE_SKIP_PAGER");

        const QByteArray selectionName =
            QByteArray("_NET_WM_CM_S") + QByteArray::number(screenNumber);
        const xcb_atom_t compositorSelection = internAtom(discovery, selectionName.constData());
        if (compositorSelection != XCB_ATOM_NONE) {
            std::unique_ptr<xcb_get_selection_owner_reply_t, decltype(&std::free)> owner(
                xcb_get_selection_owner_reply(discovery,
                    xcb_get_selection_owner(discovery, compositorSelection), nullptr),
                &std::free);
            compositingAvailable_ = owner && owner->owner != XCB_NONE;
        }

        valid_ = screenWidth_ > 0 && screenHeight_ > 0 &&
                 atoms_.strutPartial != XCB_ATOM_NONE &&
                 atoms_.strutLegacy != XCB_ATOM_NONE &&
                 atoms_.desktop != XCB_ATOM_NONE &&
                 atoms_.state != XCB_ATOM_NONE &&
                 atoms_.stateSticky != XCB_ATOM_NONE &&
                 atoms_.stateAbove != XCB_ATOM_NONE &&
                 atoms_.stateSkipTaskbar != XCB_ATOM_NONE &&
                 atoms_.stateSkipPager != XCB_ATOM_NONE;
        xcb_disconnect(discovery);
    }

    bool valid() const { return valid_; }
    int screenWidth() const { return screenWidth_; }
    int screenHeight() const { return screenHeight_; }
    bool compositorAvailable() const { return compositingAvailable_; }

    bool setPanelRole(WId id, uint32_t panelHeight) const {
        if (!valid_ || !id)
            return false;

        auto *native = qGuiApp->nativeInterface<QNativeInterface::QX11Application>();
        if (!native || !native->connection()) {
            qWarning() << "[MRX-X11] Qt did not expose its native XCB connection";
            return false;
        }

        xcb_connection_t *connection = native->connection();
        const xcb_window_t window = static_cast<xcb_window_t>(id);
        const uint32_t strut[12] = {
            0, 0, panelHeight, 0,
            0, 0, 0, 0,
            0, static_cast<uint32_t>(screenWidth_ - 1),
            0, 0
        };
        const uint32_t legacyStrut[4] = {0, 0, panelHeight, 0};
        const uint32_t allDesktops = 0xffffffffu;
        const xcb_atom_t states[4] = {
            atoms_.stateSticky, atoms_.stateAbove,
            atoms_.stateSkipTaskbar, atoms_.stateSkipPager
        };

        // These writes share Qt's XCB connection with create() and show(), so
        // the server observes create -> EWMH properties -> map in request order.
        xcb_change_property(connection, XCB_PROP_MODE_REPLACE, window,
            atoms_.strutPartial, XCB_ATOM_CARDINAL, 32, 12, strut);
        xcb_change_property(connection, XCB_PROP_MODE_REPLACE, window,
            atoms_.strutLegacy, XCB_ATOM_CARDINAL, 32, 4, legacyStrut);
        xcb_change_property(connection, XCB_PROP_MODE_REPLACE, window,
            atoms_.desktop, XCB_ATOM_CARDINAL, 32, 1, &allDesktops);
        xcb_change_property(connection, XCB_PROP_MODE_REPLACE, window,
            atoms_.state, XCB_ATOM_ATOM, 32, 4, states);
        return xcb_flush(connection) > 0;
    }

private:
    struct Atoms {
        xcb_atom_t strutPartial = XCB_ATOM_NONE;
        xcb_atom_t strutLegacy = XCB_ATOM_NONE;
        xcb_atom_t desktop = XCB_ATOM_NONE;
        xcb_atom_t state = XCB_ATOM_NONE;
        xcb_atom_t stateSticky = XCB_ATOM_NONE;
        xcb_atom_t stateAbove = XCB_ATOM_NONE;
        xcb_atom_t stateSkipTaskbar = XCB_ATOM_NONE;
        xcb_atom_t stateSkipPager = XCB_ATOM_NONE;
    };

    static xcb_atom_t internAtom(xcb_connection_t *connection, const char *name) {
        const auto cookie = xcb_intern_atom(connection, 0,
            static_cast<uint16_t>(std::strlen(name)), name);
        std::unique_ptr<xcb_intern_atom_reply_t, decltype(&std::free)> reply(
            xcb_intern_atom_reply(connection, cookie, nullptr), &std::free);
        return reply ? reply->atom : XCB_ATOM_NONE;
    }

    Atoms atoms_;
    int screenWidth_ = 0;
    int screenHeight_ = 0;
    bool valid_ = false;
    bool compositingAvailable_ = false;
};
class PopupView final : public QQuickView {
public:
    explicit PopupView(QQmlEngine *engine) : QQuickView(engine, nullptr) {}

    void setDismissHandler(std::function<void(const char *)> handler) {
        dismissHandler_ = std::move(handler);
    }

    void setOutsideDismissEnabled(bool enabled) { outsideDismissEnabled_ = enabled; }
    void dismiss(const char *reason) {
        if (dismissHandler_)
            dismissHandler_(reason);
        else
            hide();
    }

protected:
    void keyPressEvent(QKeyEvent *event) override {
        if (event->key() == Qt::Key_Escape) {
            dismiss("escape");
            event->accept();
            return;
        }
        QQuickView::keyPressEvent(event);
    }

    void mousePressEvent(QMouseEvent *event) override {
        if (outsideDismissEnabled_ &&
            !geometry().contains(event->globalPosition().toPoint())) {
            dismiss("outside-click");
            event->accept();
            return;
        }
        QQuickView::mousePressEvent(event);
    }

private:
    std::function<void(const char *)> dismissHandler_;
    bool outsideDismissEnabled_ = false;
};

class PopupController final : public QObject {
    Q_OBJECT
public:
    PopupController(PopupView *popup, QQuickView *panel, QByteArray mode,
                    QObject *parent = nullptr)
        : QObject(parent), popup_(popup), panel_(panel), mode_(std::move(mode)) {
        popup_->setDismissHandler([this](const char *reason) {
            popup_->setMouseGrabEnabled(false);
            popup_->setKeyboardGrabEnabled(false);
            popup_->hide();
            qInfo().noquote() << "[MRX-POPUP] dismissed=" << reason;
        });

        QObject::connect(popup_, &QWindow::activeChanged, this, [this] {
            if (mode_ != "utility")
                return;
            if (popup_->isActive()) {
                popupWasActive_ = true;
            } else if (popupWasActive_ && popup_->isVisible()) {
                popupWasActive_ = false;
                popup_->dismiss("focus-out");
            }
        });
    }

    Q_INVOKABLE void showPopup() {
        popup_->setPosition(qMax(8, panel_->width() - popup_->width() - 24), 88);
        popup_->show();
        if (mode_ == "popup") {
            popup_->setOutsideDismissEnabled(true);
            const bool pointerGrabbed = popup_->setMouseGrabEnabled(true);
            const bool keyboardGrabbed = popup_->setKeyboardGrabEnabled(true);
            qInfo().noquote() << "[MRX-POPUP] grabs pointer=" << pointerGrabbed
                              << " keyboard=" << keyboardGrabbed;
            if (!pointerGrabbed || !keyboardGrabbed) {
                qWarning() << "[MRX-POPUP] grab failed; closing. Retry with --popup-mode=utility.";
                popup_->dismiss("grab-failed");
                return;
            }
        } else {
            popup_->setOutsideDismissEnabled(false);
            popup_->requestActivate();
        }
        qInfo().noquote() << "[MRX-POPUP] shown mode=" << mode_;
    }

private:
    PopupView *popup_ = nullptr;
    QQuickView *panel_ = nullptr;
    QByteArray mode_;
    bool popupWasActive_ = false;
};

void logRenderer(QQuickWindow *window) {
    const auto api = window->rendererInterface()->graphicsApi();
    if (api == QSGRendererInterface::Software) {
        qInfo().noquote() << "[MRX-RENDERER] API= Software";
        return;
    }
    if (api != QSGRendererInterface::OpenGL) {
        qWarning() << "[MRX-RENDERER] Unsupported API selected:" << api;
        return;
    }

    auto *context = QOpenGLContext::currentContext();
    if (!context) {
        qWarning() << "[MRX-GL] No current OpenGL context at sceneGraphInitialized";
        return;
    }
    auto *gl = context->functions();
    const auto value = [gl](GLenum key) {
        const auto *raw = gl->glGetString(key);
        return raw ? QString::fromLatin1(reinterpret_cast<const char *>(raw)) : QStringLiteral("unavailable");
    };
    GLint maxTexture = 0;
    gl->glGetIntegerv(GL_MAX_TEXTURE_SIZE, &maxTexture);
    const QString vendor = value(GL_VENDOR);
    const QString renderer = value(GL_RENDERER);
    const QString version = value(GL_VERSION);
    const QString lower = renderer.toLower();
    const bool software = lower.contains("llvmpipe") || lower.contains("softpipe") ||
                          lower.contains("swrast") || lower.contains("software rasterizer");
    qInfo().noquote() << "[MRX-GL] API=" << window->rendererInterface()->graphicsApi()
                      << " vendor=" << vendor << " renderer=" << renderer
                      << " version=" << version << " maxTexture=" << maxTexture
                      << " softwareRenderer=" << (software ? "YES" : "NO");
}

} // namespace

int main(int argc, char **argv) {
    QByteArray renderLoop = "auto";
    QByteArray popupMode = "popup";
    QByteArray graphicsApi = "opengl";
    for (int i = 1; i < argc; ++i) {
        const QByteArray arg(argv[i]);
        if (arg.startsWith("--render-loop=")) renderLoop = arg.mid(14);
        else if (arg.startsWith("--popup-mode=")) popupMode = arg.mid(13);
        else if (arg.startsWith("--graphics-api=")) graphicsApi = arg.mid(15);
    }
    if (renderLoop != "auto" && renderLoop != "basic" && renderLoop != "threaded") {
        qCritical() << "Invalid render loop. Use auto, basic or threaded.";
        return 2;
    }
    if (popupMode != "popup" && popupMode != "utility") {
        qCritical() << "Invalid popup mode. Use popup or utility.";
        return 2;
    }
    if (graphicsApi != "opengl" && graphicsApi != "software") {
        qCritical() << "Invalid graphics API. Use opengl or software.";
        return 2;
    }

    if (graphicsApi == "opengl")
        qputenv("QSG_RHI_BACKEND", "opengl");
    else
        qunsetenv("QSG_RHI_BACKEND");
    qputenv("QSG_INFO", "1");
    if (renderLoop != "auto") qputenv("QSG_RENDER_LOOP", renderLoop);
    else qunsetenv("QSG_RENDER_LOOP");

    if (graphicsApi == "opengl") {
        QSurfaceFormat format;
        format.setRenderableType(QSurfaceFormat::OpenGL);
        format.setProfile(QSurfaceFormat::NoProfile);
        format.setAlphaBufferSize(8);
        format.setDepthBufferSize(0);
        format.setStencilBufferSize(8);
        format.setSwapInterval(1);
        QSurfaceFormat::setDefaultFormat(format);
    }

    QGuiApplication app(argc, argv);
    QCoreApplication::setApplicationName("mrx-qtquick-probe");
    QQuickWindow::setDefaultAlphaBuffer(true);
    QQuickWindow::setGraphicsApi(graphicsApi == "opengl"
        ? QSGRendererInterface::OpenGL : QSGRendererInterface::Software);

    // Keep the IPC object alive until after the shared QML engine is destroyed.
    IpcClient ipc;
    QQmlEngine engine;
    X11SurfaceAdapter x11;
    if (!x11.valid()) {
        qCritical() << "[MRX-X11] XCB adapter unavailable; run inside an X11 session";
        return 3;
    }
    const bool compositingAvailable = x11.compositorAvailable();
    qInfo().noquote() << "[MRX-X11] compositor-selection-owner=" << compositingAvailable;
    const QVariantMap ipcProperties{
        {QStringLiteral("mrxIpc"), QVariant::fromValue(static_cast<QObject *>(&ipc))},
        {QStringLiteral("compositingAvailable"), compositingAvailable}
    };
    QObject::connect(&ipc, &IpcClient::actionFailed, &app, [](const QString &message) {
        qWarning().noquote() << "[MRX-IPC]" << message;
    });
    ipc.start();

    QQuickView panel(&engine, nullptr);
    panel.setTitle("MRX Qt Quick Prototype Panel");
    panel.setColor(compositingAvailable ? Qt::transparent : QColor("#111318"));
    panel.setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint |
                    Qt::Tool | Qt::WindowDoesNotAcceptFocus);
    // Qt's XCB platform plugin consumes this type hint while creating the native window.
    panel.setProperty("_q_xcb_wm_window_type", 0x000004);
    panel.setResizeMode(QQuickView::SizeRootObjectToView);
    panel.setInitialProperties(ipcProperties);
    panel.setSource(QUrl("qrc:/qt/qml/MRX/Probe/panel.qml"));
    if (panel.status() == QQuickView::Error) {
        qCritical() << panel.errors();
        return 4;
    }
    panel.setGeometry(0, 0, x11.screenWidth(), 76);
    panel.create();
    if (!x11.setPanelRole(panel.winId(), 76)) {
        qCritical() << "[MRX-X11] Failed to publish pre-map dock properties";
        return 6;
    }
    QObject::connect(&panel, &QQuickWindow::sceneGraphInitialized,
                     &panel, [&panel] { logRenderer(&panel); }, Qt::DirectConnection);

    PopupView popup(&engine);
    popup.setTitle("MRX Qt Quick Prototype Popup");
    popup.setColor(compositingAvailable ? Qt::transparent : QColor("#191b22"));
    if (popupMode == "popup") {
        popup.setFlags(Qt::Popup | Qt::FramelessWindowHint);
        popup.setOutsideDismissEnabled(true);
    } else {
        popup.setFlags(Qt::Tool | Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint);
    }
    popup.setResizeMode(QQuickView::SizeRootObjectToView);
    popup.setInitialProperties(ipcProperties);
    popup.setSource(QUrl("qrc:/qt/qml/MRX/Probe/popup.qml"));
    if (popup.status() == QQuickView::Error) {
        qCritical() << popup.errors();
        return 5;
    }
    popup.resize(360, 280);
    popup.setTransientParent(&panel);
    popup.create();
    QObject::connect(&popup, &QQuickWindow::sceneGraphInitialized,
                     &popup, [&popup] { logRenderer(&popup); }, Qt::DirectConnection);
    popup.setDismissHandler([&popup](const char *reason) {
        qInfo().noquote() << "[MRX-POPUP] dismissed=" << reason;
        popup.setMouseGrabEnabled(false);
        popup.setKeyboardGrabEnabled(false);
        popup.hide();
    });
    bool popupWasActive = false;
    if (popupMode == "utility") {
        QObject::connect(&popup, &QWindow::activeChanged, &popup, [&popup, &popupWasActive] {
            if (popup.isActive()) {
                popupWasActive = true;
            } else if (popupWasActive && popup.isVisible()) {
                popupWasActive = false;
                qInfo() << "[MRX-POPUP] dismissed=focus-out";
                popup.hide();
            }
        });
    }
    QObject::connect(panel.rootObject(), SIGNAL(popupRequested()), &popup, [&popup, &panel, &popupMode] {
        popup.setPosition(qMax(8, panel.width() - popup.width() - 24), 88);
        popup.show();
        if (popupMode == "popup") {
            const bool pointerGrabbed = popup.setMouseGrabEnabled(true);
            const bool keyboardGrabbed = popup.setKeyboardGrabEnabled(true);
            qInfo() << "[MRX-POPUP] grabs pointer=" << pointerGrabbed
                    << " keyboard=" << keyboardGrabbed;
            if (!pointerGrabbed || !keyboardGrabbed) {
                popup.setMouseGrabEnabled(false);
                popup.setKeyboardGrabEnabled(false);
                qWarning() << "[MRX-POPUP] grab failed; closing. Retry with --popup-mode=utility.";
                popup.hide();
                return;
            }
        } else {
            popup.requestActivate();
        }
        qInfo().noquote() << "[MRX-POPUP] shown mode=" << popupMode;
    });

    panel.show();

    std::atomic<uint64_t> panelFrames{0};
    std::atomic<uint64_t> popupFrames{0};
    QObject::connect(&panel, &QQuickWindow::frameSwapped, &app,
                     [&panelFrames] { ++panelFrames; });
    QObject::connect(&popup, &QQuickWindow::frameSwapped, &app,
                     [&popupFrames] { ++popupFrames; });
    QTimer report;
    report.setInterval(5000);
    QObject::connect(&report, &QTimer::timeout, &app,
                     [&panelFrames, &popupFrames, &popup, renderLoop] {
        const auto panelCount = panelFrames.exchange(0);
        const auto popupCount = popupFrames.exchange(0);
        qInfo() << "[MRX-PERF] requestedRenderLoop=" << renderLoop
                << " panelFrameSwapsPer5s=" << panelCount
                << " popupFrameSwapsPer5s=" << popupCount
                << " popupVisible=" << popup.isVisible();
    });
    report.start();

    qInfo() << "[MRX] X11 prototype started; renderLoop=" << renderLoop
            << " popupMode=" << popupMode
            << " screen=" << x11.screenWidth() << "x" << x11.screenHeight()
            << " pid=" << QCoreApplication::applicationPid();
    return app.exec();
}
