#!/usr/bin/env python3
"""A kdeconnectd stand-in with two phones and deliberately slow replies. argv[1] is the call log."""
import sys
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

LOG = open(sys.argv[1], "a", buffering=1)
def log(*a): LOG.write(" ".join(str(x) for x in a) + "\n")

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
ROOT, I = "/modules/kdeconnect", "org.kde.kdeconnect.device."
PLUGINS = ["notifications", "sftp", "sms", "mprisremote"]
PHONES = ["phone_a", "phone_b"]
NOTIFS = ["n1", "n2"]

def later(ms, fn, *args):
    GLib.timeout_add(ms, lambda: fn(*args) and False)

class Props(dbus.service.Object):
    def __init__(self, path, props, delay=0):
        super().__init__(bus, path)
        self.props, self.delay = props, delay

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}",
                         async_callbacks=("ok", "err"))
    def GetAll(self, iface, ok, err):
        value = dbus.Dictionary(self.props, signature="sv")
        if self.delay: later(self.delay, ok, value)
        else: ok(value)

class Daemon(dbus.service.Object):
    @dbus.service.method("org.kde.kdeconnect.daemon", in_signature="bb", out_signature="as")
    def devices(self, a, b): return PHONES
    @dbus.service.method("org.kde.kdeconnect.daemon", out_signature="s")
    def announcedName(self): return "mock"
    @dbus.service.method("org.mrx.Test", in_signature="s")
    def Do(self, what):
        if what == "sftp-signal": sftp[0].mounted()
        elif what == "remove-n1": NOTIFS.remove("n1"); notes[0].notificationRemoved("n1")
        elif what == "quit": later(50, bus.release_name, "org.kde.kdeconnect")

class Device(Props):
    @dbus.service.method("org.kde.kdeconnect.device", out_signature="as")
    def loadedPlugins(self): return ["kdeconnect_" + p for p in PLUGINS]

class Notifications(dbus.service.Object):
    @dbus.service.method(I + "notifications", out_signature="as")
    def activeNotifications(self): return NOTIFS
    @dbus.service.signal(I + "notifications", signature="s")
    def notificationRemoved(self, pid): pass

class Sftp(dbus.service.Object):
    @dbus.service.method(I + "sftp", out_signature="b")
    def isMounted(self): return False
    @dbus.service.method(I + "sftp", out_signature="b", async_callbacks=("ok", "err"))
    def mountAndWait(self, ok, err): later(2000, ok, False)
    @dbus.service.method(I + "sftp", out_signature="s")
    def getMountError(self): return "sshfs finished with exit code 1"
    @dbus.service.method(I + "sftp", out_signature="a{ss}")
    def getDirectories(self): return dbus.Dictionary({}, signature="ss")
    @dbus.service.signal(I + "sftp")
    def mounted(self): pass

class Sms(dbus.service.Object):
    # Answers after the caller's 5 s timeout, as a phone on a poor link does.
    @dbus.service.method(I + "sms", in_signature="avsavx", async_callbacks=("ok", "err"))
    def sendSms(self, addresses, text, attachments, sub, ok, err):
        log("sendSms"); later(6000, ok)

class SmsOld(dbus.service.Object):
    @dbus.service.method(I + "sms", in_signature="ss")
    def sendSms(self, number, text): log("sendSms")

class Player(Props):
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ssv")
    def Set(self, iface, prop, value):
        log("Set", prop, int(value))

daemon = Daemon(bus, ROOT)
keep, sftp, notes = [], [], []
for phone in PHONES:
    path = ROOT + "/devices/" + phone
    keep.append(Device(path, {"name": phone, "type": "smartphone", "isReachable": True, "isPaired": True,
                              "supportedPlugins": dbus.Array(["kdeconnect_" + p for p in PLUGINS], signature="s")}))
    notes.append(Notifications(bus, path + "/notifications"))
    for i, nid in enumerate(("n1", "n2")):
        keep.append(Props(path + "/notifications/" + nid, {"appName": "Mail", "title": nid, "text": nid},
                          delay=1500 if i else 0))
    sftp.append(Sftp(bus, path + "/sftp"))
    keep.append(Sms(bus, path + "/sms"))
    keep.append(Player(path + "/mprisremote", {"volume": 50}))
name = dbus.service.BusName("org.kde.kdeconnect", bus)
log("ready")
GLib.MainLoop().run()
