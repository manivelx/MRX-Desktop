//! Pure window-layout calculations shared by the X11 window manager and tests.
//! Coordinates are root-window coordinates; dimensions are always non-zero.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LayoutKind {
    /// Every new window halves the space of the last one, alternating across and down.
    Dwindle,
    MasterStack,
    Columns,
    Monocle,
}

impl LayoutKind {
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "dwindle" => Some(Self::Dwindle),
            "master-stack" => Some(Self::MasterStack),
            "columns" => Some(Self::Columns),
            "monocle" => Some(Self::Monocle),
            _ => None,
        }
    }
}

/// Compute deterministic client rectangles inside a monitor work area.
/// Floating and fullscreen windows must be filtered by the caller.
pub fn arrange(
    area: Rect,
    count: usize,
    layout: LayoutKind,
    master_ratio: f32,
    gap: u32,
) -> Vec<Rect> {
    if count == 0 || area.width == 0 || area.height == 0 {
        return Vec::new();
    }

    let g = gap
        .min(area.width.saturating_sub(1) / 2)
        .min(area.height.saturating_sub(1) / 2);
    let inner_x = area.x.saturating_add(g as i32);
    let inner_y = area.y.saturating_add(g as i32);
    let inner_w = area.width.saturating_sub(g.saturating_mul(2)).max(1);
    let inner_h = area.height.saturating_sub(g.saturating_mul(2)).max(1);

    if layout == LayoutKind::Monocle || count == 1 {
        return vec![
            Rect {
                x: inner_x,
                y: inner_y,
                width: inner_w,
                height: inner_h
            };
            count
        ];
    }

    match layout {
        LayoutKind::Dwindle if count >= 4 => {
            // Four or more windows: split the area as a balanced binary tree so every window
            // gets the same share, instead of the last ones shrinking to slivers.
            let mut out = Vec::with_capacity(count);
            balanced_split(
                Rect {
                    x: inner_x,
                    y: inner_y,
                    width: inner_w,
                    height: inner_h,
                },
                count,
                g,
                &mut out,
            );
            out
        }
        LayoutKind::Dwindle => {
            let mut out: Vec<Rect> = Vec::with_capacity(count);
            let mut rest = Rect {
                x: inner_x,
                y: inner_y,
                width: inner_w,
                height: inner_h,
            };
            for i in 0..count {
                if i == count - 1 {
                    out.push(rest);
                    break;
                }
                if i % 2 == 0 && rest.width > g + 1 {
                    // Split across: this window takes the left half.
                    // Only the first split follows the ratio (Super + right-drag resizes it).
                    let share = if i == 0 && master_ratio.is_finite() {
                        master_ratio.clamp(0.2, 0.8)
                    } else {
                        0.5
                    };
                    let w = (((rest.width - g) as f32 * share) as u32).max(1);
                    out.push(Rect { width: w, ..rest });
                    rest = Rect {
                        x: rest.x + (w + g) as i32,
                        width: rest.width.saturating_sub(w + g).max(1),
                        ..rest
                    };
                } else if rest.height > g + 1 {
                    // Split down: this window takes the top half.
                    let h = ((rest.height - g) / 2).max(1);
                    out.push(Rect { height: h, ..rest });
                    rest = Rect {
                        y: rest.y + (h + g) as i32,
                        height: rest.height.saturating_sub(h + g).max(1),
                        ..rest
                    };
                } else {
                    out.push(rest);
                }
            }
            out
        }
        LayoutKind::MasterStack => {
            let ratio = if master_ratio.is_finite() {
                master_ratio.clamp(0.2, 0.8)
            } else {
                0.58
            };
            let column_gap = g.min(inner_w.saturating_sub(1));
            let usable = inner_w.saturating_sub(column_gap).max(1);
            let master_w = ((usable as f32) * ratio).round() as u32;
            let master_w = master_w.clamp(1, usable.saturating_sub(1).max(1));
            let stack_w = usable.saturating_sub(master_w).max(1);
            let mut out = Vec::with_capacity(count);
            out.push(Rect {
                x: inner_x,
                y: inner_y,
                width: master_w,
                height: inner_h,
            });
            let n = (count - 1) as u32;
            let total_gaps = g.saturating_mul(n.saturating_sub(1));
            let cell_h = inner_h
                .saturating_sub(total_gaps)
                .checked_div(n)
                .unwrap_or(1)
                .max(1);
            for i in 0..n {
                let y = inner_y.saturating_add((i.saturating_mul(cell_h.saturating_add(g))) as i32);
                let height = if i == n - 1 {
                    (inner_y as i64 + inner_h as i64 - y as i64).max(1) as u32
                } else {
                    cell_h
                };
                out.push(Rect {
                    x: inner_x.saturating_add((master_w + column_gap) as i32),
                    y,
                    width: stack_w,
                    height,
                });
            }
            out
        }
        LayoutKind::Columns => {
            let n = count as u32;
            let total_gaps = g.saturating_mul(n.saturating_sub(1));
            let cell_w = inner_w
                .saturating_sub(total_gaps)
                .checked_div(n)
                .unwrap_or(1)
                .max(1);
            (0..n)
                .map(|i| {
                    let x =
                        inner_x.saturating_add((i.saturating_mul(cell_w.saturating_add(g))) as i32);
                    let width = if i == n - 1 {
                        (inner_x as i64 + inner_w as i64 - x as i64).max(1) as u32
                    } else {
                        cell_w
                    };
                    Rect {
                        x,
                        y: inner_y,
                        width,
                        height: inner_h,
                    }
                })
                .collect()
        }
        LayoutKind::Monocle => unreachable!(),
    }
}

/// Split `area` into `n` equal-share rectangles, always cutting across the longer side.
/// The first ceil(n/2) windows take the first part, in order.
fn balanced_split(area: Rect, n: usize, gap: u32, out: &mut Vec<Rect>) {
    if n <= 1 {
        out.push(area);
        return;
    }
    let first = n.div_ceil(2);
    if area.width >= area.height {
        let usable = area.width.saturating_sub(gap).max(2);
        let w = ((usable as u64 * first as u64 / n as u64) as u32).clamp(1, usable - 1);
        balanced_split(Rect { width: w, ..area }, first, gap, out);
        balanced_split(
            Rect {
                x: area.x + (w + gap) as i32,
                width: usable - w,
                ..area
            },
            n - first,
            gap,
            out,
        );
    } else {
        let usable = area.height.saturating_sub(gap).max(2);
        let h = ((usable as u64 * first as u64 / n as u64) as u32).clamp(1, usable - 1);
        balanced_split(Rect { height: h, ..area }, first, gap, out);
        balanced_split(
            Rect {
                y: area.y + (h + gap) as i32,
                height: usable - h,
                ..area
            },
            n - first,
            gap,
            out,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn area() -> Rect {
        Rect {
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
        }
    }

    #[test]
    fn dwindle_halves_the_remaining_space_each_time() {
        let two = arrange(area(), 2, LayoutKind::Dwindle, 0.5, 0);
        assert_eq!(two[0].width, 960);
        assert_eq!(two[1].width, 960);
        let three = arrange(area(), 3, LayoutKind::Dwindle, 0.5, 0);
        assert_eq!((three[1].height, three[2].height), (540, 540));
        assert_eq!(three[1].width, three[2].width);
        // Nothing overlaps and everything stays inside the area.
        let many = arrange(area(), 7, LayoutKind::Dwindle, 0.5, 8);
        for (i, a) in many.iter().enumerate() {
            assert!(
                a.x >= 0
                    && a.y >= 0
                    && a.x as u32 + a.width <= 1920
                    && a.y as u32 + a.height <= 1080
            );
            for b in many.iter().skip(i + 1) {
                let apart = a.x as i64 + a.width as i64 <= b.x as i64
                    || b.x as i64 + b.width as i64 <= a.x as i64
                    || a.y as i64 + a.height as i64 <= b.y as i64
                    || b.y as i64 + b.height as i64 <= a.y as i64;
                assert!(apart, "{a:?} overlaps {b:?}");
            }
        }
    }

    #[test]
    fn dwindle_with_many_windows_gives_equal_areas() {
        let four = arrange(area(), 4, LayoutKind::Dwindle, 0.5, 0);
        assert!(four.iter().all(|r| r.width == 960 && r.height == 540));
        let eight = arrange(area(), 8, LayoutKind::Dwindle, 0.5, 0);
        let min = eight.iter().map(|r| r.width * r.height).min().unwrap();
        let max = eight.iter().map(|r| r.width * r.height).max().unwrap();
        assert!(max - min < max / 10, "{eight:?}");
        let nine = arrange(area(), 9, LayoutKind::Dwindle, 0.5, 8);
        assert_eq!(nine.len(), 9);
    }

    #[test]
    fn empty_workspace_has_no_rectangles() {
        assert!(arrange(area(), 0, LayoutKind::MasterStack, 0.58, 8).is_empty());
    }

    #[test]
    fn monocle_gives_every_client_same_inset_area() {
        let rects = arrange(area(), 3, LayoutKind::Monocle, 0.58, 10);
        assert_eq!(rects.len(), 3);
        assert!(rects.iter().all(|r| *r
            == Rect {
                x: 10,
                y: 10,
                width: 1900,
                height: 1060
            }));
    }

    #[test]
    fn master_stack_fills_reasonable_non_overlapping_columns() {
        let rects = arrange(area(), 3, LayoutKind::MasterStack, 0.6, 8);
        assert_eq!(rects.len(), 3);
        assert!(rects.iter().all(|r| r.width > 0 && r.height > 0));
        assert_eq!(rects[0].x, 8);
        assert!(rects[1].x > rects[0].x);
        assert!(rects[2].y > rects[1].y);
    }

    #[test]
    fn columns_distribute_clients_across_width() {
        let rects = arrange(area(), 4, LayoutKind::Columns, 0.58, 8);
        assert_eq!(rects.len(), 4);
        assert!(rects.windows(2).all(|w| w[1].x > w[0].x));
        assert!(rects.iter().all(|r| r.height == 1064));
    }

    #[test]
    fn pathological_inputs_never_create_zero_dimensions() {
        let tiny = Rect {
            x: -10,
            y: -10,
            width: 1,
            height: 1,
        };
        let rects = arrange(tiny, 8, LayoutKind::MasterStack, f32::NAN, u32::MAX);
        assert!(rects.iter().all(|r| r.width >= 1 && r.height >= 1));
    }
}
