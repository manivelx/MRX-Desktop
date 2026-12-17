//! Window tiling work-area projection and X11 stacking reconciliation.
use super::{monitor_workarea, State, BAR_SHADOW_PX};
use tracing::warn;
use x11rb::{
    protocol::xproto::{self, ConfigureWindowAux, ConnectionExt as XprotoConnectionExt},
    rust_connection::RustConnection,
};

pub(super) fn bsp_area(area: mrx_core::layout::Rect, gap: u32) -> mrx_core::layout::Rect {
    let g = gap
        .min(area.width.saturating_sub(1) / 2)
        .min(area.height.saturating_sub(1) / 2);
    mrx_core::layout::Rect {
        x: area.x.saturating_add(g as i32),
        y: area.y.saturating_add(g as i32),
        width: area.width.saturating_sub(g * 2).max(1),
        height: area.height.saturating_sub(g * 2).max(1),
    }
}

/// The tiling work area of the monitor a window is on, before the outer gap.
pub(super) fn tiling_area_for(s: &State, monitor_name: &str) -> mrx_core::layout::Rect {
    let monitor = s
        .monitors
        .iter()
        .find(|m| m.name == monitor_name)
        .or_else(|| s.monitors.iter().find(|m| m.focused))
        .or_else(|| s.monitors.first())
        .cloned()
        .unwrap_or_default();
    let mut area = monitor_workarea(&monitor, &s.docks, s.root_width, s.root_height);
    if area.y > monitor.y + BAR_SHADOW_PX as i32 {
        area.y -= BAR_SHADOW_PX as i32;
        area.height += BAR_SHADOW_PX;
    }
    area
}

/// Stable managed-client order with protocol layer precedence:
/// BELOW < normal < ABOVE < dock < fullscreen. Within each layer, retain
/// the WM's client insertion order.
pub(super) fn stacking_order(state: &State) -> Vec<u32> {
    let layer = |id: &u32| -> u8 {
        let Some(window) = state.clients.get(id) else {
            return 1;
        };
        // Tiled windows sit under floating ones, so a clicked tiled window
        // (monocle) never covers a dialog.
        if window.fullscreen {
            5
        } else if window.dock {
            4
        } else if window.above {
            3
        } else if window.below {
            0
        } else if window.floating {
            2
        } else {
            1
        }
    };
    let mut ids: Vec<u32> = state
        .client_order
        .iter()
        .copied()
        .filter(|id| state.clients.contains_key(id))
        .collect();
    ids.sort_by_key(|id| layer(id));
    ids
}

/// Reconcile the X server's managed-client order with EWMH layer requests.
/// Sibling-relative operations preserve the first managed client's relation
/// to unmanaged/override-redirect windows while enforcing the managed order.
pub(super) fn restack_managed_clients(conn: &RustConnection, state: &State) {
    let order = stacking_order(state);
    for pair in order.windows(2) {
        let below = pair[0];
        let above = pair[1];
        if let Err(error) = conn.configure_window(
            above,
            &ConfigureWindowAux::new()
                .sibling(below)
                .stack_mode(xproto::StackMode::ABOVE),
        ) {
            warn!(window=above,sibling=below,%error,"failed to reconcile managed window stacking");
        }
    }
}

