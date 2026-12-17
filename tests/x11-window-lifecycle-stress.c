#define _DEFAULT_SOURCE
#include <X11/Xlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s CYCLES RESIZES_PER_WINDOW\n", argv[0]);
        return 2;
    }
    const int cycles = atoi(argv[1]);
    const int resizes = atoi(argv[2]);
    if (cycles < 1 || cycles > 500 || resizes < 1 || resizes > 100) {
        fprintf(stderr, "invalid stress bounds\n");
        return 2;
    }

    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "cannot open X11 display\n");
        return 1;
    }
    const int screen = DefaultScreen(display);
    const Window root = RootWindow(display, screen);

    for (int cycle = 0; cycle < cycles; ++cycle) {
        const Window window = XCreateSimpleWindow(
            display, root, 40 + (cycle % 8) * 30, 40 + (cycle % 6) * 25,
            640, 480, 0, BlackPixel(display, screen), WhitePixel(display, screen)
        );
        XStoreName(display, window, "MRX lifecycle stress");
        XSelectInput(display, window, StructureNotifyMask);
        XMapWindow(display, window);
        XSync(display, False);
        usleep(12000);

        for (int resize = 0; resize < resizes; ++resize) {
            const unsigned int width = 320U + (unsigned int)((resize * 37 + cycle * 11) % 500);
            const unsigned int height = 240U + (unsigned int)((resize * 29 + cycle * 7) % 360);
            const int x = 20 + (resize * 17 + cycle * 13) % 900;
            const int y = 20 + (resize * 23 + cycle * 9) % 600;
            XMoveResizeWindow(display, window, x, y, width, height);
            XSync(display, False);
            usleep(5000);
        }

        // Alternate mapped destruction and unmap-then-destroy so both close
        // animation and retained-picture cleanup paths are exercised.
        if (cycle % 2 != 0) {
            XUnmapWindow(display, window);
            XSync(display, False);
            usleep(5000);
        }
        XDestroyWindow(display, window);
        XSync(display, False);
        usleep(5000);
    }

    XCloseDisplay(display);
    printf("PASS: %d managed-window lifecycle cycles with %d resize events each\n",
           cycles, resizes);
    return 0;
}
