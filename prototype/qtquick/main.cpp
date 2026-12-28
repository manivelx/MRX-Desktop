#include <QElapsedTimer>
#include <QCursor>
#include <QGuiApplication>
#include <QQuickView>
#include <QByteArray>
#include <QUrl>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>
#include <QColor>
#include <QVariant>
#include <QVariantMap>
#include "app_icons.h"
#include "notification_image_provider.h"
#include "essential_store.h"
#include "system_tools.h"
#include "lock_main.h"
#include "window_icons.h"
#include "ai_client.h"
#include "clipboard_history.h"
#include "quit_on_signal.h"
#include "ipc_client.h"
#include <QQmlEngine>
#include <QQuickWindow>
#include <QQuickItem>
#include <QScreen>
#include <QRect>
#include <QVector>
#include <QtMath>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QSurfaceFormat>
#include <QPointer>
#include <QDateTime>
#include <QProcess>
#include <QTimer>
#include <QVariantAnimation>
#include <QDebug>
#include <QLoggingCategory>
#include <QSGRendererInterface>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <memory>
#include <functional>
#include <utility>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QCloseEvent>
#include <QHash>
#include <QSet>
#include <cstdio>

#include <X11/Xlib.h>
#include <X11/extensions/Xrender.h>
#include <xcb/xcb.h>
#include <xcb/xproto.h>
#include <xcb/shape.h>
#include <xcb/xfixes.h>

void mrxQtMessageHandler(QtMsgType type, const QMessageLogContext &context, const QString &message) {
    const char *level = "INFO";
    switch (type) {
    case QtDebugMsg: level = "DEBUG"; break;
    case QtInfoMsg: level = "INFO"; break;
    case QtWarningMsg: level = "WARNING"; break;
    case QtCriticalMsg: level = "CRITICAL"; break;
    case QtFatalMsg: level = "FATAL"; break;
    }
    const char *category = context.category ? context.category : "default";
    const QByteArray text = message.toLocal8Bit();
    std::fprintf(stderr, "[QT][%s][%s] %s\n", category, level, text.constData());
    std::fflush(stderr);
}

namespace {

constexpr int kPanelHeight = 42;
constexpr int kDockHeight = 40;
constexpr int kDockGap = 8;
constexpr int kDockCell = 38;
constexpr int kToastWidth = 360;
constexpr int kToastHeight = 88;
constexpr int kToastGap = 8;
// The toast window keeps the size of five cards (MAX_NOTIFICATIONS) for as long as it exists;
// only its shape follows the cards. Resizing it as cards came and went showed slices of the old
// frame when the first of two cards disappeared.
constexpr int kToastSlots = 5;

struct Surface {
    QRect rect; // device pixels, window-relative
    int radius = 0;
};

// The distribution's own logo, read from the running system; MRX ships none.
// Empty when it cannot be found, and the panel then draws a plain grid mark.
static QString distroLogoUrl()
{
    const QString overridePath = qEnvironmentVariable("MRX_DISTRO_LOGO");
    if (!overridePath.isEmpty())
        return QFileInfo(overridePath).isFile() ? QUrl::fromLocalFile(overridePath).toString() : QString();

    QString name;
    QFile release(QStringLiteral("/etc/os-release"));
    if (release.open(QIODevice::ReadOnly | QIODevice::Text)) {
        while (!release.atEnd()) {
            const QByteArray line = release.readLine().trimmed();
            if (line.startsWith("LOGO="))
                name = QString::fromUtf8(line.mid(5)).remove(QLatin1Char('"'));
        }
    }
    if (name.isEmpty() || name.contains(QLatin1Char('/')))
        return {};

    const QStringList patterns{
        QStringLiteral("/usr/share/icons/hicolor/scalable/apps/%1.svg"),
        QStringLiteral("/usr/share/pixmaps/%1.svg"),
        QStringLiteral("/usr/share/icons/hicolor/256x256/apps/%1.png"),
        QStringLiteral("/usr/share/icons/hicolor/128x128/apps/%1.png"),
        QStringLiteral("/usr/share/icons/hicolor/48x48/apps/%1.png"),
        QStringLiteral("/usr/share/pixmaps/%1.png")
    };
    for (const QString &pattern : patterns) {
        const QString path = pattern.arg(name);
        if (QFileInfo(path).isFile())
            return QUrl::fromLocalFile(path).toString();
    }
    return {};
}

// Every visible item named "mrxSurface" with its corner radius.
QVector<Surface> collectSurfaces(QQuickView *view) {
    QVector<Surface> surfaces;
    const qreal scale = view->devicePixelRatio();
    std::function<void(QQuickItem *)> visit = [&](QQuickItem *item) {
        if (item->objectName() == QStringLiteral("mrxSurface") && item->isVisible()) {
            const QRectF scene = item->mapRectToScene(item->boundingRect());
            surfaces.append(Surface{
                QRect(qRound(scene.x() * scale), qRound(scene.y() * scale),
                      qRound(scene.width() * scale), qRound(scene.height() * scale)),
                qRound(item->property("radius").toReal() * scale)});
        }
        for (QQuickItem *child : item->childItems())
            visit(child);
    };
    if (view->rootObject())
        visit(view->rootObject());
    return surfaces;
}

class X11SurfaceAdapter {
public:
    X11SurfaceAdapter() {
        auto *native = qGuiApp->nativeInterface<QNativeInterface::QX11Application>();
        if (!native || !native->connection() || !native->display()) {
            qWarning() << "[MRX-X11] Qt did not expose its native X11 connection";
            return;
        }

        // Borrow Qt's connection; never disconnect or independently consume its events.
        connection_ = native->connection();
        display_ = native->display();
        if (xcb_connection_has_error(connection_)) {
            qWarning() << "[MRX-X11] Qt's native XCB connection is already in an error state";
            connection_ = nullptr;
            return;
        }

        const auto *xfixesExtension = xcb_get_extension_data(connection_, &xcb_xfixes_id);
        if (xfixesExtension && xfixesExtension->present) {
            std::unique_ptr<xcb_xfixes_query_version_reply_t, decltype(&std::free)> version(
                xcb_xfixes_query_version_reply(connection_,
                    xcb_xfixes_query_version(connection_, XCB_XFIXES_MAJOR_VERSION,
                                             XCB_XFIXES_MINOR_VERSION), nullptr),
                &std::free);
            xfixesAvailable_ = version && version->major_version >= 2;
        }
        if (!xfixesAvailable_)
            qWarning() << "[MRX-X11] XFixes 2.0 input-shape support is unavailable";

        const int screenNumber = DefaultScreen(native->display());
        const xcb_setup_t *setup = xcb_get_setup(connection_);
        xcb_screen_iterator_t it = xcb_setup_roots_iterator(setup);
        for (int i = 0; i < screenNumber && it.rem; ++i)
            xcb_screen_next(&it);
        if (it.rem) {
            screenWidth_ = it.data->width_in_pixels;
            screenHeight_ = it.data->height_in_pixels;
        }

        atoms_.shadow = internAtom(connection_, "_COMPTON_SHADOW");
        atoms_.strutPartial = internAtom(connection_, "_NET_WM_STRUT_PARTIAL");
        atoms_.strutLegacy = internAtom(connection_, "_NET_WM_STRUT");
        atoms_.desktop = internAtom(connection_, "_NET_WM_DESKTOP");
        atoms_.state = internAtom(connection_, "_NET_WM_STATE");
        atoms_.stateSticky = internAtom(connection_, "_NET_WM_STATE_STICKY");
        atoms_.stateAbove = internAtom(connection_, "_NET_WM_STATE_ABOVE");
        atoms_.stateSkipTaskbar = internAtom(connection_, "_NET_WM_STATE_SKIP_TASKBAR");
        atoms_.stateSkipPager = internAtom(connection_, "_NET_WM_STATE_SKIP_PAGER");

        const QByteArray selectionName =
            QByteArray("_NET_WM_CM_S") + QByteArray::number(screenNumber);
        const xcb_atom_t compositorSelection = internAtom(connection_, selectionName.constData());
        if (compositorSelection != XCB_ATOM_NONE) {
            std::unique_ptr<xcb_get_selection_owner_reply_t, decltype(&std::free)> owner(
                xcb_get_selection_owner_reply(connection_,
                    xcb_get_selection_owner(connection_, compositorSelection), nullptr),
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
    }

    bool windowHasAlphaVisual(WId id, const char *role) const {
        if (!display_ || !id) {
            qWarning() << "[MRX-X11] Cannot inspect surface visual for" << role;
            return false;
        }
        XWindowAttributes attributes{};
        if (!XGetWindowAttributes(display_, static_cast<Window>(id), &attributes)) {
            qWarning() << "[MRX-X11] XGetWindowAttributes failed for" << role;
            return false;
        }
        XRenderPictFormat *format = XRenderFindVisualFormat(display_, attributes.visual);
        const unsigned int alphaMask =
            format && format->type == PictTypeDirect ? format->direct.alphaMask : 0;
        const bool hasAlpha = alphaMask != 0;
        qInfo() << "[MRX-X11] surface visual"
                << "role=" << role
                << "xid=" << static_cast<quint64>(id)
                << "depth=" << attributes.depth
                << "visual=0x" << Qt::hex << XVisualIDFromVisual(attributes.visual)
                << "alpha-mask=0x" << alphaMask
                << "has-alpha=" << hasAlpha << Qt::dec;
        return hasAlpha;
    }

    bool valid() const { return valid_; }
    int screenWidth() const { return screenWidth_; }
    int screenHeight() const { return screenHeight_; }
    bool compositorAvailable() const { return compositingAvailable_; }

    bool setPanelInputRegion(WId id, const QVector<QRect> &inputRects) const {
        if (!valid_ || !xfixesAvailable_ || !connection_ || !id || inputRects.isEmpty())
            return false;

        QVector<xcb_rectangle_t> rectangles;
        rectangles.reserve(inputRects.size());
        for (const QRect &rect : inputRects) {
            if (rect.isEmpty() || rect.x() < 0 || rect.y() < 0 ||
                rect.x() > INT16_MAX || rect.y() > INT16_MAX ||
                rect.width() > UINT16_MAX || rect.height() > UINT16_MAX)
                continue;
            rectangles.append(xcb_rectangle_t{
                static_cast<int16_t>(rect.x()),
                static_cast<int16_t>(rect.y()),
                static_cast<uint16_t>(rect.width()),
                static_cast<uint16_t>(rect.height())
            });
        }
        if (rectangles.isEmpty())
            return false;

        const xcb_xfixes_region_t region = xcb_generate_id(connection_);
        const auto createCookie = xcb_xfixes_create_region_checked(
            connection_, region, static_cast<uint32_t>(rectangles.size()), rectangles.constData());
        if (xcb_generic_error_t *error = xcb_request_check(connection_, createCookie)) {
            qWarning() << "[MRX-X11] Failed to create panel input region, X error=" << error->error_code;
            std::free(error);
            return false;
        }

        const auto shapeCookie = xcb_xfixes_set_window_shape_region_checked(
            connection_, static_cast<xcb_window_t>(id), XCB_SHAPE_SK_INPUT, 0, 0, region);
        xcb_generic_error_t *shapeError = xcb_request_check(connection_, shapeCookie);
        xcb_xfixes_destroy_region(connection_, region);
        xcb_flush(connection_);
        if (shapeError) {
            qWarning() << "[MRX-X11] Failed to apply panel input region, X error=" << shapeError->error_code;
            std::free(shapeError);
            return false;
        }
        return true;
    }

    // Tell a compositor (picom reads _COMPTON_SHADOW) not to draw a drop shadow
    // for this window. The shell's windows are transparent rectangles that hold
    // rounded surfaces, so a shadow would appear as a box behind the whole
    // rectangle. This needs no change to the user's compositor configuration.
    // Give the keyboard back to whatever is under the pointer; used when a panel
    // that held the focus slides away.
    void releaseInputFocus() const {
        if (!valid_ || !connection_)
            return;
        xcb_set_input_focus(connection_, XCB_INPUT_FOCUS_POINTER_ROOT,
                            XCB_INPUT_FOCUS_POINTER_ROOT, XCB_CURRENT_TIME);
        xcb_flush(connection_);
    }

    void excludeFromShadow(WId id) const {
        if (!valid_ || !connection_ || !id || atoms_.shadow == XCB_ATOM_NONE)
            return;
        const uint32_t off = 0;
        xcb_change_property(connection_, XCB_PROP_MODE_REPLACE, static_cast<xcb_window_t>(id),
            atoms_.shadow, XCB_ATOM_CARDINAL, 32, 1, &off);
        xcb_flush(connection_);
    }

    bool setSurfaceShape(WId id, const QVector<Surface> &surfaces) const {
        excludeFromShadow(id);
        // Without per-pixel alpha an X11 window is a rectangle, which shows
        // boxes around rounded surfaces. The bounding region is therefore the
        // union of the rounded surfaces that QML declares.
        if (!valid_ || !xfixesAvailable_ || !connection_ || !id)
            return false;

        QVector<xcb_rectangle_t> rectangles;
        for (const Surface &surface : surfaces) {
            const QRect &rect = surface.rect;
            if (rect.isEmpty() || rect.x() < 0 || rect.y() < 0 ||
                rect.right() > INT16_MAX || rect.bottom() > INT16_MAX)
                continue;
            const int radius = qBound(0, surface.radius, qMin(rect.width(), rect.height()) / 2);
            const double radiusSquared = static_cast<double>(radius) * radius;
            for (int row = 0; row < rect.height(); ++row) {
                const int distanceToEdge = qMin(row, rect.height() - 1 - row);
                int inset = 0;
                if (distanceToEdge < radius) {
                    const double vertical = radius - (distanceToEdge + 0.5);
                    const double horizontal = radius -
                        qSqrt(qMax(0.0, radiusSquared - vertical * vertical));
                    inset = qBound(0, qCeil(horizontal), radius);
                }
                const int width = rect.width() - inset * 2;
                if (width <= 0)
                    continue;
                rectangles.append(xcb_rectangle_t{
                    static_cast<int16_t>(rect.x() + inset),
                    static_cast<int16_t>(rect.y() + row),
                    static_cast<uint16_t>(width),
                    1
                });
            }
        }
        if (rectangles.isEmpty())
            return false;

        const xcb_xfixes_region_t region = xcb_generate_id(connection_);
        const auto createCookie = xcb_xfixes_create_region_checked(
            connection_, region, static_cast<uint32_t>(rectangles.size()),
            rectangles.constData());
        if (xcb_generic_error_t *error = xcb_request_check(connection_, createCookie)) {
            qWarning() << "[MRX-X11] Failed to create rounded fallback region, X error="
                       << error->error_code;
            std::free(error);
            return false;
        }

        const auto shapeCookie = xcb_xfixes_set_window_shape_region_checked(
            connection_, static_cast<xcb_window_t>(id), XCB_SHAPE_SK_BOUNDING,
            0, 0, region);
        xcb_generic_error_t *shapeError = xcb_request_check(connection_, shapeCookie);
        xcb_xfixes_destroy_region(connection_, region);
        xcb_flush(connection_);
        if (shapeError) {
            qWarning() << "[MRX-X11] Failed to apply rounded fallback shape, X error="
                       << shapeError->error_code;
            std::free(shapeError);
            return false;
        }
        qInfo() << "[MRX-X11] applied rounded opaque fallback shape"
                << "window=" << static_cast<quint64>(id)
                << "surfaces=" << surfaces.size()
                << "scanlines=" << rectangles.size();
        return true;
    }

    // A dock reserves from its top edge to the bottom of the root window.
    bool setBottomDockRole(WId id, const QRect &geometry) const {
        return setPanelRole(id, geometry, true);
    }

    // Global pointer position and button state, used to close utility popups when
    // the user clicks anywhere else (empty desktop included).
    bool queryPointer(int &x, int &y, bool &pressed) const {
        if (!connection_)
            return false;
        const xcb_screen_t *screen = xcb_setup_roots_iterator(xcb_get_setup(connection_)).data;
        std::unique_ptr<xcb_query_pointer_reply_t, decltype(&free)> reply(
            xcb_query_pointer_reply(connection_, xcb_query_pointer(connection_, screen->root), nullptr), &free);
        if (!reply)
            return false;
        x = reply->root_x;
        y = reply->root_y;
        pressed = (reply->mask & (XCB_KEY_BUT_MASK_BUTTON_1 | XCB_KEY_BUT_MASK_BUTTON_2 |
                                  XCB_KEY_BUT_MASK_BUTTON_3)) != 0;
        return true;
    }

    bool setPanelRole(WId id, const QRect &geometry, bool bottomEdge = false) const {
        excludeFromShadow(id);
        if (!valid_ || !id || geometry.width() <= 0 || geometry.height() <= 0 ||
            screenWidth_ <= 0 || screenHeight_ <= 0)
            return false;

        if (!connection_ || xcb_connection_has_error(connection_)) {
            qWarning() << "[MRX-X11] Qt's native XCB connection is unavailable";
            return false;
        }

        const int startX = qBound(0, geometry.x(), screenWidth_ - 1);
        const int endX = qBound(0, geometry.x() + geometry.width() - 1, screenWidth_ - 1);
        if (startX > endX)
            return false;

        // EWMH partial top struts are root-relative. MRX WM converts this
        // root edge into a monitor-local reservation using the monitor origin.
        const uint32_t top = static_cast<uint32_t>(
            qBound(0, geometry.y() + geometry.height(), screenHeight_));
        const uint32_t bottom = static_cast<uint32_t>(
            qBound(0, screenHeight_ - geometry.y(), screenHeight_));
        const uint32_t first = static_cast<uint32_t>(startX);
        const uint32_t last = static_cast<uint32_t>(endX);
        const uint32_t strut[12] = {
            0, 0, bottomEdge ? 0 : top, bottomEdge ? bottom : 0,
            0, 0, 0, 0,
            bottomEdge ? 0 : first, bottomEdge ? 0 : last,
            bottomEdge ? first : 0, bottomEdge ? last : 0
        };
        // Legacy struts cannot express a monitor-local horizontal range.
        const uint32_t legacyTop =
            (!bottomEdge && startX == 0 && endX == screenWidth_ - 1 && geometry.y() == 0)
                ? static_cast<uint32_t>(geometry.height()) : 0;
        const uint32_t legacyStrut[4] = {0, 0, legacyTop, 0};
        xcb_connection_t *connection = connection_;
        const xcb_window_t window = static_cast<xcb_window_t>(id);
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
        xcb_atom_t shadow = XCB_ATOM_NONE;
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
        return reply ? reply->atom : static_cast<xcb_atom_t>(XCB_ATOM_NONE);
    }

    xcb_connection_t *connection_ = nullptr; // Borrowed from QGuiApplication.
    Display *display_ = nullptr; // Borrowed from QGuiApplication.
    Atoms atoms_;
    int screenWidth_ = 0;
    int screenHeight_ = 0;
    bool valid_ = false;
    bool compositingAvailable_ = false;
    bool xfixesAvailable_ = false;
};
class PopupView final : public QQuickView {
public:
    explicit PopupView(QQmlEngine *engine) : QQuickView(engine, nullptr) {}

    void setDismissHandler(std::function<void(const char *)> handler) {
        dismissHandler_ = std::move(handler);
    }

    void setOutsideDismissEnabled(bool enabled) { outsideDismissEnabled_ = enabled; }
    // Notch motion: the panel drops out of the top bar and rises back into it. Only the
    // window position and opacity change, so the shape and the QML stay untouched.
    // With MRX's own compositor running, it animates the popup (it paces frames with the
    // display); the window then only appears and disappears.
    void setNativeSlide(bool native) { nativeSlide_ = native; }
    void slideIn(const QPoint &target) {
        stopSlide();
        closing_ = false;
        if (nativeSlide_) {
            setPosition(target);
            setOpacity(1.0);
            return;
        }
        setOpacity(0.0);
        setPosition(target - QPoint(0, kTravel));
        slide_ = new QVariantAnimation(this);
        slide_->setDuration(300);
        slide_->setEasingCurve(QEasingCurve::OutQuart);
        slide_->setStartValue(0.0);
        slide_->setEndValue(1.0);
        connect(slide_, &QVariantAnimation::valueChanged, this, [this, target](const QVariant &v) {
            const double t = v.toDouble();
            setPosition(target - QPoint(0, int(kTravel * (1.0 - t) + 0.5)));
            setOpacity(qMin(1.0, t * 1.8));
        });
        slide_->start(QAbstractAnimation::DeleteWhenStopped);
    }
    // While a file is being dragged out of the panel, focus and pointer events must not close it.
    void setBusy(bool busy) { busy_ = busy; }
    void dismiss(const char *reason) {
        if (busy_ && std::string(reason) != "toggle" && std::string(reason) != "monitor-removed")
            return;
        if (!dismissHandler_) {
            hide();
            return;
        }
        if (!isVisible() || closing_) {
            if (!closing_)
                dismissHandler_(reason);
            return;
        }
        if (nativeSlide_) {
            dismissHandler_(reason);
            return;
        }
        closing_ = true;
        stopSlide();
        const QPoint from = position();
        slide_ = new QVariantAnimation(this);
        slide_->setDuration(150);
        slide_->setEasingCurve(QEasingCurve::InCubic);
        slide_->setStartValue(0.0);
        slide_->setEndValue(1.0);
        connect(slide_, &QVariantAnimation::valueChanged, this, [this, from](const QVariant &v) {
            const double t = v.toDouble();
            setPosition(from - QPoint(0, int(kTravel * t + 0.5)));
            setOpacity(1.0 - t);
        });
        const std::string why = reason;
        connect(slide_, &QVariantAnimation::finished, this, [this, from, why] {
            closing_ = false;
            dismissHandler_(why.c_str());
            setPosition(from);
            setOpacity(1.0);
        });
        slide_->start(QAbstractAnimation::DeleteWhenStopped);
    }

protected:
    // While a popup holds the keyboard the window manager never sees the Super key, so a tap
    // of Super closes the popup from here (the same tap opened it).
    void keyReleaseEvent(QKeyEvent *event) override {
        const bool isSuper = event->key() == Qt::Key_Super_L || event->key() == Qt::Key_Super_R ||
                             event->key() == Qt::Key_Meta;
        if (isSuper && !event->isAutoRepeat()) {
            const bool tap = superClean_;
            superClean_ = false;
            if (tap) {
                dismiss("super-tap");
                event->accept();
                return;
            }
        }
        QQuickView::keyReleaseEvent(event);
    }

    void keyPressEvent(QKeyEvent *event) override {
        const bool isSuper = event->key() == Qt::Key_Super_L || event->key() == Qt::Key_Super_R ||
                             event->key() == Qt::Key_Meta;
        if (isSuper) {
            if (!event->isAutoRepeat())
                superClean_ = true;
        } else {
            superClean_ = false;
        }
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
    static constexpr int kTravel = 34;
    void stopSlide() {
        if (slide_) {
            QObject::disconnect(slide_.data(), nullptr, this, nullptr);
            slide_->stop();
        }
        slide_.clear();
    }
    QPointer<QVariantAnimation> slide_;
    bool closing_ = false;
    bool nativeSlide_ = true; // the compositor is on unless the settings say off (see setNativeSlide); false would animate twice before the first snapshot
    bool busy_ = false;
    std::function<void(const char *)> dismissHandler_;
    bool outsideDismissEnabled_ = false;
    bool superClean_ = false;
};

} // namespace


class PanelView final : public QQuickView {
public:
    explicit PanelView(QQmlEngine *engine) : QQuickView(engine, nullptr) {}

protected:
    void closeEvent(QCloseEvent *event) override {
        std::fprintf(stderr, "[MRX-DIAG] panel closeEvent spontaneous=%d accepted_before=%d\n",
                     event->spontaneous() ? 1 : 0, event->isAccepted() ? 1 : 0);
        std::fflush(stderr);
        QQuickView::closeEvent(event);
        std::fprintf(stderr, "[MRX-DIAG] panel closeEvent accepted_after=%d\n",
                     event->isAccepted() ? 1 : 0);
        std::fflush(stderr);
    }
};

// The part of an edge window that takes the pointer: the open card, or the thin strip at the
// screen edge. The window itself never changes size. Resizing a mapped window makes the
// compositor keep the old picture until the client has painted at the new size, which showed
// as a ghost and a blink when a panel closed. So the window is as large as the open panel can
// be, and everything outside the live rectangle is transparent and, by its X input shape,
// click-through: pointer events there go to the windows underneath. Without alpha (no
// compositor) the bounding shape cuts the same rectangle out.
static void applyEdgeShape(QQuickView *view, const X11SurfaceAdapter &x11, const QRect &live) {
    if (!view || !view->winId() || live.isEmpty())
        return;
    if (!x11.setPanelInputRegion(view->winId(), {live}))
        qWarning() << "[MRX-EDGE] could not set the input shape";
    if (view->property("mrxOpaqueShape").toBool())
        x11.setSurfaceShape(view->winId(), {Surface{live, 0}});
}

// Lets an edge panel's QML tell the shell which part of its window is live (edge panels), or
// widen and narrow its window (the dock).
class EdgeHost final : public QObject {
    Q_OBJECT
public:
    using QObject::QObject;
    std::function<void(bool)> onWide;                  // the dock
    std::function<void(bool, const QRect &)> onShape;  // edge panels
    // The pointer's real position, because a window that moves under a still
    // pointer leaves Qt's hover state stale until the next motion. For an edge panel only the
    // live rectangle counts, not the transparent rest of its window.
    Q_INVOKABLE bool pointerInside() const {
        const auto *window = qobject_cast<const QWindow *>(parent());
        if (!window)
            return false;
        if (hasLive_)
            return QRect(window->position() + live_.topLeft(), live_.size()).contains(QCursor::pos());
        return window->geometry().contains(QCursor::pos());
    }
    // 0: the pointer is on the live card; 1: outside it; 2: outside it with a button down.
    // After a drag-out the panel stays open until the pointer is back on it or a click lands outside.
    std::function<bool()> buttonDown;
    Q_INVOKABLE int pointerState() const {
        if (pointerInside())
            return 0;
        return buttonDown && buttonDown() ? 2 : 1;
    }
    Q_INVOKABLE void setWide(bool wide) {
        if (onWide)
            onWide(wide);
    }
    // Edge panels: the card (x, y, w, h in window coordinates) is out, or only the strip is live.
    Q_INVOKABLE void setLive(bool open, int x, int y, int w, int h) {
        live_ = open ? QRect(x, y, w, h) : QRect();
        hasLive_ = open;
        if (onShape)
            onShape(open, live_);
    }

private:
    QRect live_;
    bool hasLive_ = false;
};

class PopupController final : public QObject {
    Q_OBJECT
public:
    PopupController(PopupView *popup, QByteArray mode, X11SurfaceAdapter *x11, QObject *parent = nullptr)
        : QObject(parent), popup_(popup), mode_(std::move(mode)), x11_(x11) {
        popup_->setDismissHandler([this](const char *reason) {
            popup_->setMouseGrabEnabled(false);
            popup_->setKeyboardGrabEnabled(false);
            popup_->hide();
            if (outsideTimer_)
                outsideTimer_->stop(); // no pointer queries once no popup is open
            activeMonitor_.clear();
            qInfo().noquote() << "[MRX-POPUP] dismissed=" << reason;
        });

        QObject::connect(popup_, &QWindow::activeChanged, this, [this] {
            if (mode_ != "utility")
                return;
            if (popup_->isActive()) {
                popupWasActive_ = true;
            } else if (popupWasActive_ && popup_->isVisible()) {
                // Moving or resizing the popup for another page can drop focus for a moment;
                // that is not the user leaving it.
                if (QDateTime::currentMSecsSinceEpoch() < focusGraceUntil_)
                    return;
                popupWasActive_ = false;
                // A Super press takes the keyboard for the window manager, which closes the
                // popup by focus loss; the tap's release then asks for the launcher again.
                // Remember this so that request is read as the close, not as a new open.
                focusOutAt_ = QDateTime::currentMSecsSinceEpoch();
                focusOutPage_ = popup_->rootObject() ? popup_->rootObject()->property("page").toString() : QString();
                popup_->dismiss("focus-out");
            }
        });
    }

    void registerPanel(const QString &monitorName, QQuickView *panel) {
        if (!monitorName.isEmpty() && panel)
            panels_.insert(monitorName, panel);
        if (!warmed_ && panel) {
            warmed_ = true;
            // The first popup of a session builds its window and scene graph while it is
            // being shown, which flashes the wallpaper square before the panel. Build it
            // once, invisibly (opacity 0), a moment after start-up.
            QTimer::singleShot(3000, this, [this, panel] {
                if (popup_->isVisible() || !panel->isVisible())
                    return;
                popup_->setOpacity(0.0);
                popup_->resize(460, 300);
                popup_->setPosition(panel->geometry().topLeft() + QPoint(20, panel->height() + 12));
                popup_->show();
                QTimer::singleShot(160, popup_, [this] {
                    if (activeMonitor_.isEmpty()) {
                        popup_->hide();
                        popup_->setOpacity(1.0);
                    }
                });
            });
        }
    }

    void unregisterPanel(const QString &monitorName) {
        if (activeMonitor_ == monitorName) {
            if (popup_->isVisible())
                popup_->dismiss("monitor-removed");
            popup_->setTransientParent(nullptr);
            activeMonitor_.clear();
        }
        panels_.remove(monitorName);
    }

    void setOpaqueShapeFallback(bool enabled) { opaqueShapeFallback_ = enabled; }

    Q_INVOKABLE void closePopup() { popup_->dismiss("button"); }
    // A file is being dragged out of the panel: it stays open until the drop, wherever the pointer
    // goes. The native drag takes the pointer from the item, so the end comes from the drop itself;
    // a guard lets go after 10 s so the panel can never stay stuck open.
    Q_INVOKABLE void setDragging(bool dragging) {
        if (!dragGuard_) {
            dragGuard_ = new QTimer(this);
            dragGuard_->setSingleShot(true);
            dragGuard_->setInterval(10000);
            connect(dragGuard_, &QTimer::timeout, this, [this] { popup_->setBusy(false); });
        }
        popup_->setBusy(dragging);
        if (dragging)
            dragGuard_->start();
        else
            dragGuard_->stop();
    }

    Q_INVOKABLE void showPopup(const QString &monitorName) {
        showPage(monitorName, QStringLiteral("system"), QSize(360, 356));
    }

    // The old dashboard is gone: every route opens the control centre.
    // The bar's screenshot button: saves a PNG in ~/Pictures/Screenshots and copies
    // it to the clipboard (maim + xclip, as the Print key does).
    Q_INVOKABLE void takeScreenshot(bool region) {
        // Picks whichever capture tool exists; says so on screen when none does.
        const QString script = QStringLiteral(
            "dir=\"$HOME/Pictures/Screenshots\"; mkdir -p \"$dir\"; "
            "file=\"$dir/mrx-$(date +%s%N | cut -c1-13).png\"; sleep %4; "
            "if command -v maim >/dev/null; then maim %1 \"$file\"; "
            "elif command -v scrot >/dev/null; then scrot %2 \"$file\"; "
            "elif command -v import >/dev/null; then import %3 \"$file\"; "
            "else notify-send -a MRX 'Screenshot needs maim' 'Install it:  sudo pacman -S maim xclip' 2>/dev/null; exit 1; fi; "
            "if [ -s \"$file\" ]; then xclip -selection clipboard -t image/png -i \"$file\" 2>/dev/null; "
            "notify-send -a MRX 'Screenshot saved' \"$file\" 2>/dev/null; fi; true")
                                   .arg(region ? QStringLiteral("--select") : QString(),
                                        region ? QStringLiteral("--select") : QString(),
                                        region ? QString() : QStringLiteral("-window root"))
                                   // Time to move the pointer off an edge panel before a full-screen shot.
                                   .arg(region ? QStringLiteral("0.3") : QStringLiteral("0.8"));
        // Never photograph our own popup.
        if (popup_->isVisible())
            popup_->dismiss("screenshot");
        QProcess::startDetached(QStringLiteral("sh"), {QStringLiteral("-c"), script});
    }

    // Hover cards for the bar's readings (CPU/memory graphs and so on).
    Q_INVOKABLE void showHover(const QString &kind, const QString &monitorName) {
        if (popup_->isVisible() && popup_->rootObject() &&
            popup_->rootObject()->property("page").toString() != QStringLiteral("stat"))
            return; // never replace a panel the user opened
        if (popup_->rootObject())
            popup_->rootObject()->setProperty("statKind", kind);
        const bool resource = kind == QLatin1String("cpu") || kind == QLatin1String("memory") ||
                              kind == QLatin1String("gpu") || kind == QLatin1String("disk");
        showPage(monitorName, QStringLiteral("stat"), QSize(300, !resource ? 126 : (kind == QLatin1String("cpu") || kind == QLatin1String("memory")) ? 332 : 268), true);
    }
    Q_INVOKABLE void hideHover() {
        if (popup_->isVisible() && popup_->rootObject() &&
            popup_->rootObject()->property("page").toString() == QStringLiteral("stat"))
            popup_->dismiss("hover-end");
    }

    // The control centre opens when the pointer rests on its bar island and closes a
    // moment after the pointer has left both the island and the panel. A click on the
    // island while it is out keeps it open (it stops following the pointer).
    Q_INVOKABLE void hoverControl(bool on, const QString &monitorName) {
        triggerHeld_ = on;
        if (!on || mode_ == "popup") // popup mode grabs the pointer; only a click opens there
            return;
        if (popup_->isVisible())
            return;
        showPage(monitorName, QStringLiteral("control"), QSize(460, lastControlHeight_), true, false);
        if (!popup_->isVisible())
            return;
        hoverOpened_ = true;
        leftMs_ = 0;
        if (!hoverTimer_) {
            hoverTimer_ = new QTimer(this);
            hoverTimer_->setInterval(80);
            connect(hoverTimer_, &QTimer::timeout, this, [this] {
                const bool control = popup_->isVisible() && popup_->rootObject() &&
                                     popup_->rootObject()->property("page").toString() == QLatin1String("control");
                if (!hoverOpened_ || !control) {
                    hoverTimer_->stop();
                    hoverOpened_ = false;
                    return;
                }
                const QPoint cursor = QCursor::pos();
                const bool inside = popup_->geometry().adjusted(-10, -16, 10, 10).contains(cursor);
                leftMs_ = (inside || triggerHeld_) ? 0 : leftMs_ + hoverTimer_->interval();
                if (leftMs_ >= 380) {
                    hoverTimer_->stop();
                    hoverOpened_ = false;
                    popup_->dismiss("hover-end");
                }
            });
        }
        hoverTimer_->start();
    }

    // The control centre asks for the height its current page needs.
    Q_INVOKABLE void fitHeight(int height) {
        if (height >= 200)
            lastControlHeight_ = height; // the next open starts at this size
        if (!popup_->isVisible() || height < 200 || height == popup_->height())
            return;
        // Keep the top-left corner where it was opened; only the height changes.
        popup_->setGeometry(QRect(popupPos_, QSize(popup_->width(), height)));
        if (opaqueShapeFallback_) {
            QTimer::singleShot(0, popup_, [this] {
                if (x11_)
                    x11_->setSurfaceShape(popup_->winId(), collectSurfaces(popup_));
            });
        }
    }

    Q_INVOKABLE void showDashboard(const QString &monitorName) {
        showPage(monitorName, QStringLiteral("control"), QSize(460, lastControlHeight_));
    }

    // A keyboard request from the WM, or a button on the edge rail.
    Q_INVOKABLE void showRequested(const QString &action, const QString &monitorName) {
        // The same request while that page is open closes it (Super opens and
        // closes the launcher; the bar buttons toggle their panels).
        int tab = -1; // -1: no tab asked for, so the control centre opens where it was left
        QString page = action == QStringLiteral("dashboard") ? QStringLiteral("control") : action;
        if (action.startsWith(QStringLiteral("control:"))) {
            page = QStringLiteral("control");
            tab = action.mid(8).toInt();
        }
        if (page == QStringLiteral("launcher") && focusOutPage_ == page &&
            QDateTime::currentMSecsSinceEpoch() - focusOutAt_ < 600) {
            focusOutPage_.clear(); // the Super tap that just closed the launcher by focus loss
            return;
        }
        if (popup_->isVisible() && popup_->rootObject() &&
            popup_->rootObject()->property("page").toString() == page &&
            popup_->rootObject()->property("monitorName").toString() == monitorName) {
            if (page == QStringLiteral("control") && action.startsWith(QStringLiteral("control:")) && tab >= 0 &&
                popup_->rootObject()->property("controlTab").toInt() != tab) {
                popup_->rootObject()->setProperty("controlTab", tab); // switch tab in place
                QMetaObject::invokeMethod(popup_->rootObject(), "applyControlTab");
                return;
            }
            if (hoverOpened_ && page == QStringLiteral("control")) {
                hoverOpened_ = false; // a click keeps a hover-opened panel open
                popup_->requestActivate();
                startOutsideWatch(); // now only a click away can close the pinned panel
                return;
            }
            popup_->dismiss("toggle");
            return;
        }
        if (popup_->rootObject() && tab >= 0)
            popup_->rootObject()->setProperty("controlTab", tab);
        if (page == QStringLiteral("control")) {
            showPage(monitorName, page, QSize(460, lastControlHeight_));
            return;
        }
        if (action == QStringLiteral("launcher"))
            showLauncher(monitorName);
        else if (action == QStringLiteral("dashboard"))
            showDashboard(monitorName);
        else if (action == QStringLiteral("settings"))
            showPage(monitorName, action, QSize(1240, 800));
        else if (action == QStringLiteral("clipboard"))
            showPage(monitorName, action, QSize(420, 500));
        else if (action == QStringLiteral("session"))
            showPage(monitorName, action, QSize(460, 350));
        else if (action == QStringLiteral("wallpaper"))
            showPage(monitorName, action, QSize(920, 380));
        else if (action == QStringLiteral("processes"))
            showPage(monitorName, action, QSize(420, 460));
        else if (action == QStringLiteral("displays") || action == QStringLiteral("game"))
            showPage(monitorName, action, QSize(360, 260));
        else if (action == QStringLiteral("glyph"))
            showPage(monitorName, action, QSize(360, 340));
        else if (action == QStringLiteral("notifications"))
            showPage(monitorName, action, QSize(360, 420));
        else if (action == QStringLiteral("control"))
            showPage(monitorName, action, QSize(460, 580));
    }

    Q_INVOKABLE void showLauncher(const QString &monitorName) {
        showPage(monitorName, QStringLiteral("launcher"), QSize(420, 500));
    }

    // A grabbing popup would otherwise stay above the application it started.
    void dismissLauncherAfterLaunch() {
        if (popup_->isVisible() && popup_->rootObject() &&
            popup_->rootObject()->property("page").toString() == QStringLiteral("launcher"))
            popup_->dismiss("application-launched");
    }

private:
    void showPage(const QString &monitorName, const QString &page, const QSize &size, bool hover = false, bool corner = true) {
        QQuickView *panel = panels_.value(monitorName, nullptr);
        if (!panel || !panel->isVisible()) {
            qWarning().noquote() << "[MRX-POPUP] no visible panel for monitor" << monitorName;
            return;
        }
        if (hover && outsideTimer_)
            outsideTimer_->stop(); // hover cards do not use pinned-popup outside-click polling
        activeMonitor_ = monitorName;
        if (popup_->rootObject()) {
            popup_->rootObject()->setProperty("monitorName", monitorName);
            popup_->rootObject()->setProperty("page", page);
        }
        QSize fitted = size;
        if (const QScreen *screen = panel->screen())
            fitted = size.boundedTo(screen->geometry().size() - QSize(40, 120)).expandedTo(QSize(1040, 640).boundedTo(size));
        popup_->resize(fitted);
        if (popup_->transientParent() != panel)
            popup_->setTransientParent(panel); // re-parenting a shown window remaps it
        focusGraceUntil_ = QDateTime::currentMSecsSinceEpoch() + 500;
        // Pages open under their centred button; System Center sits at the right.
        const int offset = page != QStringLiteral("system")
                               ? (panel->width() - popup_->width()) / 2
                               : panel->width() - popup_->width() - 24;
        int x = panel->geometry().x() + qMax(8, offset);
        if ((hover && corner) || page == QStringLiteral("notifications"))
            x = panel->geometry().x() + panel->width() - popup_->width() - 12; // top right corner
        // Wide pages (Settings) are wider than a half-screen panel: centre them on
        // the monitor and keep them inside it.
        if (const QScreen *screen = panel->screen()) {
            const QRect area = screen->geometry();
            // The notification panel stays at the top right even when the bar panel it opens
            // from (the status cluster) is narrower than the panel.
            if (!hover && page != QStringLiteral("notifications") && popup_->width() > panel->width() - 16)
                x = area.x() + (area.width() - popup_->width()) / 2;
            if (page == QStringLiteral("session") || page == QStringLiteral("wallpaper"))
                x = area.x() + (area.width() - popup_->width()) / 2;
            x = qBound(area.x() + 8, x, qMax(area.x() + 8, area.right() - popup_->width() - 8));
        }
        int y = panel->geometry().y() + panel->height() + 12;
        if ((page == QStringLiteral("session") || page == QStringLiteral("wallpaper")) && panel->screen()) {
            const QRect area = panel->screen()->geometry();
            y = area.y() + (area.height() - popup_->height()) / 2 - 20;
        }
        popupPos_ = QPoint(x, y);
        popup_->setPosition(popupPos_);
        popup_->show();
        popup_->slideIn(popupPos_);
        if (opaqueShapeFallback_) {
            // Twice: the QML root can still be resizing to the new page on the first pass.
            for (const int delay : {0, 70}) {
                QTimer::singleShot(delay, popup_, [this] {
                    if (!popup_->isVisible())
                        return;
                    if (!x11_ || !x11_->setSurfaceShape(popup_->winId(), collectSurfaces(popup_))) {
                        qWarning() << "[MRX-X11] Could not update resized popup rounded shape";
                    }
                });
            }
        }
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
            if (!hover) {
                popup_->requestActivate(); // a hover card must not steal focus
                QTimer::singleShot(200, popup_, [this] {
                    if (popup_->isVisible() && !popup_->isActive())
                        popup_->requestActivate();
                });
            }
            // Hover cards close on pointer leave; only pinned popups need outside-click polling.
            if (!hover)
                startOutsideWatch();
        }
        if (popup_->rootObject())
            QMetaObject::invokeMethod(popup_->rootObject(), "reveal");
        // Reset on every show: the pooled popup keeps its page between opens.
        if (page == QStringLiteral("launcher") && popup_->rootObject())
            QMetaObject::invokeMethod(popup_->rootObject(), "resetLauncher");
        qInfo().noquote() << "[MRX-POPUP] shown mode=" << mode_ << " page=" << page
                          << " monitor=" << monitorName;
    }

private:
    void startOutsideWatch() {
        if (!x11_)
            return;
        if (!outsideTimer_) {
            outsideTimer_ = new QTimer(this);
            outsideTimer_->setInterval(20);
            connect(outsideTimer_, &QTimer::timeout, this, [this] {
                if (!popup_->isVisible()) {
                    outsideTimer_->stop();
                    return;
                }
                int x = 0, y = 0;
                bool pressed = false;
                if (!x11_->queryPointer(x, y, pressed))
                    return;
                const bool fresh = pressed && !outsidePressed_;
                outsidePressed_ = pressed;
                if (!fresh)
                    return;
                const QPoint point(x, y);
                if (popup_->geometry().contains(point))
                    return;
                // The bar buttons toggle their own popups.
                for (QQuickView *panel : std::as_const(panels_))
                    if (panel->isVisible() && panel->geometry().contains(point))
                        return;
                popup_->dismiss("outside-click");
            });
        }
        outsidePressed_ = true; // the click that opened the popup is still down
        outsideTimer_->start();
    }

    bool triggerHeld_ = false, hoverOpened_ = false;
    int leftMs_ = 0;
    QTimer *hoverTimer_ = nullptr;
    int lastControlHeight_ = 562; // DsControl.desiredHeight (550) plus the popup surface inset (12); must equal what fitControl() reports
    QPoint popupPos_;
    bool warmed_ = false;
    QTimer *outsideTimer_ = nullptr;
    bool outsidePressed_ = false;
    qint64 focusGraceUntil_ = 0;
    qint64 focusOutAt_ = 0;
    QTimer *dragGuard_ = nullptr;
    QString focusOutPage_;
    PopupView *popup_ = nullptr;
    QByteArray mode_;
    X11SurfaceAdapter *x11_ = nullptr;
    bool opaqueShapeFallback_ = false;
    QHash<QString, QQuickView *> panels_;
    QString activeMonitor_;
    bool popupWasActive_ = false;
};

namespace {

// Software drawing makes everything slow and hot, usually because the graphics driver is missing
// or not loaded. Say so once per start, in the log and as one notification; nothing is saved.
void warnSoftwareRendering(const QString &why) {
    static std::atomic<bool> warned{false};
    if (warned.exchange(true))
        return;
    qWarning().noquote() << "[MRX-RENDERER] WARNING: the shell is drawing with the CPU (" << why
                         << "). Check that the graphics driver is installed and loaded.";
    QProcess::startDetached(QStringLiteral("notify-send"),
        {QStringLiteral("-u"), QStringLiteral("critical"), QStringLiteral("-a"), QStringLiteral("MRX"),
         QStringLiteral("Graphics are running in software mode"),
         QStringLiteral("The MRX shell is drawing with the CPU, so it will feel slow. Check that your graphics driver is installed and loaded (run mrx-diagnose for details).")});
}

void logRenderer(QQuickWindow *window) {
    const auto api = window->rendererInterface()->graphicsApi();
    if (api == QSGRendererInterface::Software) {
        qInfo().noquote() << "[MRX-RENDERER] API= Software";
        warnSoftwareRendering(QStringLiteral("software scene graph"));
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
    if (software)
        warnSoftwareRendering(renderer);
}

} // namespace

static QElapsedTimer g_startupClock;

int main(int argc, char **argv) {
    g_startupClock.start();
    // Started as `mrx-lock` (a link to this binary) or with --lock: be the locker.
    {
        const QByteArray program = QByteArray(argv[0]);
        bool lockMode = program.endsWith("mrx-lock");
        for (int i = 1; i < argc; ++i)
            lockMode = lockMode || QByteArray(argv[i]) == "--lock";
        if (lockMode)
            return mrxLockMain(argc, argv);
    }
    std::fprintf(stderr, "[MRX-DIAG] main entered argc=%d\n", argc);
    std::fflush(stderr);
    QByteArray renderLoop = "auto";
    QByteArray popupMode = "utility";
    QByteArray graphicsApi = "opengl";
    int exitAfterMs = -1;
    for (int i = 1; i < argc; ++i) {
        const QByteArray arg(argv[i]);
        if (arg.startsWith("--render-loop=")) renderLoop = arg.mid(14);
        else if (arg.startsWith("--popup-mode=")) popupMode = arg.mid(13);
        else if (arg.startsWith("--graphics-api=")) graphicsApi = arg.mid(15);
        else if (arg.startsWith("--exit-after-ms=")) {
            bool ok = false;
            const int value = arg.mid(16).toInt(&ok);
            if (!ok || value < 1 || value > 60'000) {
                qCritical() << "Invalid --exit-after-ms value; use 1..60000.";
                return 2;
            }
            exitAfterMs = value;
        }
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
    std::fprintf(stderr, "[MRX-DIAG] QGuiApplication constructed\n");
    std::fflush(stderr);
    // Make Qt runtime diagnostics deterministic in headless/Xvfb and interactive sessions.
    // Debug categories are very noisy, so a real session only gets them on request.
    QLoggingCategory::setFilterRules(
        qEnvironmentVariableIntValue("MRX_QT_DEBUG") == 1
            ? QStringLiteral("*.debug=true\n*.info=true")
            : QStringLiteral("*.debug=false\n*.info=true"));
    qInstallMessageHandler(mrxQtMessageHandler);
    qInfo() << "[MRX-STARTUP] QGuiApplication constructed" << "@" << g_startupClock.elapsed() << "ms";
    const auto logScreen = [](const char *event, QScreen *screen) {
        if (!screen)
            return;
        qInfo().noquote() << "[MRX-SCREEN]" << event << "name=" << screen->name()
                          << "geometry=" << screen->geometry()
                          << "dpr=" << screen->devicePixelRatio();
    };
    qInfo() << "[MRX-SCREEN] initial count=" << QGuiApplication::screens().size();
    for (QScreen *screen : QGuiApplication::screens())
        logScreen("initial", screen);
    QObject::connect(&app, &QGuiApplication::screenAdded, &app,
                     [logScreen](QScreen *screen) { logScreen("added", screen); });
    QObject::connect(&app, &QGuiApplication::screenRemoved, &app,
                     [logScreen](QScreen *screen) { logScreen("removed", screen); });

    QCoreApplication::setApplicationName("mrx-qtquick-probe");
    QQuickWindow::setDefaultAlphaBuffer(true);
    QQuickWindow::setGraphicsApi(graphicsApi == "opengl"
        ? QSGRendererInterface::OpenGL : QSGRendererInterface::Software);

    // Keep the IPC object alive until after the shared QML engine is destroyed.
    IpcClient ipc;
    QQmlEngine engine;
    AppIconProvider::chooseTheme();
    engine.addImageProvider(QStringLiteral("appicon"), new AppIconProvider);
    engine.addImageProvider(QStringLiteral("notifimg"), new NotificationImageProvider);
    X11SurfaceAdapter x11;
    qInfo() << "[MRX-STARTUP] initializing isolated X11 surface adapter" << "@" << g_startupClock.elapsed() << "ms";
    std::fprintf(stderr, "[MRX-DIAG] X11 adapter valid=%d\n", x11.valid() ? 1 : 0);
    std::fflush(stderr);
    if (!x11.valid()) {
        qCritical() << "[MRX-X11] XCB adapter unavailable; run inside an X11 session";
        return 3;
    }
    qInfo() << "[MRX-STARTUP] X11 surface adapter ready" << "@" << g_startupClock.elapsed() << "ms";
    const bool compositingAvailable = x11.compositorAvailable();
    qInfo().noquote() << "[MRX-X11] compositor-selection-owner=" << compositingAvailable;
    QObject::connect(&ipc, &IpcClient::actionFailed, &app, [](const QString &message) {
        qWarning().noquote() << "[MRX-IPC]" << message;
    });
    ipc.start();
    qInfo() << "[MRX-STARTUP] IPC client started asynchronously" << "@" << g_startupClock.elapsed() << "ms";

    QObject::connect(&app, &QGuiApplication::lastWindowClosed, &app, [] {
        std::fprintf(stderr, "[MRX-DIAG] QGuiApplication lastWindowClosed emitted\n");
        std::fflush(stderr);
    });
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app, [] {
        std::fprintf(stderr, "[MRX-DIAG] QCoreApplication aboutToQuit emitted\n");
        std::fflush(stderr);
    });


    // The session sets MRX_SPLASH=1 for its first shell start only. The first
    // snapshot says whether animations are wanted.
    if (qEnvironmentVariableIntValue("MRX_SPLASH") == 1) {
        auto *connection = new QMetaObject::Connection;
        *connection = QObject::connect(&ipc, &IpcClient::snapshotChanged, &app,
                                       [&ipc, &engine, connection] {
            QObject::disconnect(*connection);
            delete connection;
            const QVariantMap animation =
                ipc.settings().value(QStringLiteral("animation")).toMap();
            QScreen *screen = QGuiApplication::primaryScreen();
            if (!screen || !animation.value(QStringLiteral("enabled"), true).toBool())
                return;
            auto *splash = new QQuickView(&engine, nullptr);
            splash->setTitle(QStringLiteral("MRX Splash"));
            splash->setFlags(Qt::FramelessWindowHint | Qt::X11BypassWindowManagerHint);
            splash->setColor(QColor("#050505"));
            splash->setScreen(screen);
            splash->setGeometry(screen->geometry());
            splash->setResizeMode(QQuickView::SizeRootObjectToView);
            splash->setInitialProperties({{QStringLiteral("distroLogo"), distroLogoUrl()},
                                          {QStringLiteral("userName"), qEnvironmentVariable("USER")}});
            splash->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/splash.qml")));
            if (splash->status() != QQuickView::Ready) {
                qWarning() << "[MRX-SPLASH] QML failed" << splash->errors();
                delete splash;
                return;
            }
            QObject::connect(splash->rootObject(), SIGNAL(finished()), splash, SLOT(deleteLater()));
            // Never leave the desktop covered if the animation stalls.
            QTimer::singleShot(4000, splash, &QObject::deleteLater);
            splash->show();
            splash->raise();
            qInfo() << "[MRX-SPLASH] shown";
        });
    }

    // Logout, restart and shut down play a goodbye before the command is sent.
    QObject::connect(&ipc, &IpcClient::farewell, &app, [&engine, compositingAvailable](const QString &kind) {
        QScreen *screen = QGuiApplication::primaryScreen();
        if (!screen)
            return;
        auto *view = new QQuickView(&engine, nullptr);
        view->setTitle(QStringLiteral("MRX Farewell"));
        view->setFlags(Qt::FramelessWindowHint | Qt::X11BypassWindowManagerHint);
        // See-through window so the QML fade-in runs over the desktop; a solid black window would jump to black at once (the blink).
        view->setColor(compositingAvailable ? QColor(Qt::transparent) : QColor("#050505"));
        view->setScreen(screen);
        view->setGeometry(screen->geometry());
        view->setResizeMode(QQuickView::SizeRootObjectToView);
        view->setInitialProperties({{QStringLiteral("kind"), kind},
                                    {QStringLiteral("userName"), qEnvironmentVariable("USER")}});
        view->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/farewell.qml")));
        if (view->status() != QQuickView::Ready) {
            qWarning() << "[MRX-FAREWELL] QML failed" << view->errors();
            delete view;
            return;
        }
        QTimer::singleShot(8000, view, &QObject::deleteLater); // never trap the desktop
        view->show();
        view->raise();
        // Something that restacks windows while this plays (a focus change as the window manager
        // rearranges) must not leave a tiled window above the fade, or the desktop shows through
        // around it as a split. Lift it again as the fade begins and as it ends.
        for (const int ms : {250, 700, 1500})
            QTimer::singleShot(ms, view, [view] { view->raise(); });
    });

    // When Bluetooth turns on (or is already on at login), connect the paired devices that are in
    // range, as Wi-Fi does with a known network. One bounded helper run; nothing is written.
    {
        auto lastOn = std::make_shared<bool>(false);
        QObject::connect(&ipc, &IpcClient::systemChanged, &app, [&ipc, lastOn] {
            const QVariant value = ipc.system().value(QStringLiteral("bluetooth_enabled"));
            const bool on = value.isValid() && value.toBool();
            if (on && !*lastOn)
                QProcess::startDetached(QStringLiteral("mrx-bluetooth"), {QStringLiteral("auto")});
            *lastOn = on;
        });
    }

    PopupView popup(&engine);
    auto *popupController = new PopupController(&popup, popupMode, &x11, &engine);
    QObject::connect(&ipc, &IpcClient::snapshotChanged, &popup, [&ipc, &popup] {
        popup.setNativeSlide(ipc.settings().value(QStringLiteral("compositor")).toMap()
                                 .value(QStringLiteral("backend")).toString() != QLatin1String("off"));
    });
    QObject::connect(&ipc, &IpcClient::applicationLaunched,
                     popupController, &PopupController::dismissLauncherAfterLaunch);
    ClipboardHistory clipboardHistory;
    quitOnTerminationSignals(&app); // logout and shutdown send SIGTERM; quit properly so aboutToQuit work runs
    AiClient aiClient;
    EssentialStore essentialStore;
    SystemTools systemTools;
    // Idle times chosen in Settings are applied to X each session.
    if (essentialStore.pref(QStringLiteral("idle_set"), false).toBool())
        systemTools.applyIdle(essentialStore.pref(QStringLiteral("idle_lock_min"), 5).toInt() * 60,
                              essentialStore.pref(QStringLiteral("idle_off_min"), 10).toInt() * 60);
    if (essentialStore.pref(QStringLiteral("repeat_set"), false).toBool())
        systemTools.applyKeyRepeat(essentialStore.pref(QStringLiteral("repeat_delay"), 300).toInt(),
                                   essentialStore.pref(QStringLiteral("repeat_rate"), 30).toInt());
    QObject::connect(&ipc, &IpcClient::shellRequested,
                     popupController, &PopupController::showRequested);
    QObject::connect(&clipboardHistory, &ClipboardHistory::copied, &popup,
                     [&popup] { popup.dismiss("clipboard-copied"); });
    const QVariantMap popupProperties{
        {QStringLiteral("mrxIpc"), QVariant::fromValue(static_cast<QObject *>(&ipc))},
        {QStringLiteral("compositingAvailable"), compositingAvailable},
        {QStringLiteral("monitorName"), QString()}
    };
    popup.setTitle("MRX Qt Quick Prototype Popup");
    popup.setColor(compositingAvailable ? Qt::transparent : QColor("#0b0b0b"));
    if (popupMode == "popup") {
        popup.setFlags(Qt::Popup | Qt::FramelessWindowHint);
        popup.setOutsideDismissEnabled(true);
    } else {
        popup.setFlags(Qt::Tool | Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint);
    }
    popup.setResizeMode(QQuickView::SizeRootObjectToView);
    QVariantMap popupOnlyProperties = popupProperties;
    popupOnlyProperties.insert(QStringLiteral("tools"),
                               QVariant::fromValue(static_cast<QObject *>(&systemTools)));
    popupOnlyProperties.insert(QStringLiteral("store"),
                               QVariant::fromValue(static_cast<QObject *>(&essentialStore)));
    popupOnlyProperties.insert(QStringLiteral("popupController"),
                               QVariant::fromValue(static_cast<QObject *>(popupController)));
    popupOnlyProperties.insert(QStringLiteral("clipboardHistory"),
                               QVariant::fromValue(static_cast<QObject *>(&clipboardHistory)));
    popup.setInitialProperties(popupOnlyProperties);
    popup.setSource(QUrl("qrc:/qt/qml/MRX/Probe/popup.qml"));
    qInfo() << "[MRX-STARTUP] popup QML source status=" << popup.status() << "@" << g_startupClock.elapsed() << "ms";
    if (popup.status() == QQuickView::Error) {
        qCritical() << popup.errors();
        return 5;
    }
    popup.resize(360, 356);
    popup.create();
    x11.excludeFromShadow(popup.winId());
    const bool popupHasAlphaVisual = x11.windowHasAlphaVisual(popup.winId(), "popup");
    const bool popupNeedsOpaqueShape = !compositingAvailable || !popupHasAlphaVisual;
    popupController->setOpaqueShapeFallback(popupNeedsOpaqueShape);
    if (popupNeedsOpaqueShape) {
        popup.setColor(QColor("#0b0b0b"));
        if (popup.rootObject())
            popup.rootObject()->setProperty("compositingAvailable", false);
        if (!x11.setSurfaceShape(popup.winId(), collectSurfaces(&popup))) {
            qCritical() << "[MRX-X11] Could not preserve rounded popup corners in opaque fallback";
            return 6;
        }
    }
    qInfo() << "[MRX-STARTUP] reusable popup native window created" << "@" << g_startupClock.elapsed() << "ms";
    QObject::connect(&popup, &QQuickWindow::sceneGraphInitialized,
                     &popup, [&popup] { logRenderer(&popup); }, Qt::DirectConnection);

    std::atomic<uint64_t> panelFrames{0};
    std::atomic<uint64_t> popupFrames{0};
    QHash<QString, PanelView *> panels;
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app,
                     [&panels, popupController, &essentialStore, &clipboardHistory] {
        essentialStore.flush();
        clipboardHistory.persist(); // the clipboard history's one write to the SSD
        const QStringList names = panels.keys();
        for (const QString &name : names) {
            popupController->unregisterPanel(name);
            delete panels.take(name);
        }
    });
    auto updatePanelInputRegion = [&x11, &ipc](PanelView *panel) {
        if (!panel)
            return;
        QQuickItem *rootItem = panel->rootObject();
        if (!rootItem)
            return;
        if (panel->property("mrxOpaqueShape").toBool() &&
            !x11.setSurfaceShape(panel->winId(), collectSurfaces(panel)))
            qWarning() << "[MRX-X11] Could not refresh panel surface shape";

        QVector<QRect> inputRects;
        const qreal scale = panel->devicePixelRatio();
        const QRect panelBounds(0, 0, qRound(panel->width() * scale),
                                qRound(panel->height() * scale));
        int workspaceControls = 0;
        int systemControls = 0;
        int launcherControls = 0;
        std::function<void(QQuickItem *)> collectInputItems = [&](QQuickItem *parentItem) {
            const QString name = parentItem->objectName();
            if ((name == QStringLiteral("mrxWorkspaceInput") ||
                 name == QStringLiteral("mrxSystemInput") ||
                 name == QStringLiteral("mrxControlInput") ||
                 name == QStringLiteral("mrxLauncherInput") ||
                 name == QStringLiteral("mrxScreenshotInput") ||
                 name == QStringLiteral("mrxDashboardInput")) && parentItem->isVisible()) {
                const QRectF sceneRect = parentItem->mapRectToScene(parentItem->boundingRect());
                const int left = qFloor(sceneRect.left() * scale);
                const int top = qFloor(sceneRect.top() * scale);
                const int right = qCeil(sceneRect.right() * scale);
                const int bottom = qCeil(sceneRect.bottom() * scale);
                const QRect rect = QRect(left, top, right - left, bottom - top)
                                       .intersected(panelBounds);
                if (!rect.isEmpty()) {
                    inputRects.append(rect);
                    if (name == QStringLiteral("mrxWorkspaceInput"))
                        ++workspaceControls;
                    else if (name == QStringLiteral("mrxLauncherInput"))
                        ++launcherControls;
                    else
                        ++systemControls;
                }
            }
            for (QQuickItem *child : parentItem->childItems())
                collectInputItems(child);
        };
        collectInputItems(rootItem);

        if (systemControls == 0 || launcherControls == 0 ||
            (ipc.sequence() > 0 && workspaceControls == 0)) {
            qWarning() << "[MRX-X11] Missing interactive QML controls for panel input region"
                       << "monitor=" << rootItem->property("monitorName").toString()
                       << "workspaceControls=" << workspaceControls
                       << "systemControls=" << systemControls
                       << "launcherControls=" << launcherControls
                       << "snapshotSequence=" << ipc.sequence();
            return;
        }
        if (!x11.setPanelInputRegion(panel->winId(), inputRects)) {
            qWarning() << "[MRX-X11] Could not apply selective panel input region";
            return;
        }
        if (ipc.sequence() > 0) {
            qInfo().noquote() << "[MRX-X11] panel input region snapshot-ready monitor="
                              << rootItem->property("monitorName").toString()
                              << "workspaceControls=" << workspaceControls
                              << "rectangles=" << inputRects.size();
        } else {
            qInfo().noquote() << "[MRX-X11] panel input region initial monitor="
                              << rootItem->property("monitorName").toString()
                              << "systemControls=" << systemControls
                              << "launcherControls=" << launcherControls
                              << "rectangles=" << inputRects.size();
        }
    };

    auto createPanel = [&](const QString &monitorName, const QRect &geometry) -> PanelView * {
        auto *panel = new PanelView(&engine);
        QObject::connect(panel, &QWindow::visibleChanged, &app, [panel](bool visible) {
            std::fprintf(stderr, "[MRX-DIAG] panel visibleChanged=%d exposed=%d\n",
                         visible ? 1 : 0, panel->isExposed() ? 1 : 0);
            std::fflush(stderr);
        });
        QObject::connect(panel, &QWindow::visibilityChanged, &app,
                         [](QWindow::Visibility visibility) {
            std::fprintf(stderr, "[MRX-DIAG] panel visibilityChanged=%d\n",
                         static_cast<int>(visibility));
            std::fflush(stderr);
        });

        QVariantMap panelProperties = popupProperties;
        panelProperties.insert(QStringLiteral("distroLogo"), distroLogoUrl());
        panelProperties.insert(QStringLiteral("panelWidth"), geometry.width());
        panelProperties.insert(QStringLiteral("monitorName"), monitorName);
        panelProperties.insert(QStringLiteral("tools"),
            QVariant::fromValue(static_cast<QObject *>(&systemTools)));
        panelProperties.insert(QStringLiteral("store"),
            QVariant::fromValue(static_cast<QObject *>(&essentialStore)));
        panelProperties.insert(QStringLiteral("popupController"),
            QVariant::fromValue(static_cast<QObject *>(popupController)));
        panel->setTitle("MRX Qt Quick Prototype Panel");
        panel->setColor(compositingAvailable ? Qt::transparent : QColor("#0b0b0b"));
        panel->setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint |
                        Qt::Tool | Qt::WindowDoesNotAcceptFocus);
        panel->setProperty("_q_xcb_wm_window_type", 0x000004);
        panel->setResizeMode(QQuickView::SizeRootObjectToView);
        panel->setInitialProperties(panelProperties);
        panel->setSource(QUrl("qrc:/qt/qml/MRX/Probe/panel.qml"));
        if (panel->status() == QQuickView::Error) {
            qCritical() << "[MRX-STARTUP] panel QML failed for monitor" << monitorName
                        << panel->errors();
            delete panel;
            return nullptr;
        }
        panel->setGeometry(geometry);
        panel->create();
        const bool panelHasAlphaVisual = x11.windowHasAlphaVisual(panel->winId(), "panel");
        const bool panelNeedsOpaqueShape = !compositingAvailable || !panelHasAlphaVisual;
        panel->setProperty("mrxOpaqueShape", panelNeedsOpaqueShape);
        if (panelNeedsOpaqueShape) {
            panel->setColor(QColor("#0b0b0b"));
            if (panel->rootObject())
                panel->rootObject()->setProperty("compositingAvailable", false);
            if (!x11.setSurfaceShape(panel->winId(), collectSurfaces(panel))) {
                qCritical() << "[MRX-X11] Could not preserve rounded panel corners in opaque fallback"
                            << monitorName;
                delete panel;
                return nullptr;
            }
            // Island size changes are announced by controlsMoved(); updatePanelInputRegion()
            // refreshes the shape and input region without a periodic tree walk.
        }
        qInfo() << "[MRX-STARTUP] panel native window created monitor="
                << monitorName << "geometry=" << geometry << "@" << g_startupClock.elapsed() << "ms";
        if (!x11.setPanelRole(panel->winId(), geometry)) {
            qCritical() << "[MRX-X11] Failed to publish monitor-local dock/strut properties"
                        << monitorName << geometry;
            delete panel;
            return nullptr;
        }
        qInfo() << "[MRX-STARTUP] panel EWMH properties published before map monitor="
                << monitorName << "@" << g_startupClock.elapsed() << "ms";
        QObject::connect(panel, &QQuickWindow::sceneGraphInitialized,
                         panel, [panel] { logRenderer(panel); }, Qt::DirectConnection);
        QObject::connect(panel, &QQuickWindow::frameSwapped, &app,
                         [&panelFrames] { ++panelFrames; });
        popupController->registerPanel(monitorName, panel);
        panels.insert(monitorName, panel);
        panel->show();
        QTimer::singleShot(0, panel, [panel, updatePanelInputRegion] {
            updatePanelInputRegion(panel);
        });
        if (QQuickItem *rootItem = panel->rootObject()) {
            // Chips are rebuilt and resized after the first layout; refresh the region then.
            auto *regionTimer = new QTimer(panel);
            regionTimer->setSingleShot(true);
            regionTimer->setInterval(0);
            QObject::connect(regionTimer, &QTimer::timeout, panel,
                             [panel, updatePanelInputRegion] { updatePanelInputRegion(panel); });
            QObject::connect(rootItem, SIGNAL(controlsMoved()), regionTimer, SLOT(start()));
        }
        qInfo() << "[MRX-STARTUP] panel shown monitor=" << monitorName << "@" << g_startupClock.elapsed() << "ms";
        return panel;
    };

    // One desktop-type window per monitor shows the wallpaper chosen in Rust settings.
    QHash<QString, QQuickView *> wallpapers;
    QHash<QString, QRect> monitorRects;
    // The desktop widgets sit in two small windows per monitor (the column and the disc) so the
    // clock's one-second tick never redraws the monitor-sized picture window. Keys are
    // "<monitor>/<part>". Without a compositor the widgets stay inside the wallpaper window.
    QHash<QString, QQuickView *> widgetWindows;
    const QStringList widgetParts{QStringLiteral("column"), QStringLiteral("disc")};
    auto dropWidgetWindows = [&](const QString &monitor) {
        for (const QString &part : widgetParts) {
            if (QQuickView *view = widgetWindows.take(monitor + QLatin1Char('/') + part)) {
                view->hide();
                view->deleteLater();
            }
        }
    };
    // The window is as big as its part, which QML reports in monitor pixels.
    auto placeWidgetWindow = [](QQuickView *view, const QRect &monitor) {
        if (!view->rootObject())
            return;
        const QRect local = view->rootObject()->property("windowRect").toRectF().toRect();
        const QRect target(monitor.topLeft() + local.topLeft(), local.size());
        if (!local.isEmpty() && view->geometry() != target)
            view->setGeometry(target);
    };
    auto syncWallpapers = [&]() {
        const QString choice = ipc.settings().value(QStringLiteral("appearance")).toMap()
                                   .value(QStringLiteral("wallpaper")).toString();
        QUrl source;
        if (choice == QStringLiteral("manga-dark") || choice == QStringLiteral("manga-light"))
            source = QUrl(QStringLiteral("qrc:/mrx/wallpapers/%1.png").arg(choice));
        else if (choice.startsWith(QLatin1Char('/')))
            source = QUrl::fromLocalFile(choice);

        const QStringList existing = wallpapers.keys();
        for (const QString &name : existing) {
            if (source.isEmpty() || !monitorRects.contains(name)) {
                QQuickView *view = wallpapers.take(name);
                view->hide();
                view->deleteLater();
            }
        }
        const QStringList widgetMonitors = widgetWindows.keys();
        for (const QString &key : widgetMonitors) {
            const QString name = key.left(key.indexOf(QLatin1Char('/')));
            if (source.isEmpty() || !monitorRects.contains(name))
                dropWidgetWindows(name);
        }
        if (source.isEmpty())
            return;
        for (auto it = monitorRects.cbegin(); it != monitorRects.cend(); ++it) {
            // Same rule as before: widgets on screens wider than 900 px, unless hidden.
            const bool wantWidgetWindows = compositingAvailable && !essentialStore.widgetsHidden()
                                           && it.value().width() > 900;
            QQuickView *view = wallpapers.value(it.key(), nullptr);
            const bool created = !view;
            if (created) {
                view = new QQuickView(&engine, nullptr);
                view->setTitle(QStringLiteral("MRX Wallpaper"));
                view->setColor(QColor("#0b0b0b"));
                view->setFlags(Qt::FramelessWindowHint | Qt::Tool | Qt::WindowDoesNotAcceptFocus |
                               Qt::WindowStaysOnBottomHint);
                view->setProperty("_q_xcb_wm_window_type", 0x000002);
                view->setResizeMode(QQuickView::SizeRootObjectToView);
                view->setInitialProperties(
                    {{QStringLiteral("mrxIpc"), QVariant::fromValue(static_cast<QObject *>(&ipc))},
                     {QStringLiteral("store"),
                      QVariant::fromValue(static_cast<QObject *>(&essentialStore))},
                     {QStringLiteral("widgetsInside"), !wantWidgetWindows}});
                view->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/wallpaper.qml")));
                wallpapers.insert(it.key(), view);
                x11.excludeFromShadow(view->winId());
            }
            if (view->geometry() != it.value())
                view->setGeometry(it.value());
            if (view->rootObject() && view->rootObject()->property("source").toUrl() != source) {
                view->rootObject()->setProperty("source", source);
                qInfo() << "[MRX-WALLPAPER] monitor=" << it.key() << "source=" << source.toString();
            }
            if (view->rootObject())
                view->rootObject()->setProperty("widgetsInside", !wantWidgetWindows);

            bool widgetWindowAdded = false;
            if (!wantWidgetWindows) {
                dropWidgetWindows(it.key());
            } else {
                for (const QString &part : widgetParts) {
                    const QString key = it.key() + QLatin1Char('/') + part;
                    QQuickView *widgets = widgetWindows.value(key, nullptr);
                    const bool widgetsCreated = !widgets;
                    if (widgetsCreated) {
                        widgets = new QQuickView(&engine, nullptr);
                        widgets->setTitle(QStringLiteral("MRX Desktop Widgets"));
                        widgets->setColor(Qt::transparent);
                        // Same flags and window type as the wallpaper window.
                        widgets->setFlags(Qt::FramelessWindowHint | Qt::Tool |
                                          Qt::WindowDoesNotAcceptFocus | Qt::WindowStaysOnBottomHint);
                        widgets->setProperty("_q_xcb_wm_window_type", 0x000002);
                        widgets->setResizeMode(QQuickView::SizeRootObjectToView);
                        widgets->setInitialProperties(
                            {{QStringLiteral("mrxIpc"),
                              QVariant::fromValue(static_cast<QObject *>(&ipc))},
                             {QStringLiteral("store"),
                              QVariant::fromValue(static_cast<QObject *>(&essentialStore))},
                             {QStringLiteral("part"), part}});
                        widgets->setSource(
                            QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/desktop_widgets.qml")));
                        if (widgets->status() == QQuickView::Error) {
                            qCritical() << "[MRX-WALLPAPER] widget window QML failed monitor="
                                        << it.key() << widgets->errors();
                            delete widgets;
                            continue;
                        }
                        widgetWindows.insert(key, widgets);
                        x11.excludeFromShadow(widgets->winId());
                    }
                    if (widgets->rootObject()) {
                        widgets->rootObject()->setProperty("monitorWidth", it.value().width());
                        widgets->rootObject()->setProperty("monitorHeight", it.value().height());
                    }
                    placeWidgetWindow(widgets, it.value());
                    // Shown only once QML has given it a size, so it never appears at a default place.
                    if (!widgets->isVisible() && widgets->width() > 0 && widgets->height() > 0) {
                        widgets->show();
                        widgetWindowAdded = true;
                    }
                }
            }
            // The window manager sends every desktop-type window to the very bottom when it is
            // mapped, so the wallpaper has to be mapped after the widget windows to stay under them.
            if (created)
                view->show();
            else if (widgetWindowAdded) {
                view->hide();
                view->show();
            }
        }
    };
    // Pinned apps and the glyph style change the widgets' size, and the hide switch adds or removes
    // their windows; the store reports all of them. Deferred so QML has updated its sizes first.
    QObject::connect(&essentialStore, &EssentialStore::changed, &app, [&] {
        QTimer::singleShot(0, &app, [&] { syncWallpapers(); });
    });

    // One dock per monitor, only while its active workspace has windows, so an
    // empty desktop keeps the full work area.
    QHash<QString, QQuickView *> docks;
    QHash<QString, bool> dockHover;
    std::function<void()> syncDocksLater;
    WindowIconResolver windowIcons;
    windowIcons.load();
    systemTools.setWindowIcons(&windowIcons);
    qInfo() << "[MRX-DOCK] window icon map entries=" << windowIcons.size();
    auto syncDocks = [&]() {
        QHash<QString, QVariantList> items;
        const QVariantList monitorList = ipc.monitors();
        for (const QVariant &value : monitorList) {
            const QVariantMap monitor = value.toMap();
            const QString name = monitor.value(QStringLiteral("name")).toString();
            const int workspace = monitor.value(QStringLiteral("active_workspace")).toInt();
            const QVariantList windows = ipc.windows();
            for (const QVariant &entry : windows) {
                const QVariantMap window = entry.toMap();
                // The shell's own panels and popups are not apps.
                if (window.value(QStringLiteral("class")).toString().contains(
                        QStringLiteral("mrx-qtquick-probe")))
                    continue;
                // Every window of this monitor, whatever its workspace: the dock is the
                // list of running apps, and a click brings the app's workspace forward.
                if (window.value(QStringLiteral("monitor")).toString() != name)
                    continue;
                if (window.value(QStringLiteral("dock")).toBool())
                    continue;
                items[name].append(QVariantMap{
                    {QStringLiteral("id"), window.value(QStringLiteral("id"))},
                    {QStringLiteral("title"), window.value(QStringLiteral("title"))},
                    {QStringLiteral("appClass"), window.value(QStringLiteral("class"))},
                    {QStringLiteral("iconName"),
                     windowIcons.iconFor(window.value(QStringLiteral("class")).toString())},
                    {QStringLiteral("focused"), window.value(QStringLiteral("focused"))},
                    {QStringLiteral("workspace"), window.value(QStringLiteral("workspace"))},
                    {QStringLiteral("activeWorkspace"), workspace},
                    {QStringLiteral("monitor"), name},
                    {QStringLiteral("minimized"), window.value(QStringLiteral("minimized"))}});
            }
        }

        // Windows present: the dock tucks away and only a hover at the bottom edge
        // reveals it. An empty workspace shows it with pinned launchers instead.
        QSet<QString> busy;
        QSet<QString> pinnedOnly;
        for (auto it = items.cbegin(); it != items.cend(); ++it)
            busy.insert(it.key());
        static const QList<QPair<QString, QString>> pinned = {
            {QStringLiteral("firefox"), QStringLiteral("firefox.desktop")},
            {QStringLiteral("thunar"), QStringLiteral("thunar.desktop")},
            {QStringLiteral("chromium"), QStringLiteral("chromium.desktop")}};
        for (const QVariant &value : monitorList) {
            const QString name = value.toMap().value(QStringLiteral("name")).toString();
            if (busy.contains(name))
                continue;
            pinnedOnly.insert(name);
            for (const auto &pin : pinned)
                items[name].append(QVariantMap{
                    {QStringLiteral("id"), -1},
                    {QStringLiteral("title"), pin.first},
                    {QStringLiteral("appClass"), pin.first},
                    {QStringLiteral("desktopId"), pin.second},
                    {QStringLiteral("iconName"), windowIcons.iconFor(pin.first)},
                    {QStringLiteral("focused"), false},
                    {QStringLiteral("minimized"), false}});
        }

        if (essentialStore.dockDisabled())
            items.clear(); // dock switched off: every dock window goes away

        const QStringList existing = docks.keys();
        for (const QString &name : existing) {
            if (items.value(name).isEmpty() || !monitorRects.contains(name)) {
                QQuickView *view = docks.take(name);
                view->hide();
                view->destroy();
                view->deleteLater();
                qInfo() << "[MRX-DOCK] removed monitor=" << name;
            }
        }

        for (auto it = items.cbegin(); it != items.cend(); ++it) {
            if (!monitorRects.contains(it.key()))
                continue;
            const QRect monitor = monitorRects.value(it.key());
            const int width = qMin(int(it.value().size()) * kDockCell + 20, monitor.width() - 40);
            const bool autoHide = busy.contains(it.key());
            const bool revealed = !autoHide || dockHover.value(it.key(), false);
            const QRect fullGeometry(monitor.x() + (monitor.width() - width) / 2,
                                     monitor.y() + monitor.height() - kDockHeight - kDockGap,
                                     width, kDockHeight);
            // Hidden: a thin strip at the bottom edge that reveals the dock on hover.
            const QRect stripGeometry(fullGeometry.x(), monitor.y() + monitor.height() - 4, width, 4);
            // Revealed while auto-hiding, the window reaches the screen edge, so the
            // pointer that summoned it is still over it and the dock does not flicker.
            const QRect revealedGeometry = autoHide
                ? QRect(fullGeometry.x(), fullGeometry.y(), width, kDockHeight + kDockGap)
                : fullGeometry;
            const QRect geometry = revealed ? revealedGeometry : stripGeometry;
            // The launcher dock of an empty desktop floats over windows like an auto-hidden one.
            // The dock never reserves screen space beyond its thin edge strip, so switching it on or
            // off does not resize the windows.
            const QRect strutGeometry = stripGeometry;
            QQuickView *view = docks.value(it.key(), nullptr);
            const bool created = !view;
            if (created) {
                view = new QQuickView(&engine, nullptr);
                view->setTitle(QStringLiteral("MRX Dock"));
                view->setColor(compositingAvailable ? Qt::transparent : QColor("#0b0b0b"));
                view->setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint |
                               Qt::Tool | Qt::WindowDoesNotAcceptFocus);
                view->setProperty("_q_xcb_wm_window_type", 0x000004);
                view->setResizeMode(QQuickView::SizeRootObjectToView);
                auto *dockHost = new EdgeHost(view);
                const QString dockName = it.key();
                // Showing is immediate; hiding waits a moment, because resizing the
                // window under the pointer can report a brief false leave.
                auto *hideTimer = new QTimer(dockHost);
                hideTimer->setSingleShot(true);
                hideTimer->setInterval(350);
                auto apply = [&dockHover, &syncDocksLater, dockName](bool hovered) {
                    if (dockHover.value(dockName, false) == hovered)
                        return;
                    dockHover.insert(dockName, hovered);
                    if (syncDocksLater)
                        syncDocksLater();
                };
                QObject::connect(hideTimer, &QTimer::timeout, dockHost, [apply]() { apply(false); });
                dockHost->onWide = [hideTimer, apply](bool hovered) {
                    if (hovered) {
                        hideTimer->stop();
                        apply(true);
                    } else {
                        hideTimer->start();
                    }
                };
                view->setInitialProperties({
                    {QStringLiteral("mrxIpc"), popupProperties.value(QStringLiteral("mrxIpc"))},
                    {QStringLiteral("dockHost"), QVariant::fromValue(static_cast<QObject *>(dockHost))},
                    {QStringLiteral("autoHide"), autoHide},
                    {QStringLiteral("compositingAvailable"), compositingAvailable}});
                view->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/dock.qml")));
                if (view->status() == QQuickView::Error || !view->rootObject()) {
                    qWarning() << "[MRX-DOCK] QML failed" << view->errors();
                    delete view;
                    continue;
                }
                view->setGeometry(geometry);
                view->create();
                const bool opaque = !compositingAvailable ||
                                    !x11.windowHasAlphaVisual(view->winId(), "dock");
                view->setProperty("mrxOpaqueShape", opaque);
                if (opaque) {
                    view->setColor(QColor("#0b0b0b"));
                    view->rootObject()->setProperty("compositingAvailable", false);
                }
                docks.insert(it.key(), view);
            }
            if (view->rootObject()->property("items").toList() != it.value())
                view->rootObject()->setProperty("items", it.value());
            view->rootObject()->setProperty("autoHide", autoHide);
            const bool moved = view->geometry() != geometry;
            if (moved)
                view->setGeometry(geometry);
            // The reserved strip only changes with the setting, not on every hover.
            const bool strutChanged = view->property("mrxStrut").toRect() != strutGeometry;
            if (created || strutChanged) {
                view->setProperty("mrxStrut", strutGeometry);
                if (!x11.setBottomDockRole(view->winId(), strutGeometry))
                    qWarning() << "[MRX-DOCK] could not publish strut" << it.key();
            }
            if (created || moved) {
                // After the resize has reached the scene graph.
                QTimer::singleShot(0, view, [view, &x11] {
                    if (view->property("mrxOpaqueShape").toBool())
                        x11.setSurfaceShape(view->winId(), collectSurfaces(view));
                });
            }
            if (created) {
                view->show();
                qInfo() << "[MRX-DOCK] shown monitor=" << it.key();
            }
        }
    };

    syncDocksLater = [&syncDocks] { QTimer::singleShot(0, [&syncDocks] { syncDocks(); }); };
    QObject::connect(&essentialStore, &EssentialStore::changed, &app, [&syncDocks] { syncDocks(); });

    // Panels that slide out from the screen edges: Essential on the left of the
    // leftmost monitor, the media rail on the right of the rightmost one.
    QHash<QString, QQuickView *> edges;
    auto syncEdges = [&]() {
        if (monitorRects.isEmpty()) {
            qDeleteAll(edges);
            edges.clear();
            return;
        }
        QString leftName, rightName;
        for (auto it = monitorRects.cbegin(); it != monitorRects.cend(); ++it) {
            if (leftName.isEmpty() || it.value().x() < monitorRects.value(leftName).x())
                leftName = it.key();
            if (rightName.isEmpty() || it.value().right() > monitorRects.value(rightName).right())
                rightName = it.key();
        }
        const auto ensure = [&](const QString &side, const QString &monitorName) {
            const QRect mon = monitorRects.value(monitorName);
            const bool left = side == QStringLiteral("left");
            const int panelWidth = left ? 400 : 380;
            const int top = mon.y() + kPanelHeight;
            const int height = mon.height() - kPanelHeight;
            const int y = top;
            const int x = left ? mon.x() : mon.x() + mon.width() - panelWidth;
            // The window keeps this size and place for good (see applyEdgeShape).
            const QRect window(x, y, panelWidth, height);
            // The live part while closed: a thin strip along the screen edge, in window coordinates.
            const QRect strip(left ? 0 : panelWidth - 3, 0, 3, height);
            QQuickView *view = edges.value(side, nullptr);
            const bool created = !view;
            if (created) {
                view = new QQuickView(&engine, nullptr);
                view->setTitle(QStringLiteral("MRX Edge ") + side);
                view->setColor(compositingAvailable ? Qt::transparent : QColor("#0b0b0b"));
                view->setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint | Qt::Tool |
                               Qt::X11BypassWindowManagerHint);
                view->setResizeMode(QQuickView::SizeRootObjectToView);
                view->setInitialProperties({
                    {QStringLiteral("side"), side},
                    {QStringLiteral("panelWidth"), panelWidth},
                    {QStringLiteral("mrxIpc"),
                     QVariant::fromValue(static_cast<QObject *>(&ipc))},
                    {QStringLiteral("store"),
                     QVariant::fromValue(static_cast<QObject *>(&essentialStore))},
                    {QStringLiteral("popupController"),
                     QVariant::fromValue(static_cast<QObject *>(popupController))},
                    {QStringLiteral("monitorName"), monitorName},
                    {QStringLiteral("tools"), QVariant::fromValue(static_cast<QObject *>(&systemTools))},
                    {QStringLiteral("clipboardHistory"),
                     QVariant::fromValue(static_cast<QObject *>(&clipboardHistory))},
                    {QStringLiteral("ai"), QVariant::fromValue(static_cast<QObject *>(&aiClient))},
                    {QStringLiteral("compositingAvailable"), compositingAvailable}});
                view->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/edge.qml")));
                if (view->status() == QQuickView::Error || !view->rootObject()) {
                    qWarning() << "[MRX-EDGE] QML failed" << view->errors();
                    delete view;
                    return;
                }
                auto *host = new EdgeHost(view);
                host->buttonDown = [&x11] {
                    int x = 0, y = 0;
                    bool pressed = false;
                    return x11.queryPointer(x, y, pressed) && pressed;
                };
                host->onShape = [view, &x11](bool open, const QRect &card) {
                    view->setProperty("mrxIsWide", open);
                    applyEdgeShape(view, x11, open ? card : view->property("mrxStrip").toRect());
                    // Override-redirect windows keep the stacking they were mapped
                    // with, so lift the panel above application windows each time.
                    if (open)
                        view->raise();
                    if (!open && view->isActive())
                        x11.releaseInputFocus();
                };
                view->rootObject()->setProperty("edgeHost", QVariant::fromValue(static_cast<QObject *>(host)));
                edges.insert(side, view);
            }
            view->setProperty("mrxStrip", strip);
            const bool moved = view->geometry() != window;
            if (moved)
                view->setGeometry(window);
            if (created) {
                view->create();
                x11.excludeFromShadow(view->winId());
                const bool opaque = !compositingAvailable ||
                                    !x11.windowHasAlphaVisual(view->winId(), "edge");
                view->setProperty("mrxOpaqueShape", opaque);
                if (opaque) {
                    view->setColor(QColor("#0b0b0b"));
                    view->rootObject()->setProperty("compositingAvailable", false);
                }
                // Closed, only the strip takes the pointer. Set before the window is shown, so
                // its transparent part never blocks a click.
                applyEdgeShape(view, x11, strip);
                view->show();
                qInfo() << "[MRX-EDGE] shown side=" << side << "monitor=" << monitorName;
            } else if (moved && !view->property("mrxIsWide").toBool()) {
                applyEdgeShape(view, x11, strip);
            }
        };
        ensure(QStringLiteral("left"), leftName);
        ensure(QStringLiteral("right"), rightName);
    };

    // Notification cards at the top right of the focused monitor. The window
    // bypasses the WM so it is never tiled or focused.
    QScopedPointer<QQuickView> toasts;
    auto syncToasts = [&]() {
        const QVariantList items = ipc.notifications();
        if (items.isEmpty() || !monitorRects.contains(ipc.activeMonitor())) {
            if (toasts) {
                toasts.reset();
                qInfo() << "[MRX-TOAST] removed";
            }
            return;
        }
        const bool created = !toasts;
        if (created) {
            toasts.reset(new QQuickView(&engine, nullptr));
            toasts->setTitle(QStringLiteral("MRX Notifications"));
            toasts->setColor(compositingAvailable ? Qt::transparent : QColor("#0b0b0b"));
            toasts->setFlags(Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint | Qt::Tool |
                             Qt::WindowDoesNotAcceptFocus | Qt::X11BypassWindowManagerHint);
            toasts->setProperty("_q_xcb_wm_window_type", 0x000800);
            toasts->setResizeMode(QQuickView::SizeRootObjectToView);
            toasts->setInitialProperties({
                {QStringLiteral("mrxIpc"), popupProperties.value(QStringLiteral("mrxIpc"))},
                {QStringLiteral("compositingAvailable"), compositingAvailable}});
            toasts->setSource(QUrl(QStringLiteral("qrc:/qt/qml/MRX/Probe/toasts.qml")));
            if (toasts->status() == QQuickView::Error || !toasts->rootObject()) {
                qWarning() << "[MRX-TOAST] QML failed" << toasts->errors();
                toasts.reset();
                return;
            }
            toasts->create();
            const bool opaque = !compositingAvailable ||
                                !x11.windowHasAlphaVisual(toasts->winId(), "toasts");
            toasts->setProperty("mrxOpaqueShape", opaque);
            if (opaque) {
                toasts->setColor(QColor("#0b0b0b"));
                toasts->rootObject()->setProperty("compositingAvailable", false);
            }
        }
        const QRect monitor = monitorRects.value(ipc.activeMonitor());
        const int count = int(items.size());
        const QRect geometry(monitor.x() + monitor.width() - kToastWidth - 10,
                             monitor.y() + kPanelHeight + 8, kToastWidth,
                             kToastSlots * (kToastHeight + kToastGap) - kToastGap);
        const bool resized = toasts->geometry() != geometry;
        const bool countChanged = toasts->property("mrxCount").toInt() != count;
        toasts->setProperty("mrxCount", count);
        if (resized)
            toasts->setGeometry(geometry);
        if (toasts->rootObject()->property("items").toList() != items)
            toasts->rootObject()->setProperty("items", items);
        if (created || resized || countChanged) {
            QQuickView *view = toasts.data();
            // The window is always five cards tall, so its shape must follow the cards (it
            // also keeps the empty part from catching clicks). The cards are laid out only
            // after the next frame, so it is applied again a moment later.
            for (const int delay : {0, 60}) {
                QTimer::singleShot(delay, view, [view, &x11] {
                    x11.setSurfaceShape(view->winId(), collectSurfaces(view));
                });
            }
        }
        if (created) {
            x11.excludeFromShadow(toasts->winId());
            toasts->show();
            qInfo() << "[MRX-TOAST] shown count=" << count;
        }
        if (created)
            toasts->raise(); // restacking on every snapshot is wasted X traffic
    };

    auto syncPanels = [&]() {
        QVariantList monitorList = ipc.monitors();
        if (monitorList.isEmpty()) {
            QScreen *screen = QGuiApplication::primaryScreen();
            if (screen) {
                const QRect geometry = screen->geometry();
                monitorList.append(QVariantMap{
                    {QStringLiteral("name"), screen->name()},
                    {QStringLiteral("x"), geometry.x()},
                    {QStringLiteral("y"), geometry.y()},
                    {QStringLiteral("width"), geometry.width()},
                    {QStringLiteral("height"), geometry.height()}
                });
            }
        }

        QSet<QString> wanted;
        monitorRects.clear();
        for (const QVariant &value : monitorList) {
            const QVariantMap monitor = value.toMap();
            const QString name = monitor.value(QStringLiteral("name")).toString();
            const int x = monitor.value(QStringLiteral("x")).toInt();
            const int y = monitor.value(QStringLiteral("y")).toInt();
            const int width = monitor.value(QStringLiteral("width")).toInt();
            const int height = monitor.value(QStringLiteral("height")).toInt();
            if (name.isEmpty() || width <= 0 || height < kPanelHeight)
                continue;
            wanted.insert(name);
            monitorRects.insert(name, QRect(x, y, width, height));
            const QRect geometry(x, y, width, kPanelHeight);
            PanelView *panel = panels.value(name, nullptr);
            if (!panel) {
                createPanel(name, geometry);
                continue;
            }
            if (panel->geometry() != geometry) {
                panel->setGeometry(geometry);
                if (QQuickItem *rootItem = panel->rootObject()) {
                    rootItem->setProperty("panelWidth", width);
                    rootItem->setProperty("monitorName", name);
                }
                if (!x11.setPanelRole(panel->winId(), geometry)) {
                    qWarning() << "[MRX-X11] Failed to refresh panel strut after monitor geometry change"
                               << name << geometry;
                }
                QTimer::singleShot(0, panel, [panel, updatePanelInputRegion] {
                    updatePanelInputRegion(panel);
                });
                qInfo() << "[MRX-SCREEN] panel geometry updated monitor=" << name
                        << "geometry=" << geometry;
            }
        }

        const QStringList existing = panels.keys();
        for (const QString &name : existing) {
            if (wanted.contains(name))
                continue;
            PanelView *panel = panels.take(name);
            popupController->unregisterPanel(name);
            panel->hide();
            panel->deleteLater();
            qInfo() << "[MRX-SCREEN] panel removed monitor=" << name;
        }
    };

    QObject::connect(&ipc, &IpcClient::snapshotChanged, &app, [&] {
        syncPanels();
        syncWallpapers();
        syncDocks();
        syncEdges();
        syncToasts();
        for (PanelView *panel : panels)
            QTimer::singleShot(0, panel, [panel, updatePanelInputRegion] {
                updatePanelInputRegion(panel);
            });
    });
    syncPanels();
    syncWallpapers();
    syncEdges();
    // Super+A slides the Essential panel out without the pointer.
    QObject::connect(&ipc, &IpcClient::shellRequested, &app,
                     [&edges, &systemTools](const QString &action, const QString &) {
        if (action == QStringLiteral("ocr")) {
            systemTools.runOcr();
            return;
        }
        if (action != QStringLiteral("essential"))
            return;
        if (QQuickView *left = edges.value(QStringLiteral("left"), nullptr))
            QMetaObject::invokeMethod(left->rootObject(), "openNow");
    });
    syncDocks();
    qInfo() << "[MRX-STARTUP] monitor-aware Qt panel manager started" << "@" << g_startupClock.elapsed() << "ms";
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
    // The 5-second log line is opt-in (MRX_SHELL_PERF=1, or the file ~/.config/mrx/shell-perf):
    // the shell's output goes to ~/.cache/mrx/shell.log on disk, and nothing may write to the
    // SSD on a timer. The frame counters above stay; they are only counted, not logged.
    const bool perfLog = qEnvironmentVariableIntValue("MRX_SHELL_PERF") > 0
        || QFileInfo::exists(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                             + QStringLiteral("/mrx/shell-perf"));
    if (perfLog)
        report.start();

    std::fprintf(stderr, "[MRX] X11 prototype started\n");
    std::fflush(stderr);
    qInfo() << "[MRX] X11 prototype started; renderLoop=" << renderLoop
            << " popupMode=" << popupMode
            << " screen=" << x11.screenWidth() << "x" << x11.screenHeight()
            << " pid=" << QCoreApplication::applicationPid();
    if (exitAfterMs > 0) {
        qInfo() << "[MRX-STARTUP] graceful exit scheduled after" << exitAfterMs << "ms";
        QTimer::singleShot(exitAfterMs, &app, [&app] {
            std::fprintf(stderr, "[MRX-STARTUP] graceful exit timer fired\n");
            std::fflush(stderr);
            qInfo() << "[MRX-STARTUP] graceful exit timer fired" << "@" << g_startupClock.elapsed() << "ms";
            app.quit();
        });
    }
    qInfo() << "[MRX-STARTUP] entering Qt event loop" << "@" << g_startupClock.elapsed() << "ms";
    std::fprintf(stderr, "[MRX-DIAG] entering app.exec()\n");
    std::fflush(stderr);
    const int eventLoopResult = app.exec();
    std::fprintf(stderr, "[MRX-DIAG] app.exec() returned=%d\n", eventLoopResult);
    std::fflush(stderr);
    return eventLoopResult;
}

// Xlib defines Bool as a macro, which breaks the generated meta-object code.
#undef Bool
#include "main.moc"
