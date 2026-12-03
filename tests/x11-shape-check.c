#include <X11/Xlib.h>
#include <X11/extensions/shape.h>

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

static int contains_point(const XRectangle *rectangles, int count, int x, int y) {
    for (int i = 0; i < count; ++i) {
        const int left = rectangles[i].x;
        const int top = rectangles[i].y;
        const int right = left + rectangles[i].width;
        const int bottom = top + rectangles[i].height;
        if (x >= left && x < right && y >= top && y < bottom)
            return 1;
    }
    return 0;
}

static long parse_positive(const char *value, const char *label) {
    char *end = NULL;
    errno = 0;
    const long parsed = strtol(value, &end, 10);
    if (errno != 0 || end == value || *end != '\0' || parsed <= 0) {
        fprintf(stderr, "Invalid %s: %s\n", label, value);
        exit(2);
    }
    return parsed;
}

int main(int argc, char **argv) {
    if (argc != 4) {
        fprintf(stderr, "Usage: %s WINDOW_ID WIDTH HEIGHT\n", argv[0]);
        return 2;
    }

    char *end = NULL;
    errno = 0;
    const unsigned long window_id = strtoul(argv[1], &end, 0);
    if (errno != 0 || end == argv[1] || *end != '\0' || window_id == 0) {
        fprintf(stderr, "Invalid X11 window ID: %s\n", argv[1]);
        return 2;
    }
    const int width = (int)parse_positive(argv[2], "width");
    const int height = (int)parse_positive(argv[3], "height");

    Display *display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "XOpenDisplay failed\n");
        return 1;
    }

    int count = 0;
    int ordering = 0;
    XRectangle *rectangles = XShapeGetRectangles(
        display, (Window)window_id, ShapeBounding, &count, &ordering);
    if (!rectangles || count <= 0) {
        fprintf(stderr, "Window 0x%lx has no readable bounding-shape rectangles\n",
                window_id);
        if (rectangles)
            XFree(rectangles);
        XCloseDisplay(display);
        return 1;
    }

    const int corners[] = {
        0, 0,
        width - 1, 0,
        0, height - 1,
        width - 1, height - 1
    };
    int square_corner_included = 0;
    for (int i = 0; i < 4; ++i) {
        if (contains_point(rectangles, count, corners[i * 2], corners[i * 2 + 1]))
            square_corner_included = 1;
    }
    const int centre_included = contains_point(
        rectangles, count, width / 2, height / 2);

    XFree(rectangles);
    XCloseDisplay(display);

    if (square_corner_included) {
        fprintf(stderr, "Window 0x%lx bounding shape still includes a square corner\n",
                window_id);
        return 1;
    }
    if (!centre_included) {
        fprintf(stderr, "Window 0x%lx bounding shape excludes its centre\n", window_id);
        return 1;
    }

    printf("PASS: rounded X Shape window=0x%lx size=%dx%d\n",
           window_id, width, height);
    return 0;
}
