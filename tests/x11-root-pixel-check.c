#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/Xcomposite.h>

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

static long parse_number(const char *value, const char *label, long minimum, long maximum) {
    char *end = NULL;
    errno = 0;
    const long parsed = strtol(value, &end, 10);
    if (errno != 0 || end == value || *end != '\0' || parsed < minimum || parsed > maximum) {
        fprintf(stderr, "Invalid %s: %s\n", label, value);
        exit(2);
    }
    return parsed;
}

static unsigned int channel(unsigned long pixel, unsigned long mask) {
    if (mask == 0)
        return 0;
    unsigned int shift = 0;
    while (((mask >> shift) & 1UL) == 0UL)
        ++shift;
    const unsigned long maximum = mask >> shift;
    const unsigned long value = (pixel & mask) >> shift;
    return (unsigned int)((value * 255UL + maximum / 2UL) / maximum);
}

int main(int argc, char **argv) {
    if (argc != 7) {
        fprintf(stderr, "Usage: %s X Y RED GREEN BLUE TOLERANCE\n", argv[0]);
        return 2;
    }
    const int x = (int)parse_number(argv[1], "x", 0, 32767);
    const int y = (int)parse_number(argv[2], "y", 0, 32767);
    const unsigned int expected[3] = {
        (unsigned int)parse_number(argv[3], "red", 0, 255),
        (unsigned int)parse_number(argv[4], "green", 0, 255),
        (unsigned int)parse_number(argv[5], "blue", 0, 255)
    };
    const unsigned int tolerance = (unsigned int)parse_number(argv[6], "tolerance", 0, 255);

    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "XOpenDisplay failed\n");
        return 1;
    }
    const int screen = DefaultScreen(display);
    if (x >= DisplayWidth(display, screen) || y >= DisplayHeight(display, screen)) {
        fprintf(stderr, "Sample coordinate (%d,%d) is outside the root window\n", x, y);
        XCloseDisplay(display);
        return 2;
    }
    /*
     * xcompmgr's client-side mode renders the composed screen into the
     * Composite Overlay Window. The root drawable is not the final output
     * surface in this mode, so sample the overlay explicitly.
     */
    int event_base = 0;
    int error_base = 0;
    int major = 0;
    int minor = 0;
    if (!XCompositeQueryExtension(display, &event_base, &error_base) ||
        !XCompositeQueryVersion(display, &major, &minor)) {
        fprintf(stderr, "X Composite extension is unavailable\\n");
        XCloseDisplay(display);
        return 1;
    }
    const Window root = RootWindow(display, screen);
    const Window overlay = XCompositeGetOverlayWindow(display, root);
    XSync(display, False);
    XImage *image = XGetImage(display, overlay, x, y, 1, 1, AllPlanes, ZPixmap);
    if (!image) {
        fprintf(stderr, "XGetImage on compositor overlay failed at (%d,%d)\\n", x, y);
        XCompositeReleaseOverlayWindow(display, root);
        XCloseDisplay(display);
        return 1;
    }
    const unsigned long pixel = XGetPixel(image, 0, 0);
    const Visual *visual = DefaultVisual(display, screen);
    const unsigned int actual[3] = {
        channel(pixel, visual->red_mask),
        channel(pixel, visual->green_mask),
        channel(pixel, visual->blue_mask)
    };
    XDestroyImage(image);
    XCompositeReleaseOverlayWindow(display, root);
    XCloseDisplay(display);

    int matches = 1;
    for (int i = 0; i < 3; ++i) {
        const unsigned int difference = actual[i] > expected[i]
            ? actual[i] - expected[i] : expected[i] - actual[i];
        if (difference > tolerance)
            matches = 0;
    }
    printf("compositor-overlay pixel (%d,%d) actual=#%02x%02x%02x expected=#%02x%02x%02x tolerance=%u\n",
           x, y, actual[0], actual[1], actual[2],
           expected[0], expected[1], expected[2], tolerance);
    return matches ? 0 : 1;
}
