//! RandR monitor discovery and pure monitor-selection helpers.
use super::{
    arrange, focused_monitor_name, layout::restack_managed_clients, set_atom_state,
    set_focused_monitor, set_wm_state, state_rect, State,
};
use mrx_core::{layout::Rect, MonitorInfo};
use std::collections::BTreeMap;
use tracing::{info, warn};
use x11rb::{
    connection::RequestConnection,
    protocol::{
        randr::{self, ConnectionExt as RandrConnectionExt},
        xproto::{
            AtomEnum, ConfigureWindowAux, ConnectionExt as XprotoConnectionExt, PropMode, Window,
        },
    },
    rust_connection::RustConnection,
    wrapper::ConnectionExt as WrapperConnectionExt,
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
        let monitors = vec![monitor("DP-1", 0, true), monitor("HDMI-1", 1000, false)];
        assert_eq!(
            monitor_for_geometry(&monitors, 900, 100, 200, 200),
            "HDMI-1"
        );
    }

    #[test]
    fn falls_back_to_focused_monitor_when_window_is_offscreen() {
        let monitors = vec![monitor("DP-1", 0, false), monitor("HDMI-1", 1000, true)];
        assert_eq!(
            monitor_for_geometry(&monitors, 4000, 4000, 100, 100),
            "HDMI-1"
        );
    }

    #[test]
    fn falls_back_to_first_monitor_when_none_is_focused() {
        let monitors = vec![monitor("DP-1", 0, false), monitor("HDMI-1", 1000, false)];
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

/// Query RandR 1.5 monitor objects. Fall back to the X screen geometry when
/// RandR is unavailable or the server does not expose monitor objects.
pub(super) fn include_randr_monitor_object(automatic: bool, has_explicit_monitors: bool) -> bool {
    // RandR servers may expose an automatic root/output fallback alongside
    // user-defined monitor objects. Once explicit monitor objects exist, they
    // define the layout and the overlapping automatic fallback must be ignored.
    !has_explicit_monitors || !automatic
}

pub(super) fn discard_synthetic_screen_monitor(monitors: &mut Vec<MonitorInfo>) {
    // Some RandR servers expose the root framebuffer as a synthetic
    // "screen" monitor alongside explicitly configured output monitors.
    // Drop that overlapping fallback once real monitor objects are present.
    if monitors.iter().any(|monitor| monitor.name != "screen") {
        monitors.retain(|monitor| monitor.name != "screen");
    }
}

pub(super) fn discover_monitors(
    conn: &RustConnection,
    root: Window,
    width: u16,
    height: u16,
) -> Vec<MonitorInfo> {
    let mut monitors = Vec::new();
    // RandR 1.5 exposes monitor objects independently from physical outputs.
    // Probe the server version first: some X servers advertise the extension
    // but do not implement GetMonitors (notably minimal/virtual servers).
    let randr_available = conn
        .extension_information(randr::X11_EXTENSION_NAME)
        .ok()
        .flatten()
        .is_some();
    let randr_version = if randr_available {
        conn.randr_query_version(1, 5)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
    } else {
        None
    };
    let supports_monitor_objects = randr_version
        .as_ref()
        .is_some_and(|version| (version.major_version, version.minor_version) >= (1, 5));
    if supports_monitor_objects {
        match conn.randr_get_monitors(root, false) {
            Ok(cookie) => match cookie.reply() {
                Ok(reply) => {
                    let has_explicit_monitors =
                        reply.monitors.iter().any(|monitor| !monitor.automatic);
                    for monitor in reply.monitors {
                        if !include_randr_monitor_object(monitor.automatic, has_explicit_monitors) {
                            continue;
                        }
                        if monitor.width == 0 || monitor.height == 0 {
                            continue;
                        }
                        let name = conn
                            .get_atom_name(monitor.name)
                            .ok()
                            .and_then(|cookie| cookie.reply().ok())
                            .map(|atom| String::from_utf8_lossy(&atom.name).into_owned())
                            .unwrap_or_else(|| format!("monitor-{}", monitor.name));
                        monitors.push(MonitorInfo {
                            name,
                            x: monitor.x as i32,
                            y: monitor.y as i32,
                            width: monitor.width as u32,
                            height: monitor.height as u32,
                            focused: monitor.primary,
                            active_workspace: 1,
                        });
                    }
                }
                Err(error) => {
                    warn!(%error, "RandR GetMonitors reply failed; using active CRTC outputs")
                }
            },
            Err(error) => {
                warn!(%error, "RandR GetMonitors request failed; using active CRTC outputs")
            }
        }
    }

    discard_synthetic_screen_monitor(&mut monitors);

    // Compatibility fallback: construct monitor rectangles from active CRTCs.
    // This still supports legacy RandR 1.2 servers and Xvfb configurations
    // where a root-screen has several attached output regions.
    if monitors.is_empty() && randr_available {
        if let Ok(resources_cookie) = conn.randr_get_screen_resources_current(root) {
            if let Ok(resources) = resources_cookie.reply() {
                let mut crtcs = Vec::new();
                for crtc_id in resources.crtcs {
                    let Ok(info_cookie) =
                        conn.randr_get_crtc_info(crtc_id, resources.config_timestamp)
                    else {
                        continue;
                    };
                    let Ok(info) = info_cookie.reply() else {
                        continue;
                    };
                    if info.mode == 0 || info.width == 0 || info.height == 0 {
                        continue;
                    }
                    let names = info
                        .outputs
                        .iter()
                        .filter_map(|output_id| {
                            conn.randr_get_output_info(*output_id, resources.config_timestamp)
                                .ok()
                                .and_then(|cookie| cookie.reply().ok())
                                .map(|output| String::from_utf8_lossy(&output.name).into_owned())
                        })
                        .filter(|name| !name.is_empty())
                        .collect::<Vec<_>>();
                    let name = if names.is_empty() {
                        format!("CRTC-{crtc_id}")
                    } else {
                        names.join("+")
                    };
                    crtcs.push(MonitorInfo {
                        name,
                        x: info.x as i32,
                        y: info.y as i32,
                        width: info.width as u32,
                        height: info.height as u32,
                        focused: false,
                        active_workspace: 1,
                    });
                }
                crtcs.sort_by(|a, b| (a.x, a.y, &a.name).cmp(&(b.x, b.y, &b.name)));
                monitors = crtcs;
            }
        }
    }
    if monitors.is_empty() {
        monitors.push(MonitorInfo {
            name: "screen-0".into(),
            x: 0,
            y: 0,
            width: width as u32,
            height: height as u32,
            focused: true,
            active_workspace: 1,
        });
    } else if !monitors.iter().any(|monitor| monitor.focused) {
        monitors[0].focused = true;
    }
    monitors
}

#[cfg(test)]
mod discovery_tests {
    use super::{discard_synthetic_screen_monitor, include_randr_monitor_object};
    use mrx_core::MonitorInfo;

    #[test]
    fn explicit_randr_monitor_objects_replace_automatic_fallbacks() {
        assert!(!include_randr_monitor_object(true, true));
        assert!(include_randr_monitor_object(false, true));
        assert!(include_randr_monitor_object(true, false));
    }

    #[test]
    fn synthetic_screen_monitor_is_removed_when_real_outputs_exist() {
        let mut list = vec![
            MonitorInfo {
                name: "screen".into(),
                x: 0,
                y: 0,
                width: 1920,
                height: 1080,
                focused: true,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "DP-1".into(),
                x: 0,
                y: 0,
                width: 960,
                height: 1080,
                focused: false,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "HDMI-1".into(),
                x: 960,
                y: 0,
                width: 960,
                height: 1080,
                focused: false,
                active_workspace: 1,
            },
        ];
        discard_synthetic_screen_monitor(&mut list);
        assert_eq!(
            list.iter().map(|m| m.name.as_str()).collect::<Vec<_>>(),
            vec!["DP-1", "HDMI-1"]
        );
    }

    #[test]
    fn synthetic_screen_monitor_is_kept_as_the_only_fallback() {
        let mut list = vec![MonitorInfo {
            name: "screen".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            focused: true,
            active_workspace: 1,
        }];
        discard_synthetic_screen_monitor(&mut list);
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].name, "screen");
    }
}

pub(super) fn refresh_monitor_state(
    conn: &RustConnection,
    root: Window,
    state: &mut State,
    width: u16,
    height: u16,
) -> bool {
    state.root_width = width as u32;
    state.root_height = height as u32;
    let discovered = discover_monitors(conn, root, width, height);
    let changed = discovered.len() != state.monitors.len()
        || discovered.iter().zip(&state.monitors).any(|(a, b)| {
            a.name != b.name
                || a.x != b.x
                || a.y != b.y
                || a.width != b.width
                || a.height != b.height
        });
    if !changed {
        return false;
    }
    let old_focus = focused_monitor_name(state);
    let old_active = state.active_by_monitor.clone();
    let mut next = discovered;
    let mut active = BTreeMap::new();
    for monitor in &mut next {
        let id = old_active
            .get(&monitor.name)
            .copied()
            .unwrap_or(1)
            .clamp(1, state.settings.workspace.count.max(1) as u32);
        monitor.active_workspace = id;
        active.insert(monitor.name.clone(), id);
    }
    let names: std::collections::BTreeSet<String> = next.iter().map(|m| m.name.clone()).collect();
    let fallback = next
        .iter()
        .find(|m| m.name == old_focus)
        .or_else(|| next.iter().find(|m| m.focused))
        .or_else(|| next.first())
        .cloned()
        .unwrap_or_default();
    let mut moved = Vec::new();
    for window in state.clients.values_mut() {
        if !names.contains(&window.monitor) {
            moved.push(window.id);
            window.monitor = fallback.name.clone();
            window.workspace = active.get(&fallback.name).copied().unwrap_or(1);
            if window.floating {
                let max_x = fallback.x + fallback.width.saturating_sub(window.width) as i32;
                let max_y = fallback.y + fallback.height.saturating_sub(window.height) as i32;
                window.x = window.x.clamp(fallback.x, max_x.max(fallback.x));
                window.y = window.y.clamp(fallback.y, max_y.max(fallback.y));
                let _ = conn.configure_window(
                    window.id,
                    &ConfigureWindowAux::new().x(window.x).y(window.y),
                );
            }
        }
    }
    state.monitors = next;
    state.active_by_monitor = active;
    show_moved_windows(conn, state, &moved);
    let focus = if names.contains(&old_focus) {
        old_focus
    } else {
        fallback.name.clone()
    };
    set_focused_monitor(state, &focus);
    info!(
        count = state.monitors.len(),
        names = ?state.monitors.iter().map(|m| m.name.as_str()).collect::<Vec<_>>(),
        "RandR monitor topology refreshed"
    );
    arrange(conn, root, state);
    restack_managed_clients(conn, state);
    true
}

/// Windows that came off an unplugged monitor are now on the fallback monitor's active
/// workspace. Many were unmapped (on a hidden workspace), so map them and publish where
/// they are; fullscreen and maximized ones also need the new monitor's geometry.
fn show_moved_windows(conn: &RustConnection, state: &mut State, moved: &[u32]) {
    let atom = |name: &[u8]| Some(conn.intern_atom(false, name).ok()?.reply().ok()?.atom);
    let (Some(wm_state), Some(net_state), Some(hidden), Some(desktop)) = (
        atom(b"WM_STATE"),
        atom(b"_NET_WM_STATE"),
        atom(b"_NET_WM_STATE_HIDDEN"),
        atom(b"_NET_WM_DESKTOP"),
    ) else {
        return;
    };
    for &id in moved {
        let Some(window) = state.clients.get(&id).cloned() else {
            continue;
        };
        if window.dock {
            continue;
        }
        let _ = conn.change_property32(
            PropMode::REPLACE,
            id,
            desktop,
            AtomEnum::CARDINAL,
            &[window.workspace.saturating_sub(1)],
        );
        if window.fullscreen || window.maximized_horz || window.maximized_vert {
            let current = Rect {
                x: window.x,
                y: window.y,
                width: window.width,
                height: window.height,
            };
            let original = state.restore_geometry.get(&id).map_or(current, |r| r.0);
            let target = state_rect(
                state,
                &window.monitor,
                original,
                window.fullscreen,
                window.maximized_horz,
                window.maximized_vert,
            );
            let _ = conn.configure_window(
                id,
                &ConfigureWindowAux::new()
                    .x(target.x)
                    .y(target.y)
                    .width(target.width)
                    .height(target.height),
            );
        }
        if window.minimized {
            continue;
        }
        let _ = conn.map_window(id);
        let _ = set_wm_state(conn, id, wm_state, 1);
        let _ = set_atom_state(conn, id, net_state, hidden, false);
    }
}
