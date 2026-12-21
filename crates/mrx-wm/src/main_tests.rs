//! Unit tests for the MRX X11 window manager.
//! Kept separate from the WM integration entry point to make production code easier to navigate.

use super::*;

#[cfg(test)]
mod monitor_tests {
    use super::*;

    fn focus_test_state(enabled: bool) -> State {
        State {
            settings: Settings {
                window: mrx_core::WindowSettings {
                    focus_follows_pointer: enabled,
                    ..Default::default()
                },
                ..Default::default()
            },
            monitors: monitors(),
            focused_monitor: "DP-1".into(),
            active_by_monitor: BTreeMap::from([("DP-1".into(), 1)]),
            ..Default::default()
        }
    }

    fn monitors() -> Vec<MonitorInfo> {
        vec![
            MonitorInfo {
                name: "DP-1".into(),
                x: 0,
                y: 0,
                width: 1920,
                height: 1080,
                focused: true,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "HDMI-1".into(),
                x: 1920,
                y: 0,
                width: 2560,
                height: 1440,
                focused: false,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "DP-2".into(),
                x: -1280,
                y: 0,
                width: 1280,
                height: 1024,
                focused: false,
                active_workspace: 1,
            },
        ]
    }

    #[test]
    fn focus_follows_pointer_can_be_disabled() {
        let mut state = focus_test_state(false);
        state.clients.insert(
            42,
            WindowInfo {
                id: 42,
                monitor: "DP-1".into(),
                workspace: 1,
                ..Default::default()
            },
        );
        assert_eq!(pointer_focus_target(&state, 42), None);
    }

    #[test]
    fn focus_follows_pointer_targets_visible_non_dock_windows() {
        let mut state = focus_test_state(true);
        state.clients.insert(
            42,
            WindowInfo {
                id: 42,
                monitor: "DP-1".into(),
                workspace: 1,
                ..Default::default()
            },
        );
        assert_eq!(pointer_focus_target(&state, 42), Some(42));
        state.clients.get_mut(&42).unwrap().dock = true;
        assert_eq!(pointer_focus_target(&state, 42), None);
        state.clients.get_mut(&42).unwrap().dock = false;
        state.clients.get_mut(&42).unwrap().minimized = true;
        assert_eq!(pointer_focus_target(&state, 42), None);
        state.clients.get_mut(&42).unwrap().minimized = false;
        state.clients.get_mut(&42).unwrap().workspace = 2;
        assert_eq!(pointer_focus_target(&state, 42), None);
    }

    #[test]
    fn focus_follows_pointer_redirects_parent_to_visible_modal_descendant() {
        let mut state = focus_test_state(true);
        state.clients.insert(
            42,
            WindowInfo {
                id: 42,
                monitor: "DP-1".into(),
                workspace: 1,
                ..Default::default()
            },
        );
        state.clients.insert(
            43,
            WindowInfo {
                id: 43,
                monitor: "DP-1".into(),
                workspace: 1,
                transient_for: 42,
                modal: true,
                ..Default::default()
            },
        );
        state.client_order = vec![42, 43];
        assert_eq!(pointer_focus_target(&state, 42), Some(43));
        state.clients.get_mut(&43).unwrap().minimized = true;
        assert_eq!(pointer_focus_target(&state, 42), Some(42));
    }

    #[test]
    fn window_center_selects_the_monitor_it_occupies() {
        let monitors = monitors();
        assert_eq!(
            monitor_for_geometry(&monitors, 2100, 100, 800, 600),
            "HDMI-1"
        );
        assert_eq!(
            monitor_for_geometry(&monitors, -1200, 100, 800, 600),
            "DP-2"
        );
    }

    #[test]
    fn offscreen_windows_fall_back_to_the_focused_monitor() {
        assert_eq!(
            monitor_for_geometry(&monitors(), 6000, 4000, 800, 600),
            "DP-1"
        );
    }

    #[test]
    fn normal_size_hints_apply_minimum_and_maximum_constraints() {
        let hints = WmSizeHints {
            min_size: Some((400, 300)),
            max_size: Some((900, 700)),
            ..Default::default()
        };
        let rect = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 1200,
                height: 900,
            },
            Some(&hints),
        );
        assert_eq!((rect.width, rect.height), (900, 700));
    }

    #[test]
    fn the_camera_self_view_is_found_by_title_and_placed_small() {
        // Real scrcpy reports its own class, so the title has to be enough.
        assert!(crate::window::is_camera(
            "scrcpy",
            "MRX Camera - Moto g34 5G"
        ));
        assert!(crate::window::is_camera("mrx-camera", ""));
        assert!(!crate::window::is_camera("scrcpy", "MRX Mirror - Moto"));
        assert!(!crate::window::is_camera("kitty", "Camera"));
        assert!(!crate::window::is_mirror("scrcpy", "MRX Camera - Moto"));
        let area = mrx_core::layout::Rect {
            x: 0,
            y: 42,
            width: 1920,
            height: 1038,
        };
        let asked = |x, y, width, height| mrx_core::layout::Rect {
            x,
            y,
            width,
            height,
        };
        // Asked spot on screen: kept. Oversized: shrunk to 40% keeping the shape.
        let kept = crate::window::camera_placement(area, asked(1415, 785, 480, 270), 16);
        assert_eq!(kept, asked(1415, 785, 480, 270));
        let big = crate::window::camera_placement(area, asked(1000, 500, 1920, 1080), 16);
        assert!(big.width <= 768 && big.height <= 415);
        assert!(big.x + big.width as i32 <= 1920 && big.y + big.height as i32 <= 1080);
        // Top-left or off-screen requests go to the bottom-right corner.
        let corner = crate::window::camera_placement(area, asked(0, 0, 480, 270), 16);
        assert_eq!((corner.x, corner.y), (1920 - 480 - 16, 1080 - 270 - 16));
    }

    #[test]
    fn the_system_monitor_class_floats_and_is_centred() {
        assert!(crate::window::is_floating_class("mrx-btop"));
        assert!(crate::window::is_floating_class("mrx-mirror"));
        assert!(crate::window::is_mirror("SDL_App", "MRX Mirror - Moto"));
        assert!(!crate::window::is_mirror("plain", "Mirror"));
        let screen = mrx_core::layout::Rect {
            x: 0,
            y: 0,
            width: 1920,
            height: 1040,
        };
        let connect = crate::window::centered_float_rect(screen);
        let (mirror, moved) = crate::window::mirror_placement(screen, 450, 1000, Some(connect), 10);
        let moved = moved.unwrap();
        assert_eq!(mirror.x, moved.x + moved.width as i32 + 10);
        assert_eq!(mirror.height, 988);
        assert!(mirror.x + mirror.width as i32 <= 1920);
        let turned = crate::window::mirror_resized(screen, mirror, 1000, 450);
        assert_eq!((turned.width, turned.height), (1000, 450));
        assert!(!crate::window::is_floating_class("kitty"));
        let area = mrx_core::layout::Rect {
            x: 0,
            y: 42,
            width: 1920,
            height: 1038,
        };
        let rect = crate::window::centered_float_rect(area);
        assert!(rect.width < area.width && rect.height < area.height);
        assert!((rect.x as i64 * 2 + rect.width as i64 - area.width as i64).abs() <= 1);
    }

    #[test]
    fn a_dialog_opens_over_its_parent_and_stays_on_screen() {
        use mrx_core::layout::Rect;
        let area = Rect {
            x: 0,
            y: 42,
            width: 1920,
            height: 1038,
        };
        let parent = Rect {
            x: 100,
            y: 100,
            width: 800,
            height: 600,
        };
        let over = crate::window::dialog_rect(area, Some(parent), 400, 200);
        assert_eq!((over.x, over.y), (300, 300));
        // A parent at the far edge pushes the dialog back inside the work area.
        let edge = Rect {
            x: 1800,
            y: 1000,
            width: 400,
            height: 300,
        };
        let kept = crate::window::dialog_rect(area, Some(edge), 400, 200);
        assert!(kept.x + kept.width as i32 <= 1920 && kept.y + kept.height as i32 <= 1080);
        // With no parent it is centred on the work area.
        let alone = crate::window::dialog_rect(area, None, 400, 200);
        assert_eq!((alone.x, alone.y), (760, 42 + 419));
    }

    #[test]
    fn a_tile_smaller_than_the_minimum_size_never_overflows_its_cell() {
        let hints = WmSizeHints {
            min_size: Some((500, 400)),
            ..Default::default()
        };
        let cell = mrx_core::layout::Rect {
            x: 100,
            y: 50,
            width: 300,
            height: 250,
        };
        let rect = constrain_rect(cell, Some(&hints));
        assert!(rect.width <= cell.width && rect.height <= cell.height);
        assert!(rect.x >= cell.x && rect.y >= cell.y);
    }

    #[test]
    fn normal_size_hints_apply_resize_increments() {
        let hints = WmSizeHints {
            min_size: Some((100, 80)),
            size_increment: Some((64, 32)),
            base_size: Some((0, 0)),
            ..Default::default()
        };
        let rect = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 850,
                height: 650,
            },
            Some(&hints),
        );
        assert_eq!((rect.width, rect.height), (832, 640));
    }

    #[test]
    fn fixed_size_hints_are_detected_for_floating_policy() {
        let hints = WmSizeHints {
            min_size: Some((320, 200)),
            max_size: Some((320, 200)),
            ..Default::default()
        };
        assert!(has_fixed_size(Some(&hints)));
        assert!(!has_fixed_size(None));
    }

    #[test]
    fn normal_size_hints_apply_aspect_ratio_bounds() {
        use x11rb::properties::AspectRatio;
        let min_aspect = AspectRatio::new(4, 3);
        let max_aspect = AspectRatio::new(16, 9);
        let hints = WmSizeHints {
            aspect: Some((min_aspect, max_aspect)),
            ..Default::default()
        };
        let narrow = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 400,
                height: 500,
            },
            Some(&hints),
        );
        assert_eq!((narrow.width, narrow.height), (400, 300));
        let wide = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 1000,
                height: 400,
            },
            Some(&hints),
        );
        assert_eq!((wide.width, wide.height), (711, 400));
    }

    #[test]
    fn slow_subscription_socket_write_records_backpressure_and_latency() {
        let (mut writer, _reader) = UnixStream::pair().unwrap();
        writer
            .set_write_timeout(Some(Duration::from_millis(10)))
            .unwrap();
        let payload = vec![0u8; 4 * 1024 * 1024];
        let started = Instant::now();
        let result = writer.write_all(&payload);
        assert!(result.as_ref().is_err_and(|error| matches!(
            error.kind(),
            std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
        )));
        let elapsed = started.elapsed();
        let error = result.err().map(|error| error.kind());
        let mut state = State::default();
        record_subscription_write(&mut state, 0, elapsed, error);
        assert_eq!(state.subscription_write_timeouts, 1);
        assert_eq!(state.subscription_slow_clients_dropped, 1);
        assert!(state.subscription_max_write_latency_ms > 0);
    }

    #[test]
    fn modal_focus_redirects_to_deepest_visible_transient_descendant() {
        let mut state = State {
            monitors: monitors(),
            focused_monitor: "DP-1".into(),
            ..Default::default()
        };
        state.client_order = vec![10, 11, 12];
        state.clients.insert(
            10,
            WindowInfo {
                id: 10,
                workspace: 1,
                monitor: "DP-1".into(),
                ..Default::default()
            },
        );
        state.clients.insert(
            11,
            WindowInfo {
                id: 11,
                workspace: 1,
                monitor: "DP-1".into(),
                transient_for: 10,
                modal: true,
                floating: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            12,
            WindowInfo {
                id: 12,
                workspace: 1,
                monitor: "DP-1".into(),
                transient_for: 11,
                modal: true,
                floating: true,
                ..Default::default()
            },
        );
        assert_eq!(modal_focus_target(&state, 10), 12);
        assert_eq!(preferred_focus_client(&state), Some(12));
        state.clients.get_mut(&12).unwrap().minimized = true;
        assert_eq!(modal_focus_target(&state, 10), 11);
        assert_eq!(preferred_focus_client(&state), Some(11));
    }

    #[test]
    fn managed_stacking_order_respects_protocol_layers_and_stability() {
        let mut state = State {
            client_order: vec![1, 2, 3, 4, 5, 6],
            ..Default::default()
        };
        state.clients.insert(
            1,
            WindowInfo {
                id: 1,
                ..Default::default()
            },
        );
        state.clients.insert(
            2,
            WindowInfo {
                id: 2,
                above: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            3,
            WindowInfo {
                id: 3,
                below: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            4,
            WindowInfo {
                id: 4,
                dock: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            5,
            WindowInfo {
                id: 5,
                fullscreen: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            6,
            WindowInfo {
                id: 6,
                ..Default::default()
            },
        );
        assert_eq!(
            crate::layout::stacking_order(&state),
            vec![3, 1, 6, 2, 4, 5]
        );
    }

    #[test]
    fn monitor_workspace_ids_are_independent() {
        let mut state = State {
            settings: Settings::default(),
            monitors: monitors(),
            ..Default::default()
        };
        state.active_by_monitor.insert("DP-1".into(), 2);
        state.active_by_monitor.insert("HDMI-1".into(), 3);
        set_focused_monitor(&mut state, "HDMI-1");
        assert_eq!(active_workspace_for(&state, "DP-1"), 2);
        assert_eq!(active_workspace_for(&state, "HDMI-1"), 3);
        assert_eq!(state.active, 3);
    }

    #[test]
    fn snapshot_emits_monitor_scoped_workspace_instances() {
        let mut state = State {
            settings: Settings::default(),
            monitors: monitors(),
            ..Default::default()
        };
        state.active_by_monitor.insert("DP-1".into(), 2);
        state.active_by_monitor.insert("HDMI-1".into(), 3);
        state.clients.insert(
            10,
            WindowInfo {
                id: 10,
                workspace: 2,
                monitor: "DP-1".into(),
                ..Default::default()
            },
        );
        state.clients.insert(
            11,
            WindowInfo {
                id: 11,
                workspace: 3,
                monitor: "HDMI-1".into(),
                ..Default::default()
            },
        );
        // Multiple tiled clients in one workspace must be counted exactly once
        // by the pre-aggregated snapshot path.
        state.clients.insert(
            13,
            WindowInfo {
                id: 13,
                workspace: 2,
                monitor: "DP-1".into(),
                ..Default::default()
            },
        );
        set_focused_monitor(&mut state, "DP-1");
        let initial_snapshot = snapshot(&state);
        assert_eq!(
            initial_snapshot.workspaces.len(),
            state.monitors.len() * state.settings.workspace.count
        );
        assert!(initial_snapshot
            .workspaces
            .iter()
            .any(|w| w.monitor == "DP-1" && w.id == 2 && w.active && w.windows == 2));
        assert!(initial_snapshot
            .workspaces
            .iter()
            .any(|w| w.monitor == "HDMI-1" && w.id == 3 && w.active && w.windows == 1));
        state.clients.insert(
            12,
            WindowInfo {
                id: 12,
                workspace: 2,
                monitor: "DP-1".into(),
                dock: true,
                ..Default::default()
            },
        );
        let dock_snapshot = snapshot(&state);
        assert!(dock_snapshot
            .windows
            .iter()
            .any(|window| window.id == 12 && window.dock));
        assert!(dock_snapshot
            .workspaces
            .iter()
            .any(|workspace| workspace.monitor == "DP-1"
                && workspace.id == 2
                && workspace.windows == 2));
        assert_eq!(initial_snapshot.active_workspace, 2);
    }

    #[test]
    fn dock_strut_reserves_top_edge_from_workarea() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            focused: true,
            active_workspace: 1,
        };
        let strut = DockStrut {
            top: 48,
            top_start_x: 0,
            top_end_x: 1919,
            ..Default::default()
        };
        let docks = BTreeMap::from([(99, strut)]);
        let area = monitor_workarea(&monitor, &docks, 1920, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (0, 48, 1920, 1032)
        );
    }

    #[test]
    fn adjacent_monitor_local_top_struts_reserve_each_monitor_independently() {
        let left = MonitorInfo {
            name: "MRX-LEFT".into(),
            x: 0,
            y: 0,
            width: 960,
            height: 1080,
            focused: true,
            active_workspace: 1,
        };
        let right = MonitorInfo {
            name: "MRX-RIGHT".into(),
            x: 960,
            y: 0,
            width: 960,
            height: 1080,
            focused: false,
            active_workspace: 1,
        };
        let docks = BTreeMap::from([
            (
                1,
                DockStrut {
                    top: 76,
                    top_start_x: 0,
                    top_end_x: 959,
                    ..Default::default()
                },
            ),
            (
                2,
                DockStrut {
                    top: 76,
                    top_start_x: 960,
                    top_end_x: 1919,
                    ..Default::default()
                },
            ),
        ]);
        let left_area = monitor_workarea(&left, &docks, 1920, 1080);
        let right_area = monitor_workarea(&right, &docks, 1920, 1080);
        assert_eq!(
            (left_area.x, left_area.y, left_area.width, left_area.height),
            (0, 76, 960, 1004)
        );
        assert_eq!(
            (
                right_area.x,
                right_area.y,
                right_area.width,
                right_area.height
            ),
            (960, 76, 960, 1004)
        );
    }

    #[test]
    fn multiple_docks_on_same_and_intersecting_edges_use_maximum_reservations() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            focused: true,
            active_workspace: 1,
        };
        let docks = BTreeMap::from([
            (
                1,
                DockStrut {
                    top: 48,
                    top_start_x: 0,
                    top_end_x: 1919,
                    ..Default::default()
                },
            ),
            (
                2,
                DockStrut {
                    top: 64,
                    top_start_x: 0,
                    top_end_x: 1919,
                    ..Default::default()
                },
            ),
            (
                3,
                DockStrut {
                    left: 72,
                    left_start_y: 0,
                    left_end_y: 1079,
                    ..Default::default()
                },
            ),
            (
                4,
                DockStrut {
                    left: 56,
                    left_start_y: 0,
                    left_end_y: 1079,
                    ..Default::default()
                },
            ),
        ]);
        let area = monitor_workarea(&monitor, &docks, 1920, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (72, 64, 1848, 1016)
        );
    }

    #[test]
    fn mixed_resolution_monitor_applies_only_intersecting_edge_struts() {
        let monitor = MonitorInfo {
            name: "HDMI-1".into(),
            x: 1920,
            y: 0,
            width: 1280,
            height: 1080,
            focused: false,
            active_workspace: 1,
        };
        let docks = BTreeMap::from([
            (
                1,
                DockStrut {
                    top: 48,
                    top_start_x: 0,
                    top_end_x: 3199,
                    ..Default::default()
                },
            ),
            (
                2,
                DockStrut {
                    bottom: 40,
                    bottom_start_x: 1920,
                    bottom_end_x: 3199,
                    ..Default::default()
                },
            ),
            (
                3,
                DockStrut {
                    left: 72,
                    left_start_y: 0,
                    left_end_y: 1079,
                    ..Default::default()
                },
            ),
            (
                4,
                DockStrut {
                    right: 80,
                    right_start_y: 0,
                    right_end_y: 1079,
                    ..Default::default()
                },
            ),
        ]);
        let area = monitor_workarea(&monitor, &docks, 3200, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (1920, 48, 1200, 992)
        );
    }

    #[test]
    fn right_and_bottom_struts_use_root_edge_distances() {
        let monitor = MonitorInfo {
            name: "DP-2".into(),
            x: 1280,
            y: 0,
            width: 640,
            height: 1080,
            focused: false,
            active_workspace: 1,
        };
        let strut = DockStrut {
            right: 100,
            bottom: 80,
            right_start_y: 0,
            right_end_y: 1079,
            bottom_start_x: 0,
            bottom_end_x: 1919,
            ..Default::default()
        };
        let area = monitor_workarea(&monitor, &BTreeMap::from([(2, strut)]), 1920, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (1280, 0, 540, 1000)
        );
    }

    #[test]
    fn right_strut_does_not_shrink_non_intersecting_left_monitor() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 1280,
            height: 720,
            focused: true,
            active_workspace: 1,
        };
        let strut = DockStrut {
            right: 100,
            right_start_y: 0,
            right_end_y: 719,
            ..Default::default()
        };
        let area = monitor_workarea(&monitor, &BTreeMap::from([(3, strut)]), 1920, 1080);
        assert_eq!((area.x, area.y, area.width, area.height), (0, 0, 1280, 720));
    }

    #[test]
    fn dock_strut_is_ignored_when_partial_range_misses_monitor() {
        let monitor = MonitorInfo {
            name: "HDMI-1".into(),
            x: 1920,
            y: 0,
            width: 1280,
            height: 720,
            focused: false,
            active_workspace: 1,
        };
        let strut = DockStrut {
            top: 50,
            top_start_x: 0,
            top_end_x: 1000,
            ..Default::default()
        };
        let docks = BTreeMap::from([(100, strut)]);
        let area = monitor_workarea(&monitor, &docks, 3200, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (1920, 0, 1280, 720)
        );
    }

    #[test]
    fn oversized_dock_struts_never_make_empty_workareas() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 100,
            height: 80,
            focused: true,
            active_workspace: 1,
        };
        let strut = DockStrut {
            left: 500,
            top: 500,
            right: 500,
            bottom: 500,
            ..Default::default()
        };
        let area = monitor_workarea(&monitor, &BTreeMap::from([(1, strut)]), 100, 80);
        assert!(area.width >= 1 && area.height >= 1);
    }

    #[test]
    fn ewmh_maximize_axes_preserve_unrequested_geometry() {
        let original = mrx_core::layout::Rect {
            x: 120,
            y: 90,
            width: 800,
            height: 600,
        };
        let workarea = mrx_core::layout::Rect {
            x: 0,
            y: 48,
            width: 1920,
            height: 1032,
        };
        let horizontal = maximized_rect(original, workarea, true, false);
        assert_eq!(
            (
                horizontal.x,
                horizontal.y,
                horizontal.width,
                horizontal.height
            ),
            (0, 90, 1920, 600)
        );
        let vertical = maximized_rect(original, workarea, false, true);
        assert_eq!(
            (vertical.x, vertical.y, vertical.width, vertical.height),
            (120, 48, 800, 1032)
        );
        let both = maximized_rect(original, workarea, true, true);
        assert_eq!(both, workarea);
        let restored = maximized_rect(original, workarea, false, false);
        assert_eq!(restored, original);
    }

    #[test]
    fn empty_monitor_registry_is_safe() {
        assert_eq!(monitor_for_geometry(&[], 0, 0, 800, 600), "");
    }
}

#[cfg(test)]
mod input_and_stacking_tests {
    #[test]
    fn locker_is_restarted_only_while_locked_and_not_in_a_tight_loop() {
        use std::time::Duration;
        assert!(crate::locker::should_restart_locker(
            true,
            Duration::from_secs(2)
        ));
        assert!(!crate::locker::should_restart_locker(
            false,
            Duration::from_secs(2)
        ));
        assert!(!crate::locker::should_restart_locker(
            true,
            Duration::from_millis(100)
        ));
    }
    use super::*;

    #[test]
    fn wm_class_prefers_the_class_over_the_instance() {
        assert_eq!(
            crate::window::parse_wm_class(b"alacritty\0Alacritty\0"),
            "Alacritty"
        );
        assert_eq!(crate::window::parse_wm_class(b"kitty\0kitty\0"), "kitty");
        assert_eq!(
            crate::window::parse_wm_class(b"only-instance\0"),
            "only-instance"
        );
        assert_eq!(crate::window::parse_wm_class(b""), "");
    }

    #[test]
    fn stacking_puts_floating_over_tiled_and_docks_over_both() {
        let mut state = State::default();
        let add = |state: &mut State, id: u32, floating: bool, dock: bool| {
            state.clients.insert(
                id,
                WindowInfo {
                    id,
                    floating,
                    dock,
                    ..Default::default()
                },
            );
            state.client_order.push(id);
        };
        add(&mut state, 1, true, true);
        add(&mut state, 2, true, false);
        add(&mut state, 3, false, false);
        assert_eq!(crate::layout::stacking_order(&state), vec![3, 2, 1]);
        state.client_order.retain(|id| *id != 3);
        state.client_order.push(3);
        assert_eq!(crate::layout::stacking_order(&state), vec![3, 2, 1]);
    }

    #[test]
    fn raising_a_window_puts_it_last_within_its_layer() {
        let mut state = State::default();
        for id in [10u32, 11, 12] {
            state.clients.insert(
                id,
                WindowInfo {
                    id,
                    ..Default::default()
                },
            );
            state.client_order.push(id);
        }
        state.client_order.retain(|id| *id != 10);
        state.client_order.push(10);
        assert_eq!(crate::layout::stacking_order(&state), vec![11, 12, 10]);
    }
}
