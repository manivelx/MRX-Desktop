# Integrating MRX Connect into MRX-Desktop

Notes for whoever wires this into the shell. Nothing here changes the standalone app.

## 1. Standalone first

`mrx-connect --toggle` shows or hides the running instance (it starts one if none runs, via `--show`). The D-Bus surface is `org.mrx.Connect` at `/`, with `Show()`, `Hide()`, `Toggle()` and `Quit()`. The repo currently launches `kdeconnect-app` from a keybind; pointing that at `mrx-connect --toggle` is the lowest-effort swap.

## 2. Design components

`qml/Ds*.qml` are copies of `prototype/qtquick/qml/design/` with one change: the `import MRX.Probe 1.0` line is removed so they work outside the shell module. `DsIcon.qml` has extra icon cases appended (phone, laptop, tablet, tv, send, folder, download, mouse, terminal, message, find, unlink, link, trash, plus, close, signal, batt, home, reply, chev). If embedding in the shell, merge those cases into the shell's `DsIcon` and drop the copies, so one design system remains. The `C*.qml` files (CCard, CButton, CField, CSection, CEmpty) are new and only use `DsTheme` tokens.

`Main.qml` binds `DsTheme.mode / accent / scale / animate` from `Prefs`. In the shell, delete those four `Binding` blocks; the shell's own theme drives it.

## 3. What the pages need

Every page is a `Flickable` or `Item` that expects one context object, `Backend` (and `SettingsPage` also reads `Prefs`). Pages emit `navigate(string page)`; `Main.qml` connects it. To embed one page, load it with a `Loader` and provide those objects.

`Backend` (C++, `src/backend.h`) exposes: `devices`, `notifications`, `commands` (models), `online`, `selectedId`, `selected` (map: id, name, type, reachable, paired, pairRequested, pairRequestedByPeer, battery, charging, cellType, cellStrength, plugins, supported, state), `media`, `sftp`, `announcedName`, plus invokable actions (ping, ring, shareFiles, mediaAction, pointerMove, and so on) and a `toast(message, error)` signal. The UI never calls D-Bus itself.

## 4. Backend contract

All D-Bus work is in `src/dbus.cpp` (async, no introspection needed) and `src/backend.cpp`. The whole KDE Connect dependency sits behind `Backend`; a different engine would replace `backend.cpp` and keep the QML untouched. Signals from `kdeconnectd` are consumed through one catch-all handler (`Backend::onSignal`), so nothing polls.

## 5. Single process

This is a Qt/C++ app, matching the shell's Qt Quick host. To fold it into the shell process, add `src/*.cpp` and the `qml/` module to the shell's CMake target, register `Backend` as a context property (or a QML singleton), and skip `AppService` and the single-instance code in `main.cpp`. `kdeconnectd` remains a separate process either way.

## 6. Window rules and remote desktop

The phone mirror's window has WM class `mrx-mirror` and title `MRX Mirror - <phone model>`. After it maps, MRX Connect sets its WM_NORMAL_HINTS to a fixed size (min = max = phone aspect) and configures it; MRX-Desktop's WM floats fixed-size windows and re-evaluates on WM_NORMAL_HINTS changes, so no WM change is needed. An explicit class rule for `mrx-mirror` would be an optional belt-and-braces addition. The remote desktop opens ports 8443-8459 on the LAN (TLS only) while sharing; `x11vnc` listens on a random localhost port.

## 6b. Screen features and icon

`src/remote.*` is `Share` (x11vnc + TLS/WebSocket bridge + bundled noVNC from `third_party/novnc`, needs Qt Network with TLS), `src/screen.*` holds `Mirror` (adb + scrcpy) and `AdbFiles` (list/push/pull). Neither touches KDE Connect except that `ScreenPage.qml` calls `Backend.shareUrl()` to send the link to the phone. The logo lives in `assets/icons/hicolor/*` and is compiled in as `:/icons/N.png`; `main.cpp` calls `setWindowIcon` so the compositor and bars get it without an installed `.desktop` file.

## 7. Test aids

`mrx-connect --demo` (fake data), `--screenshots DIR` (writes a PNG per page and theme; works with `QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software`), and `tests/run_tests.sh` (integration test against `tests/mock_kdeconnect.py`, needs `python3-dbus` and `python3-gi`).
