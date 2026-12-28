#include <X11/Xlib.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s WINDOW_ID COLOR\n", argv[0]);
        return 2;
    }
    char *end = NULL;
    errno = 0;
    /* Xlib diagnostics and xwininfo commonly represent XIDs as 0x... */
    unsigned long xid = strtoul(argv[1], &end, 0);
    if (errno || !end || *end || xid == 0) {
        fprintf(stderr, "invalid X11 window ID\n");
        return 2;
    }
    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "cannot open X11 display\n");
        return 1;
    }
    XColor exact, screen;
    Colormap colormap = DefaultColormap(display, DefaultScreen(display));
    if (!XAllocNamedColor(display, colormap, argv[2], &screen, &exact)) {
        fprintf(stderr, "cannot allocate requested X11 color\n");
        XCloseDisplay(display);
        return 1;
    }
    XSetWindowBackground(display, (Window)xid, screen.pixel);
    XClearWindow(display, (Window)xid);
    XSync(display, False);
    XCloseDisplay(display);
    return 0;
}
