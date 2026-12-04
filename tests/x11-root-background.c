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
        fprintf(stderr, "Unable to allocate root background colour: %s\n", argv[1]);
        XCloseDisplay(display);
        return 1;
    }

    const Pixmap pixmap = XCreatePixmap(display, root, 1, 1,
                                        (unsigned int)DefaultDepth(display, screen));
    if (pixmap == None) {
        fprintf(stderr, "XCreatePixmap failed\n");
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
    XClearWindow(display, root);
    XSync(display, False);

    printf("READY: root background pixmap %s (0x%lx)\n", argv[1], pixmap_id);
    fflush(stdout);

    /* Keep the pixmap resource alive for the compositor's lifetime. */
    for (;;)
        pause();
}
