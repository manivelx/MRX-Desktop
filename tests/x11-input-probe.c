#include <X11/Xlib.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    Display *display = XOpenDisplay(NULL);
    if (display == NULL) {
        fprintf(stderr, "cannot open X11 display\n");
        return 1;
    }

    const int screen = DefaultScreen(display);
    XSetWindowAttributes attributes;
    memset(&attributes, 0, sizeof(attributes));
    attributes.override_redirect = True;
    attributes.background_pixel = BlackPixel(display, screen);
    attributes.event_mask = ButtonPressMask;

    const Window window = XCreateWindow(
        display, RootWindow(display, screen),
        0, 0, 1280, 1024, 0,
        CopyFromParent, InputOutput, CopyFromParent,
        CWOverrideRedirect | CWBackPixel | CWEventMask, &attributes
    );
    if (window == None) {
        fprintf(stderr, "could not create underlying input probe window\n");
        XCloseDisplay(display);
        return 1;
    }

    XMapWindow(display, window);
    XSync(display, False);
    printf("WINDOW 0x%lx\n", (unsigned long)window);
    fflush(stdout);

    for (;;) {
        XEvent event;
        XNextEvent(display, &event);
        if (event.type == ButtonPress) {
            printf("CLICK %d %d\n", event.xbutton.x_root, event.xbutton.y_root);
            fflush(stdout);
        }
    }
}
