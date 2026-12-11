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

/// A binary space partition of one workspace, as in Hyprland's dwindle: every window is a
/// leaf, a new window halves the tile of the window that had focus (across the longer side),
/// closing a window gives its space to its sibling, and each split keeps its own ratio so a
/// drag resizes just that edge.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Bsp {
    root: Option<BspNode>,
}

#[derive(Debug, Clone, PartialEq)]
enum BspNode {
    Leaf(u32),
    Split {
        /// Children sit side by side (a left, b right) when true, else a above b.
        side_by_side: bool,
        ratio: f32,
        a: Box<BspNode>,
        b: Box<BspNode>,
    },
}

fn split_rects(rect: Rect, side_by_side: bool, ratio: f32, gap: u32) -> (Rect, Rect) {
    if side_by_side {
        let usable = rect.width.saturating_sub(gap).max(2);
        let wa = ((usable as f32 * ratio) as u32).clamp(1, usable - 1);
        (
            Rect { width: wa, ..rect },
            Rect {
                x: rect.x + (wa + gap) as i32,
                width: usable - wa,
                ..rect
            },
        )
    } else {
        let usable = rect.height.saturating_sub(gap).max(2);
        let ha = ((usable as f32 * ratio) as u32).clamp(1, usable - 1);
        (
            Rect { height: ha, ..rect },
            Rect {
                y: rect.y + (ha + gap) as i32,
                height: usable - ha,
                ..rect
            },
        )
    }
}

impl BspNode {
    fn contains(&self, id: u32) -> bool {
        match self {
            Self::Leaf(w) => *w == id,
            Self::Split { a, b, .. } => a.contains(id) || b.contains(id),
        }
    }
    fn collect(&self, out: &mut Vec<u32>) {
        match self {
            Self::Leaf(w) => out.push(*w),
            Self::Split { a, b, .. } => {
                a.collect(out);
                b.collect(out);
            }
        }
    }
    fn place(&self, rect: Rect, gap: u32, out: &mut Vec<(u32, Rect)>) {
        match self {
            Self::Leaf(w) => out.push((*w, rect)),
            Self::Split {
                side_by_side,
                ratio,
                a,
                b,
            } => {
                let (ra, rb) = split_rects(rect, *side_by_side, *ratio, gap);
                a.place(ra, gap, out);
                b.place(rb, gap, out);
            }
        }
    }
    /// Remove a leaf; its sibling takes the parent's place. Returns true when found.
    fn remove(&mut self, id: u32) -> bool {
        let Self::Split { a, b, .. } = self else {
            return false;
        };
        if matches!(**a, Self::Leaf(w) if w == id) {
            *self = (**b).clone();
            return true;
        }
        if matches!(**b, Self::Leaf(w) if w == id) {
            *self = (**a).clone();
            return true;
        }
        a.remove(id) || b.remove(id)
    }
    /// Replace a leaf with a split holding the old window and the new one.
    fn insert_at(&mut self, target: u32, new: u32, rect: Rect, gap: u32) -> bool {
        match self {
            Self::Leaf(w) if *w == target => {
                *self = Self::Split {
                    side_by_side: rect.width >= rect.height,
                    ratio: 0.5,
                    a: Box::new(Self::Leaf(target)),
                    b: Box::new(Self::Leaf(new)),
                };
                true
            }
            Self::Leaf(_) => false,
            Self::Split {
                side_by_side,
                ratio,
                a,
                b,
            } => {
                let (ra, rb) = split_rects(rect, *side_by_side, *ratio, gap);
                a.insert_at(target, new, ra, gap) || b.insert_at(target, new, rb, gap)
            }
        }
    }
    fn swap_ids(&mut self, x: u32, y: u32) {
        match self {
            Self::Leaf(w) => {
                if *w == x {
                    *w = y;
                } else if *w == y {
                    *w = x;
                }
            }
            Self::Split { a, b, .. } => {
                a.swap_ids(x, y);
                b.swap_ids(x, y);
            }
        }
    }
    /// Move the boundary nearest the window on one axis by `delta` pixels.
    fn resize(
        &mut self,
        rect: Rect,
        gap: u32,
        id: u32,
        along_x: bool,
        far: bool,
        delta: i32,
    ) -> bool {
        let Self::Split {
            side_by_side,
            ratio,
            a,
            b,
        } = self
        else {
            return false;
        };
        let (ra, rb) = split_rects(rect, *side_by_side, *ratio, gap);
        let in_a = a.contains(id);
        let done = if in_a {
            a.resize(ra, gap, id, along_x, far, delta)
        } else {
            b.resize(rb, gap, id, along_x, far, delta)
        };
        if done {
            return true;
        }
        // The window's right/bottom edge is this boundary when it is in the first child;
        // its left/top edge when it is in the second.
        if *side_by_side == along_x && (far == in_a) {
            let total = if along_x { rect.width } else { rect.height }
                .saturating_sub(gap)
                .max(1);
            *ratio = (*ratio + delta as f32 / total as f32).clamp(0.1, 0.9);
            return true;
        }
        false
    }
}

impl Bsp {
    pub fn is_empty(&self) -> bool {
        self.root.is_none()
    }

    pub fn ids(&self) -> Vec<u32> {
        let mut out = Vec::new();
        if let Some(root) = &self.root {
            root.collect(&mut out);
        }
        out
    }

    pub fn rects(&self, area: Rect, gap: u32) -> Vec<(u32, Rect)> {
        let mut out = Vec::new();
        if let Some(root) = &self.root {
            root.place(area, gap, &mut out);
        }
        out
    }

    /// Bring the tree in line with the windows that are tiled now: drop the ones that are gone,
    /// and put each new one next to `hint` (the window that had focus), else after the last tile.
    /// `area` is the already-inset tiling area.
    pub fn sync(&mut self, ids: &[u32], mut hint: Option<u32>, area: Rect, gap: u32) {
        for gone in self.ids().into_iter().filter(|id| !ids.contains(id)) {
            if matches!(&self.root, Some(BspNode::Leaf(w)) if *w == gone) {
                self.root = None;
            } else if let Some(root) = &mut self.root {
                root.remove(gone);
            }
        }
        for &id in ids {
            if self.root.as_ref().is_some_and(|r| r.contains(id)) {
                continue;
            }
            match &mut self.root {
                None => self.root = Some(BspNode::Leaf(id)),
                Some(root) => {
                    let target = hint
                        .filter(|h| root.contains(*h))
                        .or_else(|| {
                            let mut all = Vec::new();
                            root.collect(&mut all);
                            all.last().copied()
                        })
                        .unwrap_or(id);
                    root.insert_at(target, id, area, gap);
                }
            }
            hint = Some(id);
        }
    }

    pub fn swap(&mut self, x: u32, y: u32) {
        if let Some(root) = &mut self.root {
            root.swap_ids(x, y);
        }
    }

    pub fn contains(&self, id: u32) -> bool {
        self.root.as_ref().is_some_and(|r| r.contains(id))
    }

    /// Drag-resize a window: `left`/`top` say which edges the grab is nearest, `dx`/`dy`
    /// are the pointer travel in pixels since the drag began (apply to a copy taken then).
    pub fn resize(
        &mut self,
        id: u32,
        area: Rect,
        gap: u32,
        left: bool,
        top: bool,
        dx: i32,
        dy: i32,
    ) {
        if let Some(root) = &mut self.root {
            if dx != 0 {
                root.resize(area, gap, id, true, !left, dx);
            }
            if dy != 0 {
                root.resize(area, gap, id, false, !top, dy);
            }
        }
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
    fn bsp_new_window_halves_the_focused_tile() {
        let mut t = Bsp::default();
        t.sync(&[1], None, area(), 0);
        t.sync(&[1, 2], Some(1), area(), 0);
        let r = t.rects(area(), 0);
        assert_eq!(r[0].1.width, 960);
        assert_eq!(r[1].1.width, 960);
        // Focus was on window 1: it is the one halved, across its longer (tall) side.
        t.sync(&[1, 2, 3], Some(1), area(), 0);
        let r: std::collections::HashMap<u32, Rect> = t.rects(area(), 0).into_iter().collect();
        assert_eq!((r[&1].width, r[&1].height), (960, 540));
        assert_eq!((r[&3].width, r[&3].height), (960, 540));
        assert_eq!((r[&2].width, r[&2].height), (960, 1080));
    }

    #[test]
    fn bsp_close_gives_space_to_the_sibling() {
        let mut t = Bsp::default();
        t.sync(&[1, 2, 3], None, area(), 0);
        t.sync(&[1, 3], None, area(), 0);
        let total: u32 = t
            .rects(area(), 0)
            .iter()
            .map(|(_, r)| r.width * r.height)
            .sum();
        assert_eq!(total, 1920 * 1080);
        t.sync(&[3], None, area(), 0);
        assert_eq!(t.rects(area(), 0)[0].1.width, 1920);
    }

    #[test]
    fn bsp_resize_moves_only_the_nearest_boundary() {
        let mut t = Bsp::default();
        t.sync(&[1, 2, 3], Some(2), area(), 0);
        let before = t.clone();
        // Drag window 1's right edge 192 px to the right.
        t.resize(1, area(), 0, false, false, 192, 0);
        let r: std::collections::HashMap<u32, Rect> = t.rects(area(), 0).into_iter().collect();
        assert_eq!(r[&1].width, 1152);
        assert_eq!(r[&2].width, 768);
        assert_eq!(r[&3].width, 768);
        // The copy taken at the drag start is untouched, so dragging back restores it.
        assert_eq!(before.rects(area(), 0)[0].1.width, 960);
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
