#include <X11/Xlib.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s X Y\\n", argv[0]);
        return 2;
    }
    char *end_x = NULL, *end_y = NULL;
    long x = strtol(argv[1], &end_x, 10);
    long y = strtol(argv[2], &end_y, 10);
    if (errno || !end_x || *end_x || !end_y || *end_y || x < 0 || y < 0) {
        fprintf(stderr, "invalid pointer coordinates\\n");
        return 2;
    }
    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "cannot open X11 display\\n");
        return 1;
    }
    XWarpPointer(display, None, DefaultRootWindow(display), 0, 0, 0, 0, (int)x, (int)y);
    XSync(display, False);
    Window root_return = None, child_return = None;
    int root_x = 0, root_y = 0, window_x = 0, window_y = 0;
    unsigned int mask = 0;
    if (XQueryPointer(display, DefaultRootWindow(display), &root_return, &child_return,
                      &root_x, &root_y, &window_x, &window_y, &mask)) {
        fprintf(stderr, "POINTER_POSITION=%d,%d\\n", root_x, root_y);
    }
    XCloseDisplay(display);
    return 0;
}
