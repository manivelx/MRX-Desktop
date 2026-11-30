#include <QGuiApplication>
#include <QQuickView>
#include <QQuickWindow>
#include <QQuickItem>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QSurfaceFormat>
#include <QTimer>
#include <QElapsedTimer>
#include <QDebug>
#include <QSGRendererInterface>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <memory>
#include <vector>

#include <xcb/xcb.h>
#include <xcb/xproto.h>

namespace {

class X11SurfaceAdapter {
public:
    X11SurfaceAdapter() {
        int screenNumber = 0;
        connection_ = xcb_connect(nullptr, &screenNumber);
        if (!connection_ || xcb_connection_has_error(connection_)) {
            qWarning() << "[MRX-X11] Could not open an XCB connection";
            return;
        }
        const xcb_setup_t *setup = xcb_get_setup(connection_);
        xcb_screen_iterator_t it = xcb_setup_roots_iterator(setup);
        for (int i = 0; i < screenNumber && it.rem; ++i) xcb_screen_next(&it);
        if (it.rem) {
            screen_ = it.data;
            screenWidth_ = screen_->width_in_pixels;
            screenHeight_ = screen_->height_in_pixels;
        }
    }

    ~X11SurfaceAdapter() {
        if (connection_) xcb_disconnect(connection_);
    }

    bool valid() const { return connection_ && !xcb_connection_has_error(connection_) && screen_; }
    int screenWidth() const { return screenWidth_; }
    int screenHeight() const { return screenHeight_; }

    void setPanelRole(WId id, uint32_t panelHeight) {
        if (!valid() || !id) return;
        const xcb_window_t window = static_cast<xcb_window_t>(id);
        setAtomProperty(window, "_NET_WM_WINDOW_TYPE", {"_NET_WM_WINDOW_TYPE_DOCK"});
        setAtomProperty(window, "_NET_WM_STATE", {
            "_NET_WM_STATE_ABOVE", "_NET_WM_STATE_STICKY",
            "_NET_WM_STATE_SKIP_TASKBAR", "_NET_WM_STATE_SKIP_PAGER"
        });
        const uint32_t desktop = 0xffffffffU;
        xcb_change_property(connection_, XCB_PROP_MODE_REPLACE, window,
            atom("_NET_WM_DESKTOP"), XCB_ATOM_CARDINAL, 32, 1, &desktop);
        const uint32_t strut[12] = {
            0, 0, panelHeight, 0,
            0, 0, 0, 0,
            0, static_cast<uint32_t>(screenWidth_ > 0 ? screenWidth_ - 1 : 0),
            0, 0
        };
        xcb_change_property(connection_, XCB_PROP_MODE_REPLACE, window,
            atom("_NET_WM_STRUT_PARTIAL"), XCB_ATOM_CARDINAL, 32, 12, strut);
        xcb_flush(connection_);
    }

    void setPopupRole(WId id, WId parent) {
        if (!valid() || !id) return;
        const xcb_window_t window = static_cast<xcb_window_t>(id);
        setAtomProperty(window, "_NET_WM_WINDOW_TYPE", {"_NET_WM_WINDOW_TYPE_UTILITY"});
        setAtomProperty(window, "_NET_WM_STATE", {"_NET_WM_STATE_ABOVE"});
        if (parent) {
            const xcb_window_t parentWindow = static_cast<xcb_window_t>(parent);
            xcb_change_property(connection_, XCB_PROP_MODE_REPLACE, window,
                XCB_ATOM_WM_TRANSIENT_FOR, XCB_ATOM_WINDOW, 32, 1, &parentWindow);
        }
        xcb_flush(connection_);
    }

private:
    xcb_atom_t atom(const char *name) {
        const auto cookie = xcb_intern_atom(connection_, 0,
            static_cast<uint16_t>(std::strlen(name)), name);
        std::unique_ptr<xcb_intern_atom_reply_t, decltype(&std::free)> reply(
            xcb_intern_atom_reply(connection_, cookie, nullptr), &std::free);
        return reply ? reply->atom : XCB_ATOM_NONE;
    }

    void setAtomProperty(xcb_window_t window, const char *property,
                         const std::vector<const char *> &names) {
        std::vector<xcb_atom_t> values;
        values.reserve(names.size());
        for (const char *name : names) values.push_back(atom(name));
        xcb_change_property(connection_, XCB_PROP_MODE_REPLACE, window,
            atom(property), XCB_ATOM_ATOM, 32,
            static_cast<uint32_t>(values.size()), values.data());
    }

    xcb_connection_t *connection_ = nullptr;
    xcb_screen_t *screen_ = nullptr;
    int screenWidth_ = 0;
    int screenHeight_ = 0;
};

void logOpenGL(QQuickWindow *window) {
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
    for (int i = 1; i < argc; ++i) {
        const QByteArray arg(argv[i]);
        if (arg.startsWith("--render-loop=")) renderLoop = arg.mid(14);
    }
    if (renderLoop != "auto" && renderLoop != "basic" && renderLoop != "threaded") {
        qCritical() << "Usage: mrx-qtquick-probe [--render-loop=auto|basic|threaded]";
        return 2;
    }

    qputenv("QSG_RHI_BACKEND", "opengl");
    qputenv("QSG_INFO", "1");
    if (renderLoop != "auto") qputenv("QSG_RENDER_LOOP", renderLoop);
    else qunsetenv("QSG_RENDER_LOOP");

    QSurfaceFormat format;
    format.setRenderableType(QSurfaceFormat::OpenGL);
    format.setVersion(2, 1);
    format.setProfile(QSurfaceFormat::NoProfile);
    format.setAlphaBufferSize(8);
    format.setDepthBufferSize(0);
    format.setStencilBufferSize(8);
    format.setSwapInterval(1);
    QSurfaceFormat::setDefaultFormat(format);

    QGuiApplication app(argc, argv);
    QCoreApplication::setApplicationName("mrx-qtquick-probe");
    QQuickWindow::setGraphicsApi(QSGRendererInterface::OpenGL);

    X11SurfaceAdapter x11;
    if (!x11.valid()) {
        qCritical() << "[MRX-X11] XCB adapter unavailable; run inside an X11 session";
        return 3;
    }

    QQuickView panel;
    panel.setTitle("MRX Qt Quick Prototype — Panel");
    panel.setColor(Qt::transparent);
    panel.setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint | Qt::Tool);
    panel.setResizeMode(QQuickView::SizeRootObjectToView);
    panel.setSource(QUrl("qrc:/mrx/qml/panel.qml"));
    if (panel.status() == QQuickView::Error) {
        qCritical() << panel.errors();
        return 4;
    }
    panel.setGeometry(0, 0, x11.screenWidth(), 76);
    QObject::connect(&panel, &QQuickWindow::sceneGraphInitialized,
                     &panel, [&panel] { logOpenGL(&panel); }, Qt::DirectConnection);

    QQuickView popup;
    popup.setTitle("MRX Qt Quick Prototype — Popup");
    popup.setColor(Qt::transparent);
    popup.setFlags(Qt::FramelessWindowHint | Qt::Tool | Qt::WindowStaysOnTopHint);
    popup.setResizeMode(QQuickView::SizeRootObjectToView);
    popup.setSource(QUrl("qrc:/mrx/qml/popup.qml"));
    if (popup.status() == QQuickView::Error) {
        qCritical() << popup.errors();
        return 5;
    }
    popup.resize(360, 280);
    popup.setTransientParent(&panel);
    QObject::connect(&popup, &QQuickWindow::sceneGraphInitialized,
                     &popup, [&popup] { logOpenGL(&popup); }, Qt::DirectConnection);
    QObject::connect(popup.rootObject(), SIGNAL(popupDismissed()), &popup, [&popup] { popup.hide(); });
    QObject::connect(panel.rootObject(), SIGNAL(popupRequested()), &popup, [&popup, &panel, &x11] {
        popup.setPosition(qMax(8, panel.width() - popup.width() - 24), 88);
        popup.show();
        x11.setPopupRole(popup.winId(), panel.winId());
        popup.requestActivate();
    });

    panel.show();
    x11.setPanelRole(panel.winId(), 76);

    std::atomic<uint64_t> frames{0};
    QObject::connect(&panel, &QQuickWindow::frameSwapped, &app, [&frames] { ++frames; });
    QObject::connect(&popup, &QQuickWindow::frameSwapped, &app, [&frames] { ++frames; });
    QTimer report;
    report.setInterval(5000);
    QObject::connect(&report, &QTimer::timeout, &app, [&frames, renderLoop] {
        const auto count = frames.exchange(0);
        qInfo() << "[MRX-PERF] renderLoop=" << renderLoop
                << " visibleFrameSwapsPer5s=" << count;
    });
    report.start();

    qInfo() << "[MRX] X11 prototype started; renderLoop=" << renderLoop
            << " screen=" << x11.screenWidth() << "x" << x11.screenHeight()
            << " pid=" << QCoreApplication::applicationPid();
    return app.exec();
}
