//! Pure projection from WM-owned state into the public IPC snapshot.
//!
//! X11 event handling and notification-store locking stay in the WM integration
//! layer. This module receives an immutable view and constructs the IPC value.
use std::collections::BTreeMap;

use mrx_core::{
    MonitorInfo, Settings, Snapshot, WindowInfo, WorkspaceInfo, IPC_PROTOCOL_VERSION,
    notifications::Notification, ShellRequest,
};

pub(super) struct SnapshotView<'a> {
    pub(super) clients: &'a BTreeMap<u32, WindowInfo>,
    pub(super) settings: &'a Settings,
    pub(super) monitors: &'a [MonitorInfo],
    pub(super) active_by_monitor: &'a BTreeMap<String, u32>,
    pub(super) focused_monitor: &'a str,
    pub(super) active_workspace: u32,
    pub(super) notifications: Vec<Notification>,
    pub(super) shell_request: Option<ShellRequest>,
}

pub(super) fn build(view: SnapshotView<'_>) -> Snapshot {
    // Count tiled clients once rather than rescanning the complete client map for
    // every monitor/workspace pair. Keep snapshot construction O(clients + monitor-workspaces).
    let mut window_counts: BTreeMap<(&str, u32), usize> = BTreeMap::new();
    for window in view.clients.values().filter(|window| !window.dock) {
        *window_counts
            .entry((window.monitor.as_str(), window.workspace))
            .or_default() += 1;
    }

    let mut workspaces = Vec::new();
    for monitor in view.monitors {
        let monitor_active = view
            .active_by_monitor
            .get(&monitor.name)
            .copied()
            .unwrap_or(1)
            .clamp(1, view.settings.workspace.count as u32);
        for id in 1..=view.settings.workspace.count as u32 {
            workspaces.push(WorkspaceInfo {
                id,
                monitor: monitor.name.clone(),
                name: view
                    .settings
                    .workspace
                    .names
                    .get((id - 1) as usize)
                    .cloned()
                    .unwrap_or_else(|| id.to_string()),
                active: id == monitor_active,
                windows: window_counts
                    .get(&(monitor.name.as_str(), id))
                    .copied()
                    .unwrap_or_default(),
            });
        }
    }

    let mut monitors = view.monitors.to_vec();
    for monitor in &mut monitors {
        monitor.active_workspace = view
            .active_by_monitor
            .get(&monitor.name)
            .copied()
            .unwrap_or(1)
            .clamp(1, view.settings.workspace.count as u32);
        monitor.focused = monitor.name == view.focused_monitor;
    }

    Snapshot {
        sequence: None,
        protocol_version: IPC_PROTOCOL_VERSION,
        compositor: "mrx-x11".into(),
        active_workspace: view.active_workspace,
        workspaces,
        windows: view.clients.values().cloned().collect(),
        settings: view.settings.clone(),
        monitors,
        notifications: view.notifications,
        shell_request: view.shell_request,
    }
}
