#!/usr/bin/env python3
"""Optional end-to-end check: load the remote desktop link in a real Chromium engine (PyQt6-WebEngine) and confirm that
noVNC connects and draws the screen. Usage: browser_check.py URL [screenshot.png]
Needs: pip install PyQt6 PyQt6-WebEngine"""
import os, sys, json
os.environ.setdefault("QTWEBENGINE_CHROMIUM_FLAGS", "--no-sandbox --ignore-certificate-errors --disable-gpu --disable-dev-shm-usage")
from PyQt6.QtWidgets import QApplication
from PyQt6.QtWebEngineWidgets import QWebEngineView
from PyQt6.QtCore import QTimer, QUrl

url = sys.argv[1]; shot = sys.argv[2] if len(sys.argv) > 2 else None
app = QApplication(sys.argv)
view = QWebEngineView(); view.resize(420, 820); view.load(QUrl(url)); view.show()
state = {"tries": 0, "rc": 1}
JS = "(()=>{const c=document.querySelector('#noVNC_container canvas');const s=document.getElementById('noVNC_status');" \
     "return JSON.stringify({status:s?s.textContent:null,canvas:c?[c.width,c.height]:null})})()"

def done(res):
    info = json.loads(res) if res else {}
    ok = bool(info.get("canvas")) and info["canvas"][0] > 0 and "Connected" in (info.get("status") or "")
    if ok or state["tries"] >= 25:
        print(("PASS  " if ok else "FAIL  ") + "noVNC connected in a real browser and drew the screen", info)
        if shot: view.grab().save(shot)
        state["rc"] = 0 if ok else 1
        app.quit()

def poll():
    state["tries"] += 1
    view.page().runJavaScript(JS, done)

t = QTimer(); t.timeout.connect(poll); t.start(1000)
app.exec()
sys.exit(state["rc"])
