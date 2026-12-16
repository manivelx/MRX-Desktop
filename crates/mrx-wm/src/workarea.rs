//! Pure EWMH dock-strut intersection and per-monitor workarea geometry.
//!
//! X11 property decoding remains in the WM; this module owns only the geometry
//! calculations so monitor-local reservations can be tested without an X server.

use mrx_core::MonitorInfo;
use std::collections::BTreeMap;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(super) struct DockStrut {
    pub(super) left: u32,
    pub(super) right: u32,
    pub(super) top: u32,
    pub(super) bottom: u32,
    pub(super) left_start_y: u32,
    pub(super) left_end_y: u32,
    pub(super) right_start_y: u32,
    pub(super) right_end_y: u32,
    pub(super) top_start_x: u32,
    pub(super) top_end_x: u32,
    pub(super) bottom_start_x: u32,
    pub(super) bottom_end_x: u32,
}

pub(super) fn dock_strut_intersects_monitor(strut: &DockStrut, monitor: &MonitorInfo) -> bool {
    let mx0 = monitor.x.max(0) as u32;
    let my0 = monitor.y.max(0) as u32;
    let mx1 = mx0.saturating_add(monitor.width);
    let my1 = my0.saturating_add(monitor.height);
    let x_intersects = |start: u32, end: u32| end == 0 || (start < mx1 && end >= mx0);
    let y_intersects = |start: u32, end: u32| end == 0 || (start < my1 && end >= my0);
    (strut.left > 0 && y_intersects(strut.left_start_y, strut.left_end_y))
        || (strut.right > 0 && y_intersects(strut.right_start_y, strut.right_end_y))
        || (strut.top > 0 && x_intersects(strut.top_start_x, strut.top_end_x))
        || (strut.bottom > 0 && x_intersects(strut.bottom_start_x, strut.bottom_end_x))
}

pub(super) fn monitor_workarea(
    monitor: &MonitorInfo,
    docks: &BTreeMap<u32, DockStrut>,
    root_width: u32,
    root_height: u32,
) -> mrx_core::layout::Rect {
    let mx0 = monitor.x.max(0) as u32;
    let my0 = monitor.y.max(0) as u32;
    let mx1 = mx0.saturating_add(monitor.width);
    let my1 = my0.saturating_add(monitor.height);
    let mut left = 0u32;
    let mut right = 0u32;
    let mut top = 0u32;
    let mut bottom = 0u32;
    for strut in docks
        .values()
        .filter(|s| dock_strut_intersects_monitor(s, monitor))
    {
        left = left.max(strut.left.saturating_sub(mx0).min(monitor.width));
        let right_edge = root_width.saturating_sub(strut.right);
        if right_edge < mx1 {
            right = right.max(mx1.saturating_sub(right_edge.max(mx0)));
        }
        top = top.max(strut.top.saturating_sub(my0).min(monitor.height));
        let bottom_edge = root_height.saturating_sub(strut.bottom);
        if bottom_edge < my1 {
            bottom = bottom.max(my1.saturating_sub(bottom_edge.max(my0)));
        }
    }
    left = left.min(monitor.width.saturating_sub(1));
    right = right.min(monitor.width.saturating_sub(left).saturating_sub(1));
    top = top.min(monitor.height.saturating_sub(1));
    bottom = bottom.min(monitor.height.saturating_sub(top).saturating_sub(1));
    mrx_core::layout::Rect {
        x: monitor.x.saturating_add(left as i32),
        y: monitor.y.saturating_add(top as i32),
        width: monitor
            .width
            .saturating_sub(left)
            .saturating_sub(right)
            .max(1),
        height: monitor
            .height
            .saturating_sub(top)
            .saturating_sub(bottom)
            .max(1),
    }
}
