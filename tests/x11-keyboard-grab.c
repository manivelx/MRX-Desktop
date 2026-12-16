#include <X11/Xlib.h>
#include <stdio.h>

int main(void) {
    Display *display = XOpenDisplay(NULL);
    if (display == NULL) {
        fprintf(stderr, "cannot open X11 display\n");
        return 1;
    }

    const int status = XGrabKeyboard(display, DefaultRootWindow(display), True,
                                     GrabModeAsync, GrabModeAsync, CurrentTime);
    if (status != GrabSuccess) {
        fprintf(stderr, "XGrabKeyboard failed with status %d\n", status);
        XCloseDisplay(display);
        return 2;
    }

    puts("KEYBOARD_GRAB_READY");
    fflush(stdout);
    for (;;) {
        XEvent event;
        XNextEvent(display, &event);
    }
}
