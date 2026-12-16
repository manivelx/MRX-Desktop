# Drives MRX Connect the way KDE does: ask kuiserver, request a view, update, terminate.
import subprocess, sys, time, os, dbus
bus = dbus.SessionBus()
for _ in range(50):
    if bus.name_has_owner("org.kde.kuiserver"): break
    time.sleep(0.2)
assert bus.name_has_owner("org.kde.kuiserver"), "service missing"
obj = bus.get_object("org.kde.kuiserver", "/JobViewServer")
xml = str(dbus.Interface(obj, "org.freedesktop.DBus.Introspectable").Introspect())
assert "org.kde.JobViewServerV2" in xml
assert not dbus.Interface(obj, "org.kde.kuiserver").requiresJobTracker()
server = dbus.Interface(bus.get_object("org.kde.JobViewServer", "/JobViewServer"), "org.kde.JobViewServerV2")
def view(props):
    path = server.requestView("org.kde.kdeconnect.daemon", 1, dbus.Dictionary(props, signature="sv"))
    return path, dbus.Interface(bus.get_object("org.kde.JobViewServer", path), "org.kde.JobViewV3")
path, v = view({"immediate": True})
v.update(dbus.Dictionary({"title": "Sending to Moto G34 5G", "descriptionLabel1": "File", "descriptionValue1": "Moonlit Tokyo Cityscape with Sakura.png",
    "totalBytes": dbus.UInt64(3874899757), "processedBytes": dbus.UInt64(97622426), "speed": dbus.UInt64(17511219), "totalFiles": dbus.UInt64(0)}, signature="sv"))
shot = sys.argv[1] if len(sys.argv) > 1 else None
if shot:
    time.sleep(1.5); subprocess.run(["import", "-window", "root", shot])
v.terminate(0, "", dbus.Dictionary({}, signature="sv"))
p2, v2 = view({"title": "Sending"}); v2.terminate(100, "Phone disconnected", dbus.Dictionary({}, signature="sv"))
time.sleep(3.5)
tree = str(dbus.Interface(bus.get_object("org.kde.JobViewServer", "/org/mrx/Connect/jobs"), "org.freedesktop.DBus.Introspectable").Introspect())
assert 'name="1"' not in tree, "finished job was not removed"
assert 'name="2"' in tree, "failed job should stay until dismissed"
print("TRANSFER OK")
