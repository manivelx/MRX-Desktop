#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>

#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "Usage: %s COLOR\n", argv[0]);
        return 2;
    }

    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "XOpenDisplay failed\n");
        return 1;
    }

    const int screen = DefaultScreen(display);
    const Window root = RootWindow(display, screen);
    XColor color;
    if (!XParseColor(display, DefaultColormap(display, screen), argv[1], &color) ||
        !XAllocColor(display, DefaultColormap(display, screen), &color)) {
        fprintf(stderr, "Unable to allocate desktop background colour: %s\n", argv[1]);
        XCloseDisplay(display);
        return 1;
    }

    /*
     * A root pixmap property is useful to wallpaper-aware clients, but it is
     * not itself a composited X window. Keep a real desktop child mapped below
     * MRX so the compositor has an unambiguous underlying surface to reveal
     * through transparent panel and popup corners.
     */
    XSetWindowAttributes attributes = {0};
    attributes.background_pixel = color.pixel;
    attributes.override_redirect = True;
    attributes.event_mask = ExposureMask;
    const unsigned long mask = CWBackPixel | CWOverrideRedirect | CWEventMask;
    const Window desktop = XCreateWindow(
        display, root, 0, 0,
        (unsigned int)DisplayWidth(display, screen),
        (unsigned int)DisplayHeight(display, screen),
        0, CopyFromParent, InputOutput, CopyFromParent, mask, &attributes);
    if (desktop == None) {
        fprintf(stderr, "XCreateWindow failed for desktop background\n");
        XCloseDisplay(display);
        return 1;
    }

    XStoreName(display, desktop, "MRX compositor smoke desktop background");
    const Atom window_type = XInternAtom(display, "_NET_WM_WINDOW_TYPE", False);
    const Atom desktop_type = XInternAtom(display, "_NET_WM_WINDOW_TYPE_DESKTOP", False);
    XChangeProperty(display, desktop, window_type, XA_ATOM, 32,
                    PropModeReplace, (const unsigned char *)&desktop_type, 1);

    /* Retain the conventional root wallpaper pixmap as a secondary fixture. */
    const Pixmap pixmap = XCreatePixmap(display, root, 1, 1,
                                        (unsigned int)DefaultDepth(display, screen));
    if (pixmap == None) {
        fprintf(stderr, "XCreatePixmap failed\n");
        XDestroyWindow(display, desktop);
        XCloseDisplay(display);
        return 1;
    }
    const GC gc = XCreateGC(display, pixmap, 0, NULL);
    XSetForeground(display, gc, color.pixel);
    XFillRectangle(display, pixmap, gc, 0, 0, 1, 1);
    XFreeGC(display, gc);

    const Atom pixmap_type = XInternAtom(display, "PIXMAP", False);
    const Atom root_pixmap = XInternAtom(display, "_XROOTPMAP_ID", False);
    const Atom esetroot_pixmap = XInternAtom(display, "ESETROOT_PMAP_ID", False);
    const unsigned long pixmap_id = pixmap;
    XChangeProperty(display, root, root_pixmap, pixmap_type, 32,
                    PropModeReplace, (const unsigned char *)&pixmap_id, 1);
    XChangeProperty(display, root, esetroot_pixmap, pixmap_type, 32,
                    PropModeReplace, (const unsigned char *)&pixmap_id, 1);
    XSetWindowBackgroundPixmap(display, root, pixmap);

    XMapWindow(display, desktop);
    XLowerWindow(display, desktop);
    XClearWindow(display, desktop);
    XClearWindow(display, root);
    XSync(display, False);

    printf("READY: desktop background window 0x%lx and root pixmap %s\n",
           desktop, argv[1]);
    fflush(stdout);

    /* Keep both X resources alive for the compositor's lifetime. */
    for (;;)
        pause();
}
