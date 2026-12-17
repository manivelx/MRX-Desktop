//! Pure monitor-selection helpers for window geometry.
use mrx_core::MonitorInfo;
use tracing::warn;
use x11rb::{
    connection::Connection,
    protocol::{
        randr::{self, ConnectionExt as RandrConnectionExt},
        xproto::{ConnectionExt as XprotoConnectionExt, Window},
    },
    rust_connection::RustConnection,
};

pub(super) fn monitor_for_geometry(
    monitors: &[MonitorInfo],
    x: i32,
    y: i32,
    width: u32,
    height: u32,
) -> String {
    let center_x = x + (width / 2) as i32;
    let center_y = y + (height / 2) as i32;
    monitors
        .iter()
        .find(|monitor| {
            center_x >= monitor.x
                && center_x < monitor.x + monitor.width as i32
                && center_y >= monitor.y
                && center_y < monitor.y + monitor.height as i32
        })
        .or_else(|| monitors.iter().find(|monitor| monitor.focused))
        .or_else(|| monitors.first())
        .map(|monitor| monitor.name.clone())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::monitor_for_geometry;
    use mrx_core::MonitorInfo;

    fn monitor(name: &str, x: i32, focused: bool) -> MonitorInfo {
        MonitorInfo {
            name: name.into(),
            x,
            y: 0,
            width: 1000,
            height: 800,
            focused,
            active_workspace: 1,
        }
    }

    #[test]
    fn selects_monitor_containing_window_center() {
        let monitors = vec![
            monitor("DP-1", 0, true),
            monitor("HDMI-1", 1000, false),
        ];
        assert_eq!(
            monitor_for_geometry(&monitors, 900, 100, 200, 200),
            "HDMI-1"
        );
    }

    #[test]
    fn falls_back_to_focused_monitor_when_window_is_offscreen() {
        let monitors = vec![
            monitor("DP-1", 0, false),
            monitor("HDMI-1", 1000, true),
        ];
        assert_eq!(
            monitor_for_geometry(&monitors, 4000, 4000, 100, 100),
            "HDMI-1"
        );
    }

    #[test]
    fn falls_back_to_first_monitor_when_none_is_focused() {
        let monitors = vec![
            monitor("DP-1", 0, false),
            monitor("HDMI-1", 1000, false),
        ];
        assert_eq!(
            monitor_for_geometry(&monitors, 4000, 4000, 100, 100),
            "DP-1"
        );
    }

    #[test]
    fn returns_empty_name_when_no_monitors_exist() {
        assert_eq!(monitor_for_geometry(&[], 0, 0, 100, 100), "");
    }
}
