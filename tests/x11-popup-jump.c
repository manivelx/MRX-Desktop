// Stand-in for the shell's reusable popup: an override-redirect window titled like it that opens at
// one place and size, then jumps to another while still mapped (notification panel to control
// centre). usage: x11-popup-jump X1 Y1 W1 H1 X2 Y2 W2 H2 JUMP_AFTER_MS
#define _POSIX_C_SOURCE 200809L
#include <X11/Xlib.h>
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
    at.override_redirect = True;
    at.background_pixel = WhitePixel(d, s);
    Window w = XCreateWindow(d, RootWindow(d, s), v[0], v[1], v[2], v[3], 0, CopyFromParent,
                             InputOutput, CopyFromParent, CWOverrideRedirect | CWBackPixel, &at);
    XStoreName(d, w, "MRX Qt Quick Prototype Popup");
    XMapWindow(d, w);
    XSync(d, False);
    printf("0x%lx\n", (unsigned long)w);
    fflush(stdout);
    struct timespec t = { v[8] / 1000, (long)(v[8] % 1000) * 1000000L };
    nanosleep(&t, NULL);
    XMoveResizeWindow(d, w, v[4], v[5], (unsigned)v[6], (unsigned)v[7]);
    XSync(d, False);
    for (;;) pause();
}
