//! Opt-in frame statistics for the compositor (`MRX_COMPOSITOR_STATS=1`).
//!
//! Nothing here changes behaviour: with the variable unset every method returns at once and
//! nothing is allocated or logged. Counters are `Cell`s so `&self` methods can record too.
use std::{
    cell::{Cell, RefCell},
    time::{Duration, Instant},
};

const REPORT_EVERY: Duration = Duration::from_secs(2);
/// The statistics file is cut back to nothing once it passes this size.
const MAX_FILE: u64 = 256 * 1024;

/// Append one line to `$XDG_RUNTIME_DIR/mrx-compositor-stats.log`. That directory is a RAM
/// filesystem (tmpfs), so statistics never write to the SSD; without it nothing is written.
fn write_to_ram(line: &str) {
    use std::io::Write;
    let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR") else {
        return;
    };
    let path = std::path::Path::new(&dir).join("mrx-compositor-stats.log");
    if std::fs::metadata(&path).is_ok_and(|m| m.len() > MAX_FILE) {
        let _ = std::fs::remove_file(&path);
    }
    if let Ok(mut file) = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
    {
        let _ = writeln!(file, "{line}");
    }
}

#[derive(Default)]
pub struct Stats {
    on: bool,
    window_start: Cell<Option<Instant>>,
    last_present: Cell<Option<Instant>>,
    last_ust: Cell<u64>,
    last_msc: Cell<u64>,
    /// Gaps between presented frames (ms) in the current window.
    intervals: RefCell<Vec<f64>>,
    /// Differences between consecutive ust values (ms): jitter here means real vblank events.
    ust_steps: RefCell<Vec<f64>>,
    msc_jumps: Cell<u64>,
    paints: Cell<u64>,
    paint_cost_max: Cell<Duration>,
    paint_cost_total: Cell<Duration>,
    painted_pixels: Cell<u64>,
    windows_drawn: Cell<u64>,
    painted_rects: Cell<u64>,
    painted_bbox: Cell<u64>,
    timeouts: Cell<u64>,
    sync_replies_animating: Cell<u64>,
    sync_replies_idle: Cell<u64>,
    blur_hits: Cell<u64>,
    blur_misses: Cell<u64>,
    shell_repaints: Cell<u64>,
    windows_culled: Cell<u64>,
    /// Damage events per window: (count, total pixels). Shows which window keeps repainting.
    damage: RefCell<std::collections::HashMap<u32, (u64, u64)>>,
}

fn bump(cell: &Cell<u64>) {
    cell.set(cell.get() + 1);
}

fn percentile(sorted: &[f64], p: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let index = ((sorted.len() - 1) as f64 * p).round() as usize;
    sorted[index]
}

impl Stats {
    /// On when `MRX_COMPOSITOR_STATS` is set, or when the file `~/.config/mrx/compositor-stats`
    /// exists (so a normal login session can switch it on without environment changes).
    pub fn from_env() -> Self {
        let flag = std::env::var_os("XDG_CONFIG_HOME")
            .map(std::path::PathBuf::from)
            .or_else(|| {
                std::env::var_os("HOME").map(|h| std::path::PathBuf::from(h).join(".config"))
            })
            .is_some_and(|dir| dir.join("mrx/compositor-stats").exists());
        let var =
            std::env::var_os("MRX_COMPOSITOR_STATS").is_some_and(|v| v != "0" && !v.is_empty());
        Self {
            on: var || flag,
            ..Self::default()
        }
    }

    pub fn enabled(&self) -> bool {
        self.on
    }

    /// One paint: CPU time from the start of `paint()` to the flush, area, windows drawn.
    pub fn paint(&self, cost: Duration, pixels: i64, windows: usize, rects: usize, bbox: i64) {
        if !self.on {
            return;
        }
        bump(&self.paints);
        self.paint_cost_total
            .set(self.paint_cost_total.get() + cost);
        if cost > self.paint_cost_max.get() {
            self.paint_cost_max.set(cost);
        }
        self.painted_pixels
            .set(self.painted_pixels.get() + pixels.max(0) as u64);
        self.windows_drawn
            .set(self.windows_drawn.get() + windows as u64);
        self.painted_rects
            .set(self.painted_rects.get() + rects as u64);
        self.painted_bbox
            .set(self.painted_bbox.get() + bbox.max(0) as u64);
    }

    /// One `PresentCompleteNotify`: gap since the previous one, and the server's ust/msc.
    pub fn presented(&self, ust: u64, msc: u64) {
        if !self.on {
            return;
        }
        let now = Instant::now();
        // A gap this long is idle time between animations, not a stutter: leave it out.
        let idle = Duration::from_millis(250);
        if let Some(last) = self.last_present.get() {
            let gap = now.duration_since(last);
            if gap < idle {
                self.intervals.borrow_mut().push(gap.as_secs_f64() * 1000.0);
            }
        }
        self.last_present.set(Some(now));
        let (last_ust, last_msc) = (self.last_ust.get(), self.last_msc.get());
        let step = ust.saturating_sub(last_ust);
        if last_ust != 0 && step < idle.as_micros() as u64 {
            self.ust_steps.borrow_mut().push(step as f64 / 1000.0);
            if msc.saturating_sub(last_msc) > 1 {
                bump(&self.msc_jumps);
            }
        }
        self.last_ust.set(ust);
        self.last_msc.set(msc);
    }

    /// A frame was painted because the 34 ms wait for `PresentCompleteNotify` ran out.
    pub fn timeout(&self) {
        if self.on {
            bump(&self.timeouts);
        }
    }

    /// A synchronous X reply was waited for.
    pub fn sync_reply(&self, animating: bool) {
        if !self.on {
            return;
        }
        bump(if animating {
            &self.sync_replies_animating
        } else {
            &self.sync_replies_idle
        });
    }

    pub fn blur(&self, hit: bool) {
        if self.on {
            bump(if hit {
                &self.blur_hits
            } else {
                &self.blur_misses
            });
        }
    }

    /// One timestamped line for something that happened (a window resized, a held picture let
    /// go). The time is milliseconds of the wall clock modulo 1,000,000, enough to order
    /// events against the frame lines. Only written while statistics are on (RAM only).
    pub fn event(&self, what: &str) {
        if !self.on {
            return;
        }
        let ms = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_millis() % 1_000_000);
        write_to_ram(&format!("EVENT t={ms} {what}"));
    }

    /// A window reported that it changed `width` x `height` pixels.
    pub fn damage(&self, window: u32, width: u16, height: u16) {
        if !self.on {
            return;
        }
        let mut map = self.damage.borrow_mut();
        let entry = map.entry(window).or_default();
        entry.0 += 1;
        entry.1 += u64::from(width) * u64::from(height);
    }

    /// Windows left out of one paint because an opaque window above them hid the repainted area.
    pub fn culled(&self, windows: u64) {
        if self.on {
            self.windows_culled.set(self.windows_culled.get() + windows);
        }
    }

    /// A repaint was queued by damage from one of the shell's own windows.
    pub fn shell_repaint(&self) {
        if self.on {
            bump(&self.shell_repaints);
        }
    }

    /// Log one summary line every two seconds while there was activity.
    pub fn report_if_due(&self) {
        if !self.on {
            return;
        }
        let now = Instant::now();
        let start = match self.window_start.get() {
            Some(start) => start,
            None => {
                self.window_start.set(Some(now));
                return;
            }
        };
        if now.duration_since(start) < REPORT_EVERY {
            return;
        }
        self.window_start.set(Some(now));
        let mut intervals = std::mem::take(&mut *self.intervals.borrow_mut());
        let mut steps = std::mem::take(&mut *self.ust_steps.borrow_mut());
        let paints = self.paints.take();
        if paints == 0 && intervals.is_empty() {
            return;
        }
        intervals.sort_by(f64::total_cmp);
        steps.sort_by(f64::total_cmp);
        let total = self.paint_cost_total.take();
        let max = self.paint_cost_max.take();
        let pixels = self.painted_pixels.take();
        let windows = self.windows_drawn.take();
        let rects = self.painted_rects.take();
        let bbox = self.painted_bbox.take();
        let mut top: Vec<(u32, (u64, u64))> = self.damage.take().into_iter().collect();
        top.sort_by_key(|(_, (count, _))| std::cmp::Reverse(*count));
        let top = top
            .iter()
            .take(3)
            .map(|(id, (count, px))| format!("0x{id:x}:{count}x{}px", px / (*count).max(1)))
            .collect::<Vec<_>>()
            .join(",");
        let long_gaps = intervals.iter().filter(|gap| **gap > 50.0).count();
        let line = format!(
            "frames={} p50_ms={:.1} p95_ms={:.1} p99_ms={:.1} gaps_over_50ms={} ust_step_min_ms={:.2} \
             ust_step_max_ms={:.2} msc_jumps={} paints={paints} paint_avg_ms={:.2} paint_max_ms={:.2} \
             avg_pixels={} avg_bbox_pixels={} avg_rects={:.1} avg_windows={} present_timeouts={} sync_replies_animating={} \
             sync_replies_idle={} blur_hits={} blur_misses={} shell_repaints={} windows_culled={} damage_top={top}",
            intervals.len(),
            percentile(&intervals, 0.50),
            percentile(&intervals, 0.95),
            percentile(&intervals, 0.99),
            long_gaps,
            steps.first().copied().unwrap_or(0.0),
            steps.last().copied().unwrap_or(0.0),
            self.msc_jumps.take(),
            total.as_secs_f64() * 1000.0 / paints.max(1) as f64,
            max.as_secs_f64() * 1000.0,
            pixels / paints.max(1),
            bbox / paints.max(1),
            rects as f64 / paints.max(1) as f64,
            windows / paints.max(1),
            self.timeouts.take(),
            self.sync_replies_animating.take(),
            self.sync_replies_idle.take(),
            self.blur_hits.take(),
            self.blur_misses.take(),
            self.shell_repaints.take(),
            self.windows_culled.take(),
        );
        write_to_ram(&line);
    }
}
