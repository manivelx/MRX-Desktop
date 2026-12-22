/* A scriptable top-level window for the WM and compositor tests.
 * Usage: x11-wm-client TITLE [--at X Y W H] [--fixed] [--fullscreen] [--maximized]
 *                            [--popup] [--no-background]
 * Prints its window id, then obeys lines on stdin:
 *   title TEXT   set _NET_WM_NAME (UTF-8)
 *   size W H     resize (the window never repaints by itself)
 *   quit
 * It exits when the window manager asks it to close. */
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    int x = 100, y = 100, w = 400, h = 300, fixed = 0, full = 0, max = 0, popup = 0, bare = 0;
    for (int i = 2; i < argc; i++) {
        if (!strcmp(argv[i], "--at") && i + 4 < argc) {
            x = atoi(argv[++i]); y = atoi(argv[++i]); w = atoi(argv[++i]); h = atoi(argv[++i]);
        } else if (!strcmp(argv[i], "--fixed")) fixed = 1;
        else if (!strcmp(argv[i], "--fullscreen")) full = 1;
        else if (!strcmp(argv[i], "--maximized")) max = 1;
        else if (!strcmp(argv[i], "--popup")) popup = 1;
        else if (!strcmp(argv[i], "--no-background")) bare = 1;
        else return 2;
    }
    Display *d = XOpenDisplay(NULL);
    if (!d) return 1;
    XSetWindowAttributes a = {0};
    a.override_redirect = popup;
    a.background_pixel = 0xffffff;
    a.border_pixel = 0xffffff;
    unsigned long mask = CWOverrideRedirect | CWBorderPixel | (bare ? 0 : CWBackPixel);
    Window win = XCreateWindow(d, DefaultRootWindow(d), x, y, w, h, 0, CopyFromParent,
                               InputOutput, CopyFromParent, mask, &a);
    XStoreName(d, win, argv[1]);
    XSizeHints hints = {0};
    hints.flags = USPosition | USSize;
    if (fixed) {
        hints.flags |= PMinSize | PMaxSize;
        hints.min_width = hints.max_width = w;
        hints.min_height = hints.max_height = h;
    }
    XSetWMNormalHints(d, win, &hints);
    Atom state = XInternAtom(d, "_NET_WM_STATE", False), states[3];
    int n = 0;
    if (full) states[n++] = XInternAtom(d, "_NET_WM_STATE_FULLSCREEN", False);
    if (max) {
        states[n++] = XInternAtom(d, "_NET_WM_STATE_MAXIMIZED_HORZ", False);
        states[n++] = XInternAtom(d, "_NET_WM_STATE_MAXIMIZED_VERT", False);
    }
    if (n) XChangeProperty(d, win, state, XA_ATOM, 32, PropModeReplace, (unsigned char *)states, n);
    Atom del = XInternAtom(d, "WM_DELETE_WINDOW", False);
    XSetWMProtocols(d, win, &del, 1);
    XMapWindow(d, win);
    XSync(d, False);
    printf("%lu\n", win);
    fflush(stdout);
    struct pollfd fds[2] = {{ConnectionNumber(d), POLLIN, 0}, {0, POLLIN, 0}};
    char line[512];
    size_t used = 0;
    for (;;) {
        while (XPending(d)) {
            XEvent e;
            XNextEvent(d, &e);
            if (e.type == ClientMessage && (Atom)e.xclient.data.l[0] == del) return 0;
        }
        if (poll(fds, 2, -1) < 0) return 1;
        if (!(fds[1].revents & (POLLIN | POLLHUP))) continue;
        ssize_t got = read(0, line + used, sizeof(line) - 1 - used);
        if (got <= 0) { fds[1].fd = -1; continue; }
        used += got;
        line[used] = 0;
        char *end;
        while ((end = strchr(line, '\n'))) {
            *end = 0;
            int nw, nh;
            if (!strncmp(line, "title ", 6))
                XChangeProperty(d, win, XInternAtom(d, "_NET_WM_NAME", False),
                                XInternAtom(d, "UTF8_STRING", False), 8, PropModeReplace,
                                (unsigned char *)line + 6, strlen(line + 6));
            else if (sscanf(line, "size %d %d", &nw, &nh) == 2)
                XResizeWindow(d, win, nw, nh);
            else if (!strcmp(line, "quit"))
                return 0;
            XFlush(d);
            used -= end + 1 - line;
            memmove(line, end + 1, used + 1);
        }
    }
}
