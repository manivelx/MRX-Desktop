# MRX Desktop — 2026-12-17 continuation checkpoint

Repository: https://github.com/manivelx/MRX-Desktop  
Active branch: `claude/integration`  
Claude UI source: `claude/ui-foundation` (preserve; do not rewrite)  
Preserved optimization branch: `mrx/architecture-optimization` (preserve; do not blindly merge)

## Verified validation

- Code checkpoint: `2e4e7424325563fd7e53aba5398311c1e6e55603`.
- Full CI run #1581 / run ID `50122013244`: Rust and Arch Linux jobs both passed. It covered formatting, workspace tests, Clippy, debug/release builds, static and shell checks, IPC, Xvfb/Xephyr, compositor slide, Present and forced timer-fallback paths, Quickshell smoke and release packaging.
- Documentation checkpoint: `1d68670ea356c243927f9139bd7e7604f33d2ece`.
- Docs-only CI run #1585 / run ID `50123338119`: Rust and Arch Linux jobs both passed. The job step lists show all configured checks completed successfully.
- CI #1585 revalidated the current docs commit, but it is not a new code change beyond the code checkpoint above.

Links:
- [Code CI #1581](https://github.com/manivelx/MRX-Desktop/actions/runs/50122013244)
- [Docs CI #1585](https://github.com/manivelx/MRX-Desktop/actions/runs/50123338119)

## Completed implementation carried forward

1. Blur-cache invalidation policy helper and three unit tests: live entries outside damage remain cached; intersecting entries invalidate; entries with dead source pixmaps invalidate. Commit `9928a013133d04211c9f450bf160199bbc6df8c1`.
2. Workspace-slide completion frees superseded retained captures when an incoming mapped window has a fresh capture and no pending recapture. A focused policy test was added. Commit `4b134c975c2a74d685d354cd7940f46d15e9f37f`.
3. Rust formatting correction after CI caught it. Commit `2e4e7424325563fd7e53aba5398311c1e6e55603`.
4. Continuation, roadmap, feature-status and independent-audit documents were updated in subsequent documentation commits.

## Additional source review in this continuation

Reviewed the compositor's surface lifecycle, event handling, blur invalidation, Present completion and run-loop pacing.

- The compositor holds named pixmaps and XRender pictures in `Surface`; the explicit `free` path releases both.
- Unmap, destroy, remap, held ghost and retained-surface paths were inspected. The recent slide-completion cleanup addresses one superseded retained-capture case.
- Blur-cache expiry is conservative: a cache entry is invalidated when its source pixmap is no longer live or its sampled area intersects accumulated backdrop damage.
- `backdrop_dirty` is currently represented as one bounding `Area`, even though the paint damage tracker can retain multiple disjoint rectangles. This can conservatively invalidate blur entries in the gap between distant damage regions. This is an optimization opportunity, not a correctness defect established by testing; any change should preserve the own-glass-damage and shell-origin exclusions and include regression coverage.
- Matching Present completion serial clears `waiting_since`. On timeout, the run loop records a timeout and allows another paint. It does not automatically disable Present after repeated misses. The forced timer fallback CI starts with Present disabled; it does not simulate dropped completion events.
- Temporary XRender resources are explicitly freed on successful paths. Error-path cleanup relies on compositor connection teardown; injected X errors/resource-count tests remain absent.

These are source-review observations, not confirmed bugs. No new source-code change was made during this review segment.

## Remaining engineering work

Priority:
1. Add Xvfb/Xephyr integration tests for translucent windows with stationary content damage, move, resize, restack, unmap, remap and destroy.
2. Add server-side pixmap/picture resource accounting across repeated resize/close/slide/remap cycles.
3. Add a controlled delayed/dropped Present completion test; verify serial correctness, no permanent stall, bounded outstanding frames and no runaway CPU. Decide whether timeout-and-repaint is sufficient before changing fallback policy.
4. Exercise recapture, destroy and reparent races and long-running recovery.
5. Continue WM ICCCM/EWMH focus, withdrawal, dialog, override-redirect and multi-monitor edge-case coverage.
6. Integrate Claude's UI patches only when supplied, reviewing base commit and every changed file before applying to `claude/integration`.
7. Run physical CachyOS/X11 acceptance on GT 740 + NVIDIA 470: actual GLX renderer/acceleration, Present pacing, XRender fallback, CPU/GPU/memory, monitor hotplug and long-running stability. Virtual CI is not this evidence.
8. Finish disposable Arch/CachyOS install, upgrade, rollback and uninstall tests.

## New-chat continuation prompt

> Continue MRX Desktop from the live GitHub repository. First read `docs/PROJECT-CONTINUATION.md`, `docs/INDEPENDENT-AUDIT-HANDOFF.md`, `docs/COMPOSITOR-AUDIT-CHECKPOINT-2026-12-17.md`, `ROADMAP.md` and the architecture/validation docs. Verify live branch heads and latest CI before editing.
>
> Work on `claude/integration`. Preserve `claude/ui-foundation` and `mrx/architecture-optimization`; do not rewrite either or blindly merge the optimization branch. Do not modify my live desktop configuration, kernel, bootloader, NVIDIA driver, SDDM/Orbital, lock screen, Picom or BSPWM setup.
>
> Latest verified code checkpoint is `2e4e7424325563fd7e53aba5398311c1e6e55603`, full CI #1581 passed. Latest docs checkpoint is `1d68670ea356c243927f9139bd7e7604f33d2ece`, docs CI #1585 passed. Recheck live status rather than assuming these remain HEAD.
>
> Continue with translucent-window/XDamage integration tests, X resource leak accounting, and controlled missed-Present-completion stress. Treat the single bounding-area blur invalidation as a possible optimization only, not a confirmed bug. Do not change Present recovery policy without a reproduced failure and regression test. Make small test-backed commits, run full CI, inspect job steps, and update the continuation docs and roadmap with exact evidence.
>
> Do not claim physical GT 740/NVIDIA 470 hardware acceptance from virtual CI. Claude is independently implementing UI; when I provide patches, inspect and integrate them only after review on `claude/integration`. Work autonomously without frequent status interruptions.
