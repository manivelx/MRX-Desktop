// A window that carries the same X properties as the real scrcpy phone-camera self-view:
// class "scrcpy", a user-specified position, fixed 16:9 aspect hints, no transient parent.
// usage: x11-scrcpy-like-client TITLE X Y WIDTH HEIGHT
#define _POSIX_C_SOURCE 200809L
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 6) { fprintf(stderr, "usage: %s TITLE X Y W H\n", argv[0]); return 2; }
    Display *d = XOpenDisplay(NULL);
    if (!d) return 1;
    int s = DefaultScreen(d);
    int x = atoi(argv[2]), y = atoi(argv[3]), w = atoi(argv[4]), h = atoi(argv[5]);
    Window win = XCreateSimpleWindow(d, RootWindow(d, s), x, y, w, h, 0, BlackPixel(d, s), WhitePixel(d, s));
    XStoreName(d, win, argv[1]);
    XClassHint ch = { "scrcpy", "scrcpy" };
    XSetClassHint(d, win, &ch);
    XSizeHints sh = {0};
    sh.flags = USPosition | PAspect;
    sh.x = x; sh.y = y;
    sh.min_aspect.x = sh.max_aspect.x = 16;
    sh.min_aspect.y = sh.max_aspect.y = 9;
    XSetWMNormalHints(d, win, &sh);
    XSelectInput(d, win, StructureNotifyMask);
    XMapWindow(d, win);
    XSync(d, False);
    printf("0x%lx\n", (unsigned long)win);
    fflush(stdout);
    for (;;) pause();
}
