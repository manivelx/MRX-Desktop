# MRX Desktop — Independent Audit Handoff

Date: 2026-12-17
Repository: https://github.com/manivelx/MRX-Desktop
Audit target: `claude/integration` (read-only baseline; current handoff tip `624963b264d98d2ba464ed7782d3dfaae54b814d`)

## Verified repository state

- Live compare: `claude/integration` is ahead of with no missing commits from `claude/ui-foundation`. Do not rewrite or force-push either branch.
- Keep `mrx/architecture-optimization` preserved; do not blindly merge its history.
- Latest substantive code checkpoint recorded: `148abaa4ba8d3c5a92ba31efbf7ad08b94889e02`.
- Later documentation-only checkpoint: `1067433d7faaee6720c6d566066d3f9a028e83eb`.
- GitHub Actions run #1565 / run ID `50118121764` passed both `rust` and `archlinux` jobs on `1067433`: https://github.com/manivelx/MRX-Desktop/actions/runs/50118121764
- The CI included formatting, workspace tests, Clippy with warnings denied, debug/release builds, static checks, shell tests, installer/update/session checks, Xvfb/Xephyr, compositor tests, forced no-Present timer path, Quickshell smoke and release packaging.
- This is automated/virtual-X evidence. It is not physical CachyOS, GT 740 or NVIDIA 470 acceptance.

## Source review already performed (not a full audit)

Reviewed `crates/mrx-wm/src/compositor.rs` around renderer initialization, window tracking/capture, map/unmap/destroy, blur cache invalidation, effect cache eviction, Present completion and the run loop. Follow-up commit `9928a013133d04211c9f450bf160199bbc6df8c1` extracted the blur-cache invalidation selector and added three policy unit tests. Commit `4b134c975c2a74d685d354cd7940f46d15e9f37f` releases superseded retained surfaces after workspace-slide completion when a fresh replacement capture exists; commit `2e4e7424325563fd7e53aba5398311c1e6e55603` contains the rustfmt correction. Full CI #1581 / run ID `50122013244` passed both Rust and Arch Linux jobs: https://github.com/manivelx/MRX-Desktop/actions/runs/50122013244.

Observed implementation facts:

1. The integrated `mrx-wm` renderer is the production compositor; it owns its own X connection and the compositor selection. Connection teardown is intended to release server-owned redirection/overlay resources.
2. `Surface` owns a named pixmap and XRender picture. `free()` releases both. The lifecycle paths use it for replaced captures, held ghosts, retained surfaces and forgotten windows. A new completion path frees superseded retained captures for incoming windows after a fresh capture is available; X server resource-count stress is still absent.
3. Blur cache entries are keyed by source pixmap and store their covered area. `expire_blur_cache()` removes entries whose source pixmap is no longer live or whose area intersects accumulated backdrop damage. This needs targeted translucent-window damage/move/resize/unmap/remap tests.
4. Rounded-shape and shadow caches use soft eviction that preserves live scene keys. The current tests exercise the pure key-selection policy, not X server resource counts or repeated real cache churn.
5. Present completion clears `waiting_since` only when the completion serial matches the latest submitted serial. After `PRESENT_TIMEOUT`, the run loop records a timeout and permits another paint. The current code does not switch `self.present` off after a missed completion; the forced timer-fallback CI path instead disables Present at startup with `MRX_COMPOSITOR_NO_PRESENT=1`. Determine whether timeout recovery is sufficient or whether a bounded consecutive-timeout fallback is required. Do not change this without a reproduced failure and regression test.
6. Temporary XRender resources are manually freed on successful paths. Error paths generally terminate the compositor thread and drop its X connection, which should release server-side resources; verify this assumption under injected X errors rather than assuming a persistent leak.

These are code-reading observations, not confirmed defects. The new pure unit tests validate cache-selection policy, not X11/XDamage integration or server-side resource counts. Do not turn them into bug claims without reproduction or a failing test.

## Independent audit checklist

### A. Compositor correctness and resources

- [ ] Exercise translucent windows with repeated content damage while stationary; verify blur remains stable and does not self-invalidate.
- [ ] Move, resize, restack, unmap, remap and destroy translucent windows; verify blur cache invalidates only affected backdrops and no stale image appears.
- [ ] Exercise many distinct window sizes and repeated resize cycles; track X pixmap/picture/resource counts before and after cleanup.
- [ ] Exercise close ghosts, held unmap surfaces, remap during hold, destroy during hold and workspace-slide interruption.
- [ ] Inject or simulate X request failures where practical; verify resource cleanup and WM survival.
- [ ] Delay/drop Present completion events in a controlled test. Verify no permanent stall, unbounded outstanding frames, incorrect serial handling or runaway CPU. Explicitly distinguish the current timeout-and-repaint behaviour from automatic timer-mode fallback.
- [ ] Validate resize/destroy/reparent races and long-running recovery.

### B. WM and IPC

- [ ] Verify full ICCCM/EWMH state restoration across WM replacement and minimize/withdraw/destroy transitions.
- [ ] Verify transient/modal focus chains, nested dialogs, hidden parents and focus-stealing prevention.
- [ ] Verify override-redirect stacking and dock/fullscreen/ABOVE/BELOW ordering.
- [ ] Verify monitor removal/reconnect migration, workarea updates and focused-monitor fallback.
- [ ] Stress concurrent IPC subscribers, slow readers, disconnects, notification expiry and shutdown cleanup.
- [ ] Check settings persistence/undo/profile import-export across restart and malformed input.

### C. Shell/UI integration

- [ ] Compare the live UI source branch and integration branch without merging or overwriting either.
- [ ] Audit every imported QML service/control for compositor-specific APIs, shell commands and unsupported actions.
- [ ] Verify supported actions route through MRX IPC and unsupported controls visibly explain their state.
- [ ] Test complete session startup, popup grabs, input regions, wallpaper, recording, monitor routing and accessibility.
- [ ] Re-run full CI after UI patches are integrated by the repository owner.

### D. Release/hardware gates

- [ ] Disposable Arch/CachyOS VM install, upgrade, rollback and uninstall.
- [ ] Confirm coexistence/recovery with the user's existing BSPWM, SDDM/Orbital and lock-screen setup; do not modify the user's live machine.
- [ ] Physical GT 740 / NVIDIA 470 validation: GLX renderer, acceleration, Present pacing, XRender fallback, CPU/GPU/memory, multi-monitor hotplug and long-running stability.

## Reporting rules

Classify findings as CRITICAL, HIGH, MEDIUM, LOW or VERIFIED. Every defect must include file/function, evidence or reproduction, impact, test coverage and a proposed fix. Separate implementation from validation. Do not mark a physical hardware gate complete from CI. Do not modify branches during the initial audit; report first.

## Recommended next engineering action

The highest-value code-side gap is dedicated compositor lifecycle/resource stress with translucent windows and a controlled missed-Present-completion test. Add tests before changing recovery policy. The user's physical GPU and full session acceptance remain separate gates.
