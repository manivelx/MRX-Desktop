#!/usr/bin/env bash
# Every helper command the Settings app calls must be one its script actually handles.
# Rows read and write through scripts/mrx-* (getArgs/setArgs, "helper:" actions, direct calls),
# and a row that names a command the script does not know fails silently in the UI: a switch
# that never moves, a button that does nothing. This catches that before it ships.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec python3 - "$ROOT" <<'PY'
import re, sys, pathlib

root = pathlib.Path(sys.argv[1])
qml = (root / "prototype/qtquick/qml/design/DsSettingsApp.qml").read_text()
failures, checked = [], 0

def case_labels(script):
    labels = set()
    for line in script.splitlines():
        m = re.match(r"^\s*([A-Za-z0-9_*|-]+)\)", line)
        if m:
            labels.update(x for x in m.group(1).split("|") if x and x != "*")
    return labels

scripts = {}
def script(name):
    if name not in scripts:
        path = root / "scripts" / name
        scripts[name] = path.read_text() if path.exists() else None
    return scripts[name]

def check(name, command, where, key=None):
    global checked
    text = script(name)
    if text is None:
        failures.append(f"{where}: scripts/{name} does not exist")
        return
    checked += 1
    if command not in case_labels(text):
        failures.append(f"{where}: scripts/{name} has no '{command}' command")
    elif key and re.search(rf"(?<![A-Za-z0-9_]){re.escape(key)}(?![A-Za-z0-9_])", text) is None:
        failures.append(f"{where}: scripts/{name} '{command}' does not know the key '{key}'")

def strings(array_text):
    return re.findall(r'"([^"]*)"', array_text)

# Rows: { page: ..., helper: "x", getArgs: [...], setArgs: [...] }
for m in re.finditer(r"\{\s*page:", qml):
    depth, i = 0, m.start()
    while True:
        depth += qml[i] == "{"
        depth -= qml[i] == "}"
        i += 1
        if depth == 0:
            break
    row = qml[m.start():i]
    helper = re.search(r'\bhelper:\s*"([\w-]+)"', row)
    if not helper:
        continue
    title = (re.search(r'title:\s*"([^"]*)"', row) or [None, "?"])[1]
    for field in ("getArgs", "setArgs"):
        args = re.search(rf"{field}:\s*\[([^\]]*)\]", row)
        if args:
            a = strings(args.group(1))
            if a:
                key = a[1] if a[0] in ("get", "set") and len(a) > 1 else None
                check(helper.group(1), a[0], f"row '{title}' {field}", key)
    if "getArgs" not in row and "setArgs" not in row:
        failures.append(f"row '{title}': names a helper but has no getArgs/setArgs")

# Buttons: act: "helper:script:command"
for m in re.finditer(r'act:\s*"helper:([\w-]+):([\w-]+)"', qml):
    check(m.group(1), m.group(2), f"action {m.group(0)}")

# Direct calls: tools.helper("script", ["command", ...]) and helperTextAsync("tag", "script", ["command"])
for m in re.finditer(r'tools\.helper(?:TextAsync)?\(\s*(?:"[^"]*"\s*,\s*)?"(mrx-[\w-]+)"\s*,\s*\[\s*"([\w-]+)"', qml):
    check(m.group(1), m.group(2), f"call {m.group(0)[:60]}")

# Wi-Fi/Bluetooth/other fixed helpers called by name from the data tables above.
if failures:
    print("settings helper check FAILED:")
    for f in failures:
        print("  - " + f)
    sys.exit(1)
print(f"PASS: all {checked} helper commands used by Settings exist in their scripts")
PY
