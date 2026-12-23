# MRX resource map

What runs, how often, and what wakes it. Rule: nothing writes to the SSD on a timer; anything
periodic is either gated on being visible or is a slow safety net behind an event.

## Window manager (`mrx-wm`), idle: about 2 wakeups/s, no measurable CPU

| Item | Kind | Cost |
|---|---|---|
| X events, IPC actions, drags | event | wake at once |
| Main-loop tick (shortcut file 1 s, locker, reaping) | passive, 1 s | a few syscalls |
| Monitor safety net (RandR events are the real trigger) | passive, 2 s | one X round trip |
| Snapshot subscription idle check | passive, 500 ms | only while a shell is subscribed |
| Compositor | event + frame timer only while something animates | sleeps otherwise |

Guarded by `tests/wm-idle-wakeups-xvfb.sh` and `tests/wm-compositor-idle-cpu-xvfb.sh`.

## Shell (`prototype/qtquick`)

| Item | Kind | Interval / trigger |
|---|---|---|
| Bar clock | active | 1 s |
| Bluetooth and Wi-Fi link state | event (D-Bus) + safety net | on signal, 30 s |
| System numbers over IPC | active | 5 s while connected |
| Clipboard owner check | active, in process | 1.5 s (history lives in RAM, written once at logout) |
| Media players check | active, D-Bus | 2 s (signals do most of the work) |
| GPU/disk metrics | gated | 4 s, only when the bar shows them |
| Control centre, rail, process table, stat cards, seek band | gated | only while visible |
| Notification ages | gated | 30 s while the panel is visible |
| Glyph, radar and desktop-widget animations | gated | only while visible, and off when animations are off |
| Perf log | opt-in | `MRX_SHELL_PERF` |

## Animations

Every QML animation duration follows `DsTheme.animate`. Shared speeds: `motionFast` 90 ms,
`motionMedium` 160 ms, `motionSlow` 240 ms. The popup glide is driven by the compositor
(`nativeSlide_`), never twice.
