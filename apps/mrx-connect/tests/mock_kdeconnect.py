#!/usr/bin/env python3
"""A tiny stand-in for kdeconnectd on the session bus.

It exports the same service name, object paths and method/property names that
MRX Connect calls, with one paired phone, and appends every call it receives to
the file given as argv[1]. It exists so the real D-Bus code path can be tested
without a phone.
"""
import sys, json
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

LOG = open(sys.argv[1], "a", buffering=1)
def log(*a): LOG.write(" ".join(str(x) for x in a) + "\n")

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
name = dbus.service.BusName("org.kde.kdeconnect", bus)

ID = "mockphone_1"
PLUGINS = ["battery", "ping", "findmyphone", "share", "clipboard", "notifications", "mprisremote",
           "remotecontrol", "remotecommands", "sftp", "sms", "connectivity_report"]
PREFIXED = ["kdeconnect_" + p for p in PLUGINS]   # the real daemon reports plugin ids with this prefix
announced = ["mock-pc"]

class Obj(dbus.service.Object):
    props = {}
    def GetAllFor(self, iface): return self.props.get(iface, {})

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface):
        log("GetAll", self._object_path, iface)
        return dbus.Dictionary(self.props.get(iface, {}), signature="sv")

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ssv")
    def Set(self, iface, prop, value):
        log("Set", self._object_path, iface, prop, value)
        self.props.setdefault(iface, {})[prop] = value

class Daemon(Obj):
    @dbus.service.method("org.kde.kdeconnect.daemon", in_signature="bb", out_signature="as")
    def devices(self, a, b): log("devices"); return [ID]
    @dbus.service.method("org.kde.kdeconnect.daemon", out_signature="s")
    def announcedName(self): return announced[0]
    @dbus.service.signal("org.kde.kdeconnect.daemon")
    def deviceListChanged(self): pass
    @dbus.service.method("org.kde.kdeconnect.daemon", in_signature="s")
    def setAnnouncedName(self, n): announced[0] = n; log("setAnnouncedName", n)

class Device(Obj):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.props = {"org.kde.kdeconnect.device": {
            "name": "Mock Phone", "type": "smartphone", "iconName": "smartphone", "isReachable": True,
            "isPaired": True, "isPairRequested": False, "isPairRequestedByPeer": False,
            "supportedPlugins": dbus.Array(PREFIXED, signature="s")}}
    @dbus.service.method("org.kde.kdeconnect.device", out_signature="as")
    def loadedPlugins(self): return PREFIXED
    @dbus.service.signal("org.kde.kdeconnect.device", signature="b")
    def reachableChanged(self, r): pass

def plugin(path, iface, methods, props=None):
    class P(Obj):
        pass
    for mname, sig_in, sig_out in methods:
        n = len(list(dbus.Signature(sig_in)))
        args = ", ".join("a%d" % i for i in range(n))
        def handler(self, *a, _m=mname, _o=sig_out):
            log(iface.rsplit(".", 1)[-1] + "." + _m, *a)
            return {"mountAndWait": True, "isMounted": False}.get(_m) if _o else None
        fn = eval("lambda self%s: handler(self%s)" % ((", " + args) if n else "", (", " + args) if n else ""),
                  {"handler": handler})
        fn.__name__ = mname
        setattr(P, mname, dbus.service.method(iface, in_signature=sig_in, out_signature=sig_out)(fn))
    o = P(bus, path)
    o.props = {iface: props or {}}
    return o

D = "/modules/kdeconnect/devices/" + ID
objs = [Daemon(bus, "/modules/kdeconnect"), Device(bus, D)]
I = "org.kde.kdeconnect.device."
objs.append(plugin(D + "/battery", I + "battery", [], {"charge": 55, "isCharging": True}))
objs.append(plugin(D + "/connectivity_report", I + "connectivity_report", [], {"cellularNetworkType": "LTE", "cellularNetworkStrength": 4,
    "subscriptionsJson": json.dumps([{"name": "Airtel", "networkType": "LTE", "signalStrength": 4}, {"name": "Jio", "networkType": "5G", "signalStrength": 3}])}))
objs.append(plugin(D + "/ping", I + "ping", [("sendPing", "", "")]))
objs.append(plugin(D + "/findmyphone", I + "findmyphone", [("ring", "", "")]))
objs.append(plugin(D + "/clipboard", I + "clipboard", [("sendClipboard", "", "")]))
objs.append(plugin(D + "/share", I + "share", [("shareUrl", "s", ""), ("shareText", "s", "")]))
class Notif(Obj):
    @dbus.service.method(I + "notifications", out_signature="as")
    def activeNotifications(self): return ["n1", "n2"]
    @dbus.service.method(I + "notifications", in_signature="ss")
    def sendReply(self, a, b): log("notifications.sendReply", a, b)
objs.append(Notif(bus, D + "/notifications"))
for nid, app, title, text, reply in (("n1", "Messages", "Mock Contact", "Hello from the mock phone", "r1"), ("n2", "Mail", "Newsletter", "Weekly digest", "")):
    class N(Obj):
        @dbus.service.method(I + "notifications.notification")
        def dismiss(self): log("notification.dismiss", self._object_path)
    n = N(bus, D + "/notifications/" + nid)
    n.props = {I + "notifications.notification": {"appName": app, "title": title, "text": text, "ticker": title,
                                                   "replyId": reply, "dismissable": True, "silent": False, "internalId": nid}}
    objs.append(n)
objs.append(plugin(D + "/mprisremote", I + "mprisremote", [("sendAction", "s", ""), ("requestPlayerList", "", "")],
                   {"player": "Mock Player", "playerList": dbus.Array(["Mock Player", "Other"], signature="s"), "isPlaying": True,
                    "title": "Mock Song", "artist": "Mock Artist", "album": "Mock Album", "volume": 70, "length": 200000, "position": 50000, "canSeek": True}))
objs.append(plugin(D + "/remotecontrol", I + "remotecontrol", [("sendCommand", "a{sv}", "")]))
objs.append(plugin(D + "/remotecommands", I + "remotecommands", [("triggerCommand", "s", "")],
                   {"commands": json.dumps({"c1": {"name": "Mock Lock", "command": "lock"}, "c2": {"name": "Mock Beep", "command": "beep"}}).encode()}))
class Sftp(Obj):
    @dbus.service.method(I + "sftp", out_signature="b")
    def isMounted(self): return False
    @dbus.service.method(I + "sftp", out_signature="b", timeout=1)
    def mountAndWait(self): log("sftp.mountAndWait"); return True
    @dbus.service.method(I + "sftp")
    def unmount(self): log("sftp.unmount")
    @dbus.service.method(I + "sftp", out_signature="a{ss}")
    def getDirectories(self): log("sftp.getDirectories"); return {"/run/user/1000/kdeconnect/mock/sdcard": "Internal storage"}
    @dbus.service.method(I + "sftp", out_signature="s")
    def getMountError(self): log("sftp.getMountError"); return "sshfs finished with exit code 1"
objs.append(Sftp(bus, D + "/sftp"))
objs.append(plugin(D + "/sms", I + "sms", [("sendSms", "avsavx", "")]))   # current signature: addresses, text, attachments, subID

# The MPRIS player kdeconnectd publishes for the phone's player; the cover image lives in its Metadata.
mpris_name = dbus.service.BusName("org.mpris.MediaPlayer2.kdeconnect.mpris_test", bus)
mp = Obj(mpris_name, "/org/mpris/MediaPlayer2")
mp.props = {"org.mpris.MediaPlayer2": {"Identity": "Mock Player - Mock Phone"},
            "org.mpris.MediaPlayer2.Player": {"Metadata": dbus.Dictionary({"mpris:artUrl": "file:///tmp/mockart.png", "xesam:title": "Mock Song"}, signature="sv")}}
objs.append(mp)

def fire():
    # Simulates a phone connecting later: the app must notice without a manual rescan.
    log("emit deviceListChanged")
    objs[0].deviceListChanged()
    return False
def fire_device():
    log("emit reachableChanged")
    objs[1].reachableChanged(True)
    return False
GLib.timeout_add(3000, fire)
GLib.timeout_add(3400, fire_device)

log("ready")
GLib.MainLoop().run()
