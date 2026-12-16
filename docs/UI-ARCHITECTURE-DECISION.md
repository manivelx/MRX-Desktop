# MRX UI architecture decision and validation plan

**Status:** Qt Quick 6 is the selected implementation candidate. Production architecture approval is conditional on the physical GT 740 / NVIDIA 470 / CachyOS X11 validation gate.

**Decision date:** 2026-11-30  
**Baseline:** `development` at `1645f3be152f01dcdc6a37cca0cb5fdf8ba270ce`

## 1. Decision

Build an MRX-owned desktop-shell host in C++ using Qt 6 Gui, QML and Qt Quick. Use QML for presentation and a narrow C++ host for application lifecycle, QML loading, rendering policy and IPC. Use a separate, isolated XCB adapter for X11-specific surface roles and EWMH properties.

Do not use Quickshell as a runtime dependency or shell host. Existing Quickshell-derived QML is legacy source material only: it must be audited, selectively ported and relicensed/attributed correctly before reuse. Do not bulk-copy the current shell into the new host.

Qt Quick is the strongest overall candidate because it combines a mature scene-graph UI, first-class C++/QML integration, a supported X11 XCB platform plugin, OpenGL through Qt's Rendering Hardware Interface, and a mature animation system. This is a reasoned framework selection, not proof that the legacy GPU path works. Hardware validation is a hard gate.

## 2. Constraints that must not change

- Preserve the Rust window manager and its authority over application windows, workspaces, focus policy, RandR topology, ICCCM and EWMH client state.
- Preserve the existing versioned local IPC v3 contract. The UI host is a client, never a second WM.
- Keep the compositor independent of both the WM and UI host. The UI renders its own surfaces; it does not composite application windows.
- Initial graphics target: desktop OpenGL / GLX on X11 using the installed NVIDIA 470 driver.
- No Vulkan, GBM, Wayland or DRM/KMS dependencies in the initial X11 implementation.
- No mandatory Quickshell process, Quickshell modules or Quickshell-specific IPC.
- No Rust/Qt binding layer unless a measured need emerges. A small C++ host and existing IPC are sufficient.
- Keep all Qt/XCB/native-window code behind the X11 adapter.
- Preserve existing BSPWM, SDDM, lock-screen, Picom, kernel, NVIDIA and boot configuration. Development and validation must run in a disposable nested X server or a dedicated disposable session, not replace the user's active desktop.

## 3. Candidate comparison

| Area | Qt Quick 6 | Slint | GTK4 |
|---|---|---|---|
| X11 path | Qt XCB QPA plugin | Winit X11 backend | GDK X11 backend |
| OpenGL | Qt Quick RHI OpenGL backend | FemtoVG OpenGL renderer | GSK OpenGL renderer |
| Software fallback | Qt Quick software adaptation | Skia software renderer | Cairo renderer |
| UI composition | QML scene graph, states, transitions, controls | Declarative Slint UI | GTK widgets and GSK |
| C++ host | Native, first-class | Available, but Rust-oriented ecosystem | Native, first-class |
| Rust integration | Through IPC; no binding needed | Strong | Through bindings |
| Shell-specific integration | Flexible QWindow/QQuickWindow + XCB adapter | Requires custom X11 surface integration | Requires custom X11 surface integration |
| Ecosystem / examples | Broad Qt/QML ecosystem | Smaller, growing | Broad GNOME/GTK ecosystem |
| Assessment | Best fit for custom animated shell | Strong lightweight fallback candidate | Strong conventional desktop UI toolkit |

The alternatives remain available as evidence-based fallbacks only if Qt fails a critical hardware or performance gate. Do not repeatedly reopen the decision without new measurements.

## 4. Process and ownership architecture

```text
MRX UI Host (C++ / Qt 6)
  ├── QML engine and Qt Quick scene graph
  ├── IPC v3 client (local Unix socket)
  ├── surface lifecycle and input routing
  └── X11 adapter (XCB; isolated)
         ├── dock / panel EWMH roles and struts
         ├── popup / transient relationships
         ├── focus and activation requests
         └── geometry and X11 event integration

                 IPC v3
                    |
             Rust MRX Core / WM
                    |
             X11 application windows

Independent MRX compositor
  └── GLX / XRender composition, shadows and presentation
```

### Authority boundaries

- Rust WM: application-window management, workspace state, monitor topology, focus policy and EWMH root/client state.
- Rust core: settings, session policy, services, operations, health and supervision.
- Qt host: QML engine, shell surfaces, UI lifecycle, local presentation state and IPC client.
- X11 adapter: only the native X11 operations needed to create and classify MRX-owned shell surfaces. It must not manage ordinary application windows.
- Compositor: independent X11 compositor selection, redirection, composition and presentation. It must not depend on Qt or the WM's internal Rust types.

### IPC

Use the existing v3 newline-delimited JSON protocol over the private local Unix socket. Implement a small C++ asynchronous client using Qt's Unix-socket support (or a small POSIX socket wrapper if required by protocol framing). Support request IDs, protocol-version checks, snapshot subscription, reconnection, bounded messages and structured errors. Do not spawn `mrxctl` for every UI action, and do not introduce a second protocol.

## 5. Qt / graphics policy

- Request the Qt Quick OpenGL RHI backend explicitly before creating any QQuickWindow.
- Use the XCB QPA plugin on X11. Fail closed if the process is not in an X11 session; do not silently start a Wayland path.
- Request desktop OpenGL without forcing an unverified minimum version. Record the actual GL vendor, renderer, version, profile, extensions and Qt graphics API at runtime; choose a minimum only after testing the target GT 740.
- Detect and report software rendering (llvmpipe, softpipe, swrast). A software fallback may be useful for recovery/testing but does not pass the hardware-acceleration gate.
- Test both Qt render loops. Do not assume threaded rendering is automatically faster or stable on this driver. Qt documents that render-loop selection depends on platform/driver and that multiple visible QQuickWindows can change animation pacing behavior.
- Keep the shell's visual effects within the verified feature set. Avoid expensive blur, large full-screen shader layers, continuously animated backgrounds and unnecessary offscreen layers.
- Use one shared `QQmlEngine` for shell surfaces. Create one panel surface per monitor and pool the system-center popup rather than constructing an engine per window. Measure the effect of multiple visible `QQuickWindow` instances on render-loop selection and frame pacing.
- Keep the initial QML subset software-renderer compatible: basic Qt Quick primitives and controls only. Do not add `MultiEffect`, `ShaderEffect`, large offscreen layers or perpetual idle animations until separately justified and measured.
- Do not assume `Qt::Popup` automatically grabs input or dismisses on Escape/outside click. MRX must implement and test those behaviors. Keep a managed utility fallback for environments where popup grabs fail.
- Rounded corners and child clipping must be validated on actual rendered windows, not inferred from QML declarations.
- Qt transparency is only surface alpha. Real desktop shadows and application-window composition belong to the independent compositor.

## 6. Qt version and dependency policy

Use the distribution's supported Qt 6 packages, with Qt 6.8 LTS as the compatibility baseline and a current Qt 6 LTS build (6.12 where available) in the test matrix. Do not vendor Qt or pin to a short-lived patch release. Record the exact Qt, QML module and xcb package versions in each validation report.

Keep the initial dependency set small: Qt 6 Core, Gui, Qml and Quick, plus the XCB client library. Add Qt Quick Effects or other modules only after checking their licensing, packaging and runtime cost. Avoid Qt WebEngine, Qt Quick 3D, Qt Wayland Compositor, Vulkan and other unnecessary modules.

### Licensing

Qt Community Edition is not one uniform license. Review the exact license of every linked Qt module and third-party component for the exact Qt version being packaged. Prefer LGPL-compatible modules and dynamic linking; retain license texts and notices, provide Qt source/relinking information as required, and do not assume the root MIT license overrides Qt's LGPL/GPL obligations. Some Qt modules are GPL-only for open-source users. Do not add GPL-only modules unless the project deliberately accepts the resulting licensing consequences. Preserve the separate GPL-3.0 notices for existing end4-pC-derived shell files until those files are removed or individually reviewed.

## 7. Mandatory prototype gate

A disposable Qt Quick prototype lives under `prototype/qtquick/`. It is not installed, does not change the active desktop and does not modify the production session.

### Test matrix

| Test | Required evidence | Gate |
|---|---|---|
| X11 backend | QPA platform and X server session recorded | Must be XCB/X11 |
| GLX/OpenGL | Vendor, renderer, GL version, Qt graphics API | Must use NVIDIA hardware renderer |
| Acceleration | Renderer not llvmpipe/softpipe/swrast; GPU activity observed | Must pass |
| Render loops | auto/basic/threaded tested independently | At least one stable mode; choose measured winner |
| Rounded corners / clipping | visual screenshot and input hit-test at corners | Must pass |
| Alpha / shadows | alpha surface and compositor behavior recorded | No black/opaque artifacts; compositor owns shadow |
| Popup | placement, transient parent, focus, outside-click and keyboard behavior | Must pass |
| Animation | frame pacing and missed/stalled frame observations | No persistent stalls or runaway CPU |
| Memory | idle/active PSS, private dirty and peak RSS | Record and set budgets after baseline |
| CPU/GPU | idle and active utilization | No persistent high idle use |
| Stability | minimum 60-minute run; repeated popup open/close; no crash/hang | Must pass |

Use Xvfb/Xephyr only for host logic and automated smoke tests. They cannot establish NVIDIA acceleration or compositor behavior. The physical test must use the actual GT 740 / 470 driver on CachyOS X11.

### Comparison policy

Run a small Slint and GTK4 smoke prototype only if Qt fails or has a borderline result. Compare startup, PSS, idle CPU, frame pacing, X11 popup behavior, alpha/clipping and implementation complexity under the same hardware/session conditions. Do not spend time building three full shells.

### Stop conditions

Do not integrate the prototype into the production session if:
- Qt falls back to software rendering on the target GPU.
- GLX initialization is unstable or crashes the session.
- Popup focus/placement cannot be made reliable under the MRX WM.
- Alpha surfaces or clipping fail with the MRX compositor.
- There are repeatable render stalls, leaks or unacceptable resource use.

If a stop condition occurs, isolate the failing Qt/driver/X11 layer and run the limited Slint/GTK comparison before making a new decision.

## 8. Implementation phases after the hardware gate

1. **Prototype and evidence:** maintain the disposable Qt Quick probe, strengthen Xvfb interaction tests, and complete the physical GT 740 / NVIDIA 470 validation gate.
2. **Host foundation (isolated):** shared-engine lifecycle, CMake/QML module layout, logging, software-compatible QML subset and the narrow X11 adapter. This work may proceed before hardware approval but must remain non-installed.
3. **IPC client:** v3 handshake, request correlation, subscription, reconnection, error handling and tests.
4. **Surface system:** panel/dock roles, struts, popup modes, transient windows, focus, per-monitor geometry and hotplug handling.
5. **Design system:** tokens, typography, icon strategy, radii, clipping, shadows, animation curves, hover/focus/pressed/disabled states and accessibility.
6. **Shell components:** panel, launcher, workspace view, system center, notifications, settings, overview and session controls.
7. **Production integration:** only after the physical hardware gate, map supported MRX IPC actions; remove Quickshell runtime assumptions; preserve fallback/recovery behavior.
8. **Validation and packaging:** Xvfb/Xephyr CI, physical GT 740 test, long-run stability, licensing inventory, reproducible packages and rollback.

No production session integration, session installation or broad shell-component migration begins before the physical GT 740 hardware gate passes. Isolated host lifecycle, QML, IPC, adapter and Xvfb work may proceed on the prototype branch without changing the active desktop.

## 9. Current status

The Rust WM, IPC v3, X11 protocol handling and isolated Composite/Damage probes remain the existing foundation. The current Quickshell shell is not yet production-validated on GT 740 / NVIDIA 470. The Qt Quick prototype remains isolated and non-installed.

The prototype now shares one QML engine across its panel and popup, packages QML as a compiled module, subscribes asynchronously to MRX IPC v3, renders monitor-local workspaces and sends workspace-switch requests. It uses a basic software-compatible QML subset, a typed C++ popup controller with explicit grab-based dismissal and a managed utility fallback, and detects `_NET_WM_CM_Sn` at startup to select translucent or opaque surfaces without requiring a compositor. The host can select either Qt Quick's OpenGL API or its built-in software API.

All panel EWMH writes use Qt's native XCB connection on the GUI thread. A short-lived startup connection discovers the required atom IDs and compositor selection owner, then closes before any shell window is created. The panel is created, receives dock/strut/all-desktop/sticky/skip-taskbar/skip-pager properties, and is mapped in order on Qt's connection. The host does not read events from or disconnect Qt's connection.

The Xvfb integration test script is configured to launch the Rust WM, validate EWMH properties and workarea reservation, exercise the live IPC workspace action, verify popup grabs/Escape/outside-click behavior, check pooled popup XID reuse over repeated cycles, and start the same QML with Qt's software renderer. The script passes `bash -n`. The C++/QML build and Xvfb runtime have not yet been executed: this working environment has no Qt 6 development packages, and no GitHub check result is currently available for the prototype branch. No physical GT 740 / NVIDIA 470 validation has been performed.

Known limitations remain: atom discovery still uses a short-lived XCB connection; the dock-type hint uses a Qt XCB platform property that must be validated against supported Qt versions; the Qt native interface has no source/binary compatibility guarantee; and the prototype is single-monitor only. These must be resolved or explicitly accepted before the hardware gate. The final production UI architecture remains conditional on physical validation.
