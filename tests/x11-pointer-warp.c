#include <X11/Xlib.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "cannot open X11 display\n");
        return 1;
    }
    Window root = DefaultRootWindow(display);
    int root_x = 0, root_y = 0;
    if (argc == 2 && strcmp(argv[1], "outside") == 0) {
        root_x = 1900;
        root_y = 1060;
    } else if (argc == 3) {
        char *end = NULL;
        errno = 0;
        /* Accept both decimal and hexadecimal XIDs. */
        unsigned long xid = strtoul(argv[1], &end, 0);
        if (errno || !end || *end || xid == 0) {
            fprintf(stderr, "invalid X11 window ID\n");
            XCloseDisplay(display);
            return 2;
        }
        XWindowAttributes attributes;
        if (!XGetWindowAttributes(display, (Window)xid, &attributes)) {
            fprintf(stderr, "cannot query X11 window geometry\n");
            XCloseDisplay(display);
            return 1;
        }
        int offset_x = 0, offset_y = 0;
        if (strcmp(argv[2], "center") == 0) {
            offset_x = attributes.width / 2;
            offset_y = attributes.height / 2;
        } else if (strcmp(argv[2], "corner") == 0) {
            offset_x = 5;
            offset_y = 5;
        } else {
            fprintf(stderr, "mode must be center or corner\n");
            XCloseDisplay(display);
            return 2;
        }
        Window child = None;
        if (!XTranslateCoordinates(display, (Window)xid, root, offset_x, offset_y,
                                   &root_x, &root_y, &child)) {
            fprintf(stderr, "cannot translate X11 window coordinates\n");
            XCloseDisplay(display);
            return 1;
        }
    } else {
        fprintf(stderr, "usage: %s outside | WINDOW_ID center|corner\n", argv[0]);
        XCloseDisplay(display);
        return 2;
    }
    XWarpPointer(display, None, root, 0, 0, 0, 0, root_x, root_y);
    XSync(display, False);
    fprintf(stderr, "POINTER_POSITION=%d,%d\n", root_x, root_y);
    Window root_return = None, child_return = None;
    int query_root_x = 0, query_root_y = 0, query_window_x = 0, query_window_y = 0;
    unsigned int mask = 0;
    if (XQueryPointer(display, root, &root_return, &child_return,
                      &query_root_x, &query_root_y, &query_window_x, &query_window_y, &mask)) {
        fprintf(stderr, "POINTER_CHILD=0x%lx\n", (unsigned long)child_return);
    }
    XCloseDisplay(display);
    return 0;
}
