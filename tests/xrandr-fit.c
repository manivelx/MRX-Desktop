/* Select a RandR output mode matching the root framebuffer size.
 * Modes created by a client are dropped when it disconnects unless a CRTC
 * uses them, so create, attach and apply must happen in one process
 * (the xrandr CLI cannot do that across --newmode/--addmode). */
#include <X11/Xlib.h>
#include <X11/extensions/Xrandr.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) { fprintf(stderr, "xrandr-fit: cannot open display\n"); return 1; }
    Window root = DefaultRootWindow(dpy);
    int w = DisplayWidth(dpy, DefaultScreen(dpy));
    int h = DisplayHeight(dpy, DefaultScreen(dpy));
    XRRScreenResources *res = XRRGetScreenResources(dpy, root);
    if (!res || res->noutput < 1 || res->ncrtc < 1) { fprintf(stderr, "xrandr-fit: no RandR outputs\n"); return 1; }
    RROutput out = 0;
    for (int i = 0; i < res->noutput && !out; i++) {
        XRROutputInfo *oi = XRRGetOutputInfo(dpy, res, res->outputs[i]);
        if (oi && oi->connection == RR_Connected) out = res->outputs[i];
        if (oi) XRRFreeOutputInfo(oi);
    }
    if (!out) { fprintf(stderr, "xrandr-fit: no connected output\n"); return 1; }
    XRROutputInfo *oi = XRRGetOutputInfo(dpy, res, out);
    RRCrtc crtc = oi->crtc ? oi->crtc : res->crtcs[0];
    XRRFreeOutputInfo(oi);
    for (int i = 0; i < res->nmode; i++) {
        if ((int)res->modes[i].width == w && (int)res->modes[i].height == h) {
            /* A matching mode already exists: just use it. */
            XRRAddOutputMode(dpy, out, res->modes[i].id);
            Status s = XRRSetCrtcConfig(dpy, res, crtc, CurrentTime, 0, 0, res->modes[i].id, RR_Rotate_0, &out, 1);
            XSync(dpy, False);
            return s == RRSetConfigSuccess ? 0 : 1;
        }
    }
    char name[64];
    snprintf(name, sizeof name, "mrxfit%dx%d", w, h);
    XRRModeInfo m;
    memset(&m, 0, sizeof m);
    m.width = w; m.height = h;
    m.hTotal = w + 160; m.vTotal = h + 30;
    m.hSyncStart = w + 48; m.hSyncEnd = w + 80;
    m.vSyncStart = h + 3;  m.vSyncEnd = h + 8;
    m.dotClock = (unsigned long)m.hTotal * m.vTotal * 60UL;
    m.name = name; m.nameLength = strlen(name);
    RRMode id = XRRCreateMode(dpy, root, &m);
    XRRAddOutputMode(dpy, out, id);
    Status s = XRRSetCrtcConfig(dpy, res, crtc, CurrentTime, 0, 0, id, RR_Rotate_0, &out, 1);
    XSync(dpy, False);
    if (s != RRSetConfigSuccess) { fprintf(stderr, "xrandr-fit: SetCrtcConfig failed (%d)\n", s); return 1; }
    return 0;
}
