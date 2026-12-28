// Stand-in for the shell's reusable popup: an override-redirect window titled like it that opens at
// one place and size, then jumps to another while still mapped (notification panel to control
// centre). usage: x11-popup-jump X1 Y1 W1 H1 X2 Y2 W2 H2 JUMP_AFTER_MS
// With MANAGED=1 it is a window the WM manages, like the real popup: class mrx-qtquick-probe,
// transient for a panel window. It then prints where it ended up (root coordinates) after the jump.
#define _POSIX_C_SOURCE 200809L
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 10) { fprintf(stderr, "usage: %s X1 Y1 W1 H1 X2 Y2 W2 H2 MS\n", argv[0]); return 2; }
    int v[9];
    for (int i = 0; i < 9; ++i) v[i] = atoi(argv[i + 1]);
    Display *d = XOpenDisplay(NULL);
    if (!d) return 1;
    int s = DefaultScreen(d);
    XSetWindowAttributes at = {0};
    const int managed = getenv("MANAGED") != NULL;
    at.override_redirect = managed ? False : True;
    Window panel = 0;
    if (managed) {
        panel = XCreateSimpleWindow(d, RootWindow(d, s), 0, 0, 1280, 40, 0, 0, BlackPixel(d, s));
        XStoreName(d, panel, "MRX Qt Quick Prototype Panel");
        XClassHint ph = { "mrx-qtquick-probe", "mrx-qtquick-probe" };
        XSetClassHint(d, panel, &ph);
        XMapWindow(d, panel);
    }
    at.background_pixel = WhitePixel(d, s);
    Window w = XCreateWindow(d, RootWindow(d, s), v[0], v[1], v[2], v[3], 0, CopyFromParent,
                             InputOutput, CopyFromParent, CWOverrideRedirect | CWBackPixel, &at);
    XStoreName(d, w, "MRX Qt Quick Prototype Popup");
    if (managed) {
        XClassHint ch = { "mrx-qtquick-probe", "mrx-qtquick-probe" };
        XSetClassHint(d, w, &ch);
        XSetTransientForHint(d, w, panel);
        XSizeHints sh; memset(&sh, 0, sizeof sh);
        sh.flags = PPosition | PSize; sh.x = v[0]; sh.y = v[1]; sh.width = v[2]; sh.height = v[3];
        XSetWMNormalHints(d, w, &sh);
    }
    XMapWindow(d, w);
    XSync(d, False);
    printf("0x%lx\n", (unsigned long)w);
    fflush(stdout);
    struct timespec t = { v[8] / 1000, (long)(v[8] % 1000) * 1000000L };
    nanosleep(&t, NULL);
    XMoveResizeWindow(d, w, v[4], v[5], (unsigned)v[6], (unsigned)v[7]);
    XSync(d, False);
    if (managed) {
        struct timespec u = { 0, 700 * 1000000L };
        nanosleep(&u, NULL);
        int rx, ry; Window child; XWindowAttributes wa;
        XGetWindowAttributes(d, w, &wa);
        XTranslateCoordinates(d, w, RootWindow(d, s), 0, 0, &rx, &ry, &child);
        printf("final %d %d %d %d\n", rx, ry, wa.width, wa.height);
        fflush(stdout);
    }
    for (;;) pause();
}
