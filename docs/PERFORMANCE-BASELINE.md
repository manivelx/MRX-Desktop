# MRX performance baseline procedure

This procedure collects comparable live-session measurements for the MRX X11 desktop. It does not change settings, restart services or write to system configuration.

The evidence collector stages per-second samples under `$XDG_RUNTIME_DIR` (normally tmpfs) and copies the completed bundle to Downloads once at the end, avoiding repeated SSD appends during capture.

## Scope and rules

- Run from the root of the exact MRX source checkout that corresponds to the installed binaries. The collector records the Git commit/branch/worktree state when it can detect the checkout.
- Record the running `mrx-wm` executable path and SHA-256, plus available `mrx-wm`, `mrxctl` and `qs` executable hashes.
- Use the same build, kernel, NVIDIA driver, monitor topology, display resolution, compositor settings and running applications for idle and active captures.
- Do not compare measurements from different machines or display topologies as if they were a before/after result.
- Xvfb, Xephyr and software-renderer captures are virtual test evidence, not physical GPU performance.
- Review and redact private details in `system-report.txt` before sharing evidence. Do not commit raw telemetry or user-specific process information to the repository.

## Capture commands

From the repository root, run a two-minute idle capture while leaving the desktop untouched:

```bash
bash scripts/collect-mrx-core-evidence.sh --duration 120 --label idle
```

Then run a two-minute active capture using a repeatable workload:

```bash
bash scripts/collect-mrx-core-evidence.sh --duration 120 --label active
```

During the active sample, use the same sequence each time: switch workspaces repeatedly, move and resize a few windows, open/close the MRX panels, and generate a small number of notifications. Avoid launching heavy downloads or unrelated compilation jobs during the capture.

The script writes one timestamped directory under `~/Downloads` (or the fallback `~/Downloads` path if `xdg-user-dir` is unavailable), containing:

- `system-report.txt`: OS/kernel, CPU, GPU/driver, GLX renderer, monitor topology, compositor ownership, source revision, executable paths/hashes, IPC health and recent logs.
- `process-performance.csv`: per-process CPU deltas, RSS, PSS and private-dirty memory.
- `gpu-performance.csv`: optional NVIDIA utilization, memory and power samples.
- `README.txt`: capture metadata and file descriptions.

## IPC subscriber comparison

The normal desktop shell may already hold an IPC subscription. Record the active subscription count from `mrxctl health` before and after each capture. If comparing subscriber counts, use a controlled session and record the exact number of additional `mrxctl subscribe` clients; do not close or disrupt the normal desktop shell merely to produce a zero-subscriber result.

For each capture, retain snapshot build/serialization counts, serialization bytes/time, signal generation and idle wait timeout counts from the health report. Event-driven publication should not rebuild/serialize snapshots merely because the 100 ms peer-disconnect probe elapsed.

## Compositor statistics

Compositor frame statistics are opt-in. If they are already enabled for the session, the collector copies the RAM-backed `$XDG_RUNTIME_DIR/mrx-compositor-stats.log` data into the system report. Enabling them requires setting `MRX_COMPOSITOR_STATS=1` before WM startup (or using the existing user config marker); do not restart or reconfigure a working desktop session solely for a baseline without planning that change.

When present, compare frame-time p50/p95/p99, paint cost, damaged pixels/rectangles, Present timeouts, blur cache hits/misses and sync replies. The stats file is held under the runtime directory (normally tmpfs) and is bounded.

## Reporting

For each pair, record:

- Exact source commit and whether the worktree was clean.
- Running binary hashes, kernel, driver, GLX renderer and monitor topology.
- Idle and active duration/workload and active IPC subscriber count.
- Average/peak CPU per MRX process; RSS/PSS/private-dirty memory.
- IPC snapshot build/serialization deltas and idle wait timeouts.
- Compositor frame-time/damage metrics when available.

Do not claim an optimization improved performance until the same workload has been measured on the same machine before and after the change. Keep physical CachyOS + GT 740/NVIDIA 470xx acceptance separate from virtual CI results.
