# Rice Shell test infrastructure report

**Latest phase 2 status:** PASS — 445/445 tests, no failures/errors/skips in two consecutive final full runs.

## Scope and observed runs

Branch: `local/rice-live`. Existing dirty working tree retained. No commit, reset, checkout, desktop restart, or GPU benchmark performed.

| Run | Tests | Failures | Errors | Duration |
|---|---:|---:|---:|---:|
| Original full suite | 398 | 58 | 7 | 66.924 s |
| First repaired full suite | 404 | 18 | 1 | 79.035 s |
| Smoke (initial) | 27 | 0 | 0 | 7.720 s |
| Final full suite | 406 | 15 | 1 | 86.162 s |
| Final smoke | 29 | 0 | 0 | 7.819 s |

Targeted notification, carousel, modal and theme group: 32/32. Matugen, Action Menu, screenshot, Wi-Fi and allocator group: 39/39. Matrix: 24/24 cases, 11 rendered outputs each. The larger count includes five previously blocked Action Menu tests and one added allocator regression.

## Root causes and repair

- System Quickshell was built against Qt 6.12.0, installed Qt is 6.12.1. The locally rebuilt 0.3.2 binary passes its compatibility check. The runner pins the compatible real binary before tests override HOME. Native plugins cannot be loaded simply by invoking qml6.
- Wallpaper fixtures used a former localized directory. Updated scratch XDG paths and retained reserved-character / Unicode / symlink / cache assertions.
- Palette preview accepted malformed primary color when the fixed dark focus accent bypassed candidate use. Added explicit input validation; existing negative test now passes.
- Matugen inputs are template source, not TOML/JSON before rendering. Added current real renderer matrix and retained ordinary file syntax validation; native colors intentionally adapt while dark primary and fixed focus remain stable. Cache assertions now test unchanged mtime on repeat of the same input.
- Updated native mocks for notification routing/retirement, service timing JS, modal clipboard/connectivity ownership, presentation gating and startup allocator overrides. Updated intentional screenshot/geometry/theme expectations.

## Baseline failure inventory

| Baseline result | Classification | First repaired full suite |
|---|---|---|
| ERROR: setUpClass (test_action_menu_motion.ActionMenuMotionTests) | Missing QML dependency / runtime / fixture | No matching failure reported |
| ERROR: setUpClass (test_dashboard_motion.DashboardMotionTests) | Missing QML dependency / runtime / fixture | Remaining |
| ERROR: test_nonempty_corrupt_cache_with_preserved_mtime_is_regenerated (test_wallpaper_helpers.ThumbnailTests.test_nonempty_corrupt_cache_with_preserved_mtime_is_regenerated) | Fixture path / environment | No matching failure reported |
| ERROR: test_source_change_with_preserved_mtime_refreshes_thumbnail (test_wallpaper_helpers.ThumbnailTests.test_source_change_with_preserved_mtime_refreshes_thumbnail) | Fixture path / environment | No matching failure reported |
| ERROR: test_source_changed_during_render_is_refreshed_next_run (test_wallpaper_helpers.ThumbnailTests.test_source_changed_during_render_is_refreshed_next_run) | Fixture path / environment | No matching failure reported |
| ERROR: test_symlink_target_change_with_preserved_mtime_refreshes_thumbnail (test_wallpaper_helpers.ThumbnailTests.test_symlink_target_change_with_preserved_mtime_refreshes_thumbnail) | Fixture path / environment | No matching failure reported |
| ERROR: test_validated_warm_cache_needs_no_magick_but_legacy_cache_does (test_wallpaper_helpers.ThumbnailTests.test_validated_warm_cache_needs_no_magick_but_legacy_cache_does) | Fixture path / environment | No matching failure reported |
| FAIL: test_folder_and_thumbnail_urls_preserve_reserved_directory_characters (test_carousel.ApplyStateTests.test_folder_and_thumbnail_urls_preserve_reserved_directory_characters) | Fixture path / environment | No matching failure reported |
| FAIL: test_failure_invalid_json_and_missing_roles_have_no_preview (test_carousel.PreviewHelperTests.test_failure_invalid_json_and_missing_roles_have_no_preview) (output='{"colors": {"primary": {"dark": {"color": "red"}}, "secondary": {"dark": {"color": "red"}}, "tertiary": {"dark": {"color": "red"}}, "surface": {"dark": {"color": "red"}}, "on_surface": {"dark": {"color": "red"}}}}', status=0) | Application input validation bug | No matching failure reported |
| FAIL: test_isolated_command_and_current_matugen_json (test_carousel.PreviewHelperTests.test_isolated_command_and_current_matugen_json) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_symlinked_wallpaper_and_library_root (test_carousel.ThumbnailEnumerationTests.test_symlinked_wallpaper_and_library_root) (linked_root=False) | Fixture path / environment | No matching failure reported |
| FAIL: test_symlinked_wallpaper_and_library_root (test_carousel.ThumbnailEnumerationTests.test_symlinked_wallpaper_and_library_root) (linked_root=True) | Fixture path / environment | No matching failure reported |
| FAIL: test_connectivity_center_routes_network_pages (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_connectivity_center_routes_network_pages) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_dashboard_qml_anchoring_and_shape (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_dashboard_qml_anchoring_and_shape) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_desktop_controls_brightness_hardening (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_desktop_controls_brightness_hardening) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_dynamic_island_media_capsule (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_dynamic_island_media_capsule) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_notification_history_records_updates_restores_and_clears (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_notification_history_records_updates_restores_and_clears) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_osd_volume_layout_refinements (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_osd_volume_layout_refinements) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_player_card_loads_and_disables_seek_without_duration_or_capability (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_player_card_loads_and_disables_seek_without_duration_or_capability) | Missing QML dependency / runtime / fixture | Remaining |
| FAIL: test_quick_setting_slider_native_pointer_keyboard_and_amplification (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_quick_setting_slider_native_pointer_keyboard_and_amplification) | Missing QML dependency / runtime / fixture | Remaining |
| FAIL: test_quick_settings_brightness_drag_keeps_last_value (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_quick_settings_brightness_drag_keeps_last_value) | Missing QML dependency / runtime / fixture | Remaining |
| FAIL: test_quick_settings_controls (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_quick_settings_controls) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_segmented_bar_islands (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_segmented_bar_islands) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_system_telemetry_view (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_system_telemetry_view) | Outdated source / behavior expectation (subject to further verification) | Remaining |
| FAIL: test_native_system_recovers_from_corrupt_telemetry (test_dashboard_control_center.TelemetryScriptTest.test_native_system_recovers_from_corrupt_telemetry) | Telemetry ownership and UI fixture migration | Remaining |
| FAIL: test_native_system_view_marks_stalled_stream_stale (test_dashboard_control_center.TelemetryScriptTest.test_native_system_view_marks_stalled_stream_stale) | Telemetry ownership and UI fixture migration | Remaining |
| FAIL: test_native_system_view_recovers_after_exit_and_keeps_partial_snapshot_live (test_dashboard_control_center.TelemetryScriptTest.test_native_system_view_recovers_after_exit_and_keeps_partial_snapshot_live) | Telemetry ownership and UI fixture migration | Remaining |
| FAIL: test_native_system_view_streams_and_stops_when_hidden (test_dashboard_control_center.TelemetryScriptTest.test_native_system_view_streams_and_stops_when_hidden) | Telemetry ownership and UI fixture migration | Remaining |
| FAIL: test_player_keeps_native_controls_seek_and_bounded_artwork (test_dashboard_home_redesign.DashboardHomeRedesignTests.test_player_keeps_native_controls_seek_and_bounded_artwork) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_real_pages_keep_partial_telemetry_and_notification_states (test_dashboard_status_pages_redesign.DashboardStatusPagesRedesignTests.test_real_pages_keep_partial_telemetry_and_notification_states) | Telemetry ownership and UI fixture migration | Remaining |
| FAIL: test_config_requires_the_running_commit_and_native_api (test_hymission.HyMissionTests.test_config_requires_the_running_commit_and_native_api) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_feedback_only_appears_on_focused_monitor (test_island_monitor_dispatch.IslandMonitorDispatchTest.test_feedback_only_appears_on_focused_monitor) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_dashboard_geometry_fits_logical_viewports_and_scales (test_island_state.IslandStateTests.test_dashboard_geometry_fits_logical_viewports_and_scales) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_state_priority_and_rest_geometry (test_island_state.IslandStateTests.test_state_priority_and_rest_geometry) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_rice_clients_render_in_both_modes (test_matugen_cache.MatugenClientTemplatesTest.test_rice_clients_render_in_both_modes) (mode='dark') | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_rice_clients_render_in_both_modes (test_matugen_cache.MatugenClientTemplatesTest.test_rice_clients_render_in_both_modes) (mode='light') | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_one_interactive_modal_and_explicit_same_target_toggle (test_modal_ownership.ModalOwnershipTest.test_one_interactive_modal_and_explicit_same_target_toggle) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_both_surfaces_request_actions_once (test_notification_actions.NotificationActionTests.test_both_surfaces_request_actions_once) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_history_list_and_clear_all (test_notification_center.NotificationCenterTest.test_history_list_and_clear_all) | Missing QML dependency / runtime / fixture | Remaining |
| FAIL: test_real_dbus_server_tracking_expiration_and_reload (test_notification_dbus_integration.NotificationDbusIntegrationTest.test_real_dbus_server_tracking_expiration_and_reload) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_closed_notification_releases_timer (test_notifications_lifecycle.NotificationLifecycleTest.test_closed_notification_releases_timer) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_expire_timeout_is_milliseconds_and_destroys_timer_once (test_notifications_lifecycle.NotificationLifecycleTest.test_expire_timeout_is_milliseconds_and_destroys_timer_once) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_received_notification_is_tracked_and_respects_dnd (test_notifications_lifecycle.NotificationLifecycleTest.test_received_notification_is_tracked_and_respects_dnd) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_reload_preserves_old_notification_without_reopening_popup (test_notifications_lifecycle.NotificationLifecycleTest.test_reload_preserves_old_notification_without_reopening_popup) | Stale mock / fixture contract | No matching failure reported |
| FAIL: test_initial_alias_for_linked_root_and_external_image (test_qml_input.QmlInputTests.test_initial_alias_for_linked_root_and_external_image) (linked_root=True) | Fixture path / environment | No matching failure reported |
| FAIL: test_initial_alias_for_linked_root_and_external_image (test_qml_input.QmlInputTests.test_initial_alias_for_linked_root_and_external_image) (linked_root=False) | Fixture path / environment | No matching failure reported |
| FAIL: test_native_blank_card_drag_and_escape (test_qml_input.QmlInputTests.test_native_blank_card_drag_and_escape) | Missing QML dependency / runtime / fixture | Remaining |
| FAIL: test_fullscreen_binding_stays_separate (test_screenshot_workflow.ScreenshotWorkflowTests.test_fullscreen_binding_stays_separate) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_region_script_has_cancel_and_cleanup_guards (test_screenshot_workflow.ScreenshotWorkflowTests.test_region_script_has_cancel_and_cleanup_guards) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_missing_initial_file_uses_dark_fallback (test_theme_token_validation.ThemeTokenValidationTest.test_missing_initial_file_uses_dark_fallback) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_animated_image_uses_only_first_frame (test_wallpaper_helpers.ThumbnailTests.test_animated_image_uses_only_first_frame) | Fixture path / environment | No matching failure reported |
| FAIL: test_corrupt_first_image_does_not_stop_remaining_images (test_wallpaper_helpers.ThumbnailTests.test_corrupt_first_image_does_not_stop_remaining_images) | Fixture path / environment | No matching failure reported |
| FAIL: test_directory_at_thumbnail_path_is_not_announced_or_written_into (test_wallpaper_helpers.ThumbnailTests.test_directory_at_thumbnail_path_is_not_announced_or_written_into) | Fixture path / environment | No matching failure reported |
| FAIL: test_directory_enumeration_failure_is_reported (test_wallpaper_helpers.ThumbnailTests.test_directory_enumeration_failure_is_reported) | Fixture path / environment | No matching failure reported |
| FAIL: test_empty_cached_thumbnail_is_regenerated (test_wallpaper_helpers.ThumbnailTests.test_empty_cached_thumbnail_is_regenerated) | Fixture path / environment | No matching failure reported |
| FAIL: test_failed_refresh_keeps_old_thumbnail_and_removes_temporary (test_wallpaper_helpers.ThumbnailTests.test_failed_refresh_keeps_old_thumbnail_and_removes_temporary) | Fixture path / environment | No matching failure reported |
| FAIL: test_literal_image_names_are_not_magick_patterns (test_wallpaper_helpers.ThumbnailTests.test_literal_image_names_are_not_magick_patterns) | Fixture path / environment | No matching failure reported |
| FAIL: test_notifications_include_valid_cold_and_cached_thumbnails (test_wallpaper_helpers.ThumbnailTests.test_notifications_include_valid_cold_and_cached_thumbnails) | Fixture path / environment | No matching failure reported |
| FAIL: test_notifying_reader_waits_for_existing_cache_writer (test_wallpaper_helpers.ThumbnailTests.test_notifying_reader_waits_for_existing_cache_writer) | Fixture path / environment | No matching failure reported |
| FAIL: test_sidecar_update_failure_does_not_notify_or_keep_old_record (test_wallpaper_helpers.ThumbnailTests.test_sidecar_update_failure_does_not_notify_or_keep_old_record) | Fixture path / environment | No matching failure reported |
| FAIL: test_spaces_unicode_long_names_and_qml_keys (test_wallpaper_helpers.ThumbnailTests.test_spaces_unicode_long_names_and_qml_keys) | Fixture path / environment | No matching failure reported |
| FAIL: test_stale_refresh_and_fresh_cache_reuse (test_wallpaper_helpers.ThumbnailTests.test_stale_refresh_and_fresh_cache_reuse) | Fixture path / environment | No matching failure reported |
| FAIL: test_connection_and_available_networks_are_separate_and_identity_based (test_wifi_drawer_redesign.WifiDrawerRedesignTests.test_connection_and_available_networks_are_separate_and_identity_based) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_password_flow_only_submits_supported_psks_and_clears_secret (test_wifi_drawer_redesign.WifiDrawerRedesignTests.test_password_flow_only_submits_supported_psks_and_clears_secret) | Outdated source / behavior expectation (subject to further verification) | No matching failure reported |
| FAIL: test_click_scroll_special_workspace_and_monitor_hotplug (test_workspaces_monitor_routing.WorkspacesMonitorRoutingTest.test_click_scroll_special_workspace_and_monitor_hotplug) | Missing QML dependency / runtime / fixture | Remaining |

## Remaining issues / limitations

The first repaired full suite is not green. Dashboard motion setup remains blocked by a missing material import; other remaining failures require fixture or assertion migration and verification. Offscreen tests do not establish native compositor, GPU or visual performance acceptance. No hardware-dependent tests were treated as passing based only on offscreen execution.

## Reproduction

```sh
python3 tests/run_tests.py smoke
python3 tests/run_tests.py full
python3 tests/check_palette_matrix.py --no-desktop
```

Raw logs from this session: `/tmp/rice-tests.zH6a2B/{before,after,smoke,matrix,targeted2,targeted3}.log` (temporary; may disappear after reboot). See docs/DEVELOPMENT.md for dependencies and runtime selection.

## Modified files (task-owned changes)

- config/quickshell/wallpaper-switcher/preview-palette.py
- docs/DEVELOPMENT.md
- tests/check_palette_matrix.py, tests/run_tests.py, tests/validate.py
- tests/test_action_menu_motion.py, tests/test_autostart_ownership.py, tests/test_carousel.py, tests/test_dashboard_control_center.py, tests/test_dashboard_home_redesign.py, tests/test_hymission.py, tests/test_island_monitor_dispatch.py, tests/test_island_state.py, tests/test_matugen_cache.py, tests/test_modal_ownership.py, tests/test_notification_actions.py, tests/test_notification_dbus_integration.py, tests/test_notifications_lifecycle.py, tests/test_qml_input.py, tests/test_screenshot_workflow.py, tests/test_theme_token_validation.py, tests/test_wallpaper_helpers.py, tests/test_wifi_drawer_redesign.py

## Phase 1 verification and unresolved inventory (historical)

The final full suite reported 406 tests, 15 failures and 1 error; 49 fewer failure/error records than baseline (75.4% reduction). The syntax and 24-case Matugen stages passed; the full command still returns nonzero. Counts include subtest and setup failure records, so do not infer exact passing-method totals by subtraction. The three service-owned telemetry recovery/watchdog tests now pass (6.576 s targeted run), and the two new GlassSurface checks pass (0.145 s). The latter verify shader packages and the no-wallpaper fallback, not hardware rendering. Horizontal center is now asserted at every sampled Island layer state. No test was removed or newly marked skipped to suppress failures.

Remaining records (not fixed or certified):

- ERROR: setUpClass (test_dashboard_motion.DashboardMotionTests)
- FAIL: test_connectivity_center_routes_network_pages (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_connectivity_center_routes_network_pages)
- FAIL: test_dashboard_qml_anchoring_and_shape (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_dashboard_qml_anchoring_and_shape)
- FAIL: test_dynamic_island_media_capsule (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_dynamic_island_media_capsule)
- FAIL: test_osd_volume_layout_refinements (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_osd_volume_layout_refinements)
- FAIL: test_player_card_loads_and_disables_seek_without_duration_or_capability (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_player_card_loads_and_disables_seek_without_duration_or_capability)
- FAIL: test_quick_setting_slider_native_pointer_keyboard_and_amplification (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_quick_setting_slider_native_pointer_keyboard_and_amplification)
- FAIL: test_quick_settings_brightness_drag_keeps_last_value (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_quick_settings_brightness_drag_keeps_last_value)
- FAIL: test_quick_settings_controls (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_quick_settings_controls)
- FAIL: test_segmented_bar_islands (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_segmented_bar_islands)
- FAIL: test_system_telemetry_view (test_dashboard_control_center.DynamicIslandDashboardArchitectureTest.test_system_telemetry_view)
- FAIL: test_native_system_view_streams_and_stops_when_hidden (test_dashboard_control_center.TelemetryScriptTest.test_native_system_view_streams_and_stops_when_hidden)
- FAIL: test_real_pages_keep_partial_telemetry_and_notification_states (test_dashboard_status_pages_redesign.DashboardStatusPagesRedesignTests.test_real_pages_keep_partial_telemetry_and_notification_states)
- FAIL: test_history_list_and_clear_all (test_notification_center.NotificationCenterTest.test_history_list_and_clear_all)
- FAIL: test_native_blank_card_drag_and_escape (test_qml_input.QmlInputTests.test_native_blank_card_drag_and_escape)
- FAIL: test_click_scroll_special_workspace_and_monitor_hotplug (test_workspaces_monitor_routing.WorkspacesMonitorRoutingTest.test_click_scroll_special_workspace_and_monitor_hotplug)

### Remaining work

- Dashboard motion: native Qt harness needs a current material dependency tree and adaptation to the current Island surface; setup failure blocks its test methods.
- Dashboard control center: some static contracts still expect older widget IDs, handlers, layout or service ownership; player/slider/brightness harnesses need current material components and mock properties. Verify semantics before changing assertions.
- System view/status pages: migrate old view-owned telemetry expectations to singleton ownership and the current layout, including process polling when loaded and persistent summary history.
- Notification center and workspace routing: generic Qt launcher cannot load Quickshell core plugin; run actual components in compatible isolated Quickshell with proper dependencies.
- Wallpaper picker native pointer: fixture omits inline PickerButton; retain real pointer/keyboard behavior while restoring that dependency.
- Complete explicit unit/integration/native-Wayland/performance separation remains outstanding. Existing full/smoke entry points are functional; physical performance verification was not performed. See the existing idle, glass and memory optimization reports for benchmark reproduction.

Additional files/changes: tests/test_glass_resources.py, tests/test_island_layer_height.py; final raw log: /tmp/rice-tests.zH6a2B/final.log. Scoped git diff --check returned 0.

Final expanded smoke suite: 29 tests, all passed in 7.819 s; log /tmp/rice-tests.zH6a2B/smoke-final.log.

## Phase 2 — completing the remaining repairs (2026-12-09)

The preceding inventory is historical. Phase 2 started at 406 executed tests,
15 failures and one class setup error. The remaining failures were investigated
against the current working tree (not an older Git revision). No production
QML, native plugin, launcher, shader, service or configuration file was edited
in this phase.

| Previous failure | Root cause and repair |
| --- | --- |
| DashboardMotionTests setup | Outdated scratch dependency tree and Window adaptation. Copy the actual material, theme bindings, shape/spring, glass and notification banner components; mock only hardware/service data and adapt the Wayland boundary. The entire previously blocked class executes. |
| Connectivity routes | Dashboard and connectivity menus now have separate ownership; check actual page and service routes. |
| Dashboard anchoring/shape | Current content is 1040×552, uses the retained layer and centered local projection; verify real current anchoring and geometry. |
| Media capsule | Old inline control/label contracts no longer match lazy media controls and track identity; verify current IDs, seek offsets and backend actions. |
| OSD layout | OSD remains inline while media is expanded; standalone OSD still clamps visual fill but preserves amplification. |
| PlayerCard | Missing current material and player properties prevented QML loading; actual card and QTest interaction restored. |
| QuickSettingSlider pointer/keyboard | Missing shared material/action dependencies; restore them and keep native QTest input and value checks. |
| Brightness drag | Stale backend/adapter mocks and old property names; verify blocked hotspot Wi-Fi toggle, real slider signal, coalesced writes 90%, 66% and final commit after unload. |
| Quick Settings | Intentional tile count and new Audio request contracts; current actions and service routing checked. |
| Segmented islands | Obsolete component IDs and projection assumptions; current shape and ownership checked. |
| System telemetry view | Summary now owned by singleton with persistent history, process views counted separately; assert current service contract. |
| System stream when hidden | Old test assumed summary should stop when page unloads. Summary remains live; instrument actual process-reader starts to prove idle polling is zero, stops on unload, restarts on reopen, and summary history is retained. |
| Dashboard status pages | Real current page/material/service fixtures, fixed readonly DND setup through setDndEnabled(), actual data flow and null samples, responsive grid, notification empty/populated/clear. |
| Notification Center | Generic qml6 cannot load Quickshell core plugin; use compatible native Quickshell, scratch runtime/state and actual components. |
| Wallpaper picker | Missing inline PickerButton, imports and material data; restore dependency and preserve pointer drag, keyboard Escape and rebuild checks. |
| Workspace routing | Generic Qt launcher and stale component mocks; native Quickshell with isolated state and fake monitor/workspace data; verify click/scroll/special workspace/hotplug. |

Additional regression coverage: the DashboardMotion class runs 39 methods
(38 restored plus a new horizontal-centering test across open, close, reversal
and sidecar offset). The tests exercise the actual spring, stable content
geometry, reveal translation/fade, retained layer, input release, drawer
lifecycle, notification card stack and action sanitization, inline OSD, hover,
media fallback and keyboard/pointer interactions. Media seek now checks the
real handle travel, zero backend commits before release and exactly one final
commit matching the preview. The banner stack checks independent card sizing
(104 px), retirement/fade and active-input ownership rather than asserting
that a notification resizes the obsolete single capsule. Dashboard Home
unload checks complement the separate two-frame loading gate test.

Targeted runs: first nine control-center tests passed; four native
notification/workspace/wallpaper tests passed; both status/brightness tests
passed; instrumented polling test passed; final motion run 39/39 in 33.403s.
Motion evidence JSON and raw stderr are in the temporary run directory.
No failure was suppressed with a new skip or expected-failure marker.

Phase 2 files: tests/qml_fixture.py, tests/test_dashboard_motion.py,
tests/test_dashboard_control_center.py, tests/test_dashboard_status_pages_redesign.py,
tests/test_notification_center.py, tests/test_workspaces_monitor_routing.py,
tests/test_qml_input.py, tests/run_tests.py, tests/suite_profiles.py,
tests/check_native_compositor.py, docs/DEVELOPMENT.md, this report.

The runner partitions all 445 discovered methods into 53 unit, 380 integration,
12 session-dependent Wayland tests. The full entry point still runs every
discovered test. Separate opt-in performance (offscreen harness wall time) and
live compositor (layer geometry and modal lifecycle) profiles do not silently
substitute for hardware frame timing. Both qs and quickshell resolve to the
same Qt-compatible executable in the runner.

### Reproducibility repair

First full run: 445 tests passed, 126.191s, no skips. The second full run
executed 445 methods in 125.960s and found exactly one timing-dependent
failure: the tab entrance had opacity 0.91808 at the arbitrary 30 ms sample,
above the old 0.9 bound. This is a fixture sampling problem, not evidence of
a production animation regression. The fixture now observes the partially
visible state and records real tabEntranceProgress change notifications.
It asserts a 0.84 start, at least one intermediate value, monotonic progression,
a final value of 1, the actual translation/opacity relationship, input
threshold, and complete drawer/input release. No animation duration or
production code changed. The repaired motion class passed 39/39 in 33.435s.

Smoke: 29/29, 7.962s. Opt-in compositor check: passed on eDP-1 at 144.005 Hz.
Three real Dashboard close/reopen reversals held the same horizontal layer
projection (x=248, width=1622); each reclaimed the compact height of 198.
Open/map observations: 59.2, 71.6, 54.1 ms. Dismissal layer release: 33.2,
27.6, 27.2 ms. Compact buffer reclaim: 1283.6, 1274.9, 1263.7 ms.
These are IPC/compositor observation latencies, not GPU frame times.
The same shell PID (56973) remained healthy, NRestarts=0 and Hyprland
reported no configuration errors. No synthetic physical input or restart
was performed; the pointer/key checks are native Qt QTest fixtures.

### Phase 2 reproduction commands

Run from the repository root on the compatible Qt/Quickshell installation:

```sh
python3 tests/run_tests.py list
python3 tests/run_tests.py unit
python3 tests/run_tests.py integration
python3 tests/run_tests.py wayland
python3 tests/run_tests.py smoke
python3 tests/check_palette_matrix.py --no-desktop
python3 tests/run_tests.py full
python3 tests/run_tests.py full
python3 tests/run_tests.py performance
# Opt-in only on an idle real Hyprland session; opens and closes Dashboard:
python3 tests/run_tests.py compositor
```

The performance profile measures offscreen workload/test cost, not physical
frame intervals. Use the prior idle, Liquid Glass and memory reports for
hardware performance protocols. The native check covers one real monitor;
multi-monitor physical input, real network/backlight changes, GPU frame
pacing, memory measurements and screenshot/pixel equivalence are outside
this test repair. The singleton history check covers persistence across
page unload/reopen, not cold process restart.

### Hover dwell reproducibility

The third full run passed 445 tests in 126.233s after the tab-sampling
repair. The fourth run found a different timing race in the fixture:
a 90 ms wait before sampling a 100 ms QML Timer sometimes returned after
the timer had fired (mode already expanded). The test now waits for the
actual armed dwell/grace states and subsequent transitions, observes
the timer's start and elapsed time, verifies nominal 100/220 ms intervals
with one-frame scheduling tolerance, and checks re-entry cancels grace
even after the old expiry deadline. Notification fade observation was
also converted from a fixed 35 ms sample to an actual partial-opacity
state. Production code and timer durations remain unchanged.
The targeted motion rerun passed 39/39 in 32.863s; observed dwell,
fresh dwell after interruption, and grace were 124, 127 and 228 ms.
Separate profile execution passed unit 53/53 (0.720s) and Wayland
12/12 (12.553s).


### Final full-suite verification

| Full run | Methods | unittest duration | Result | Exit | Matugen |
| --- | ---: | ---: | --- | ---: | --- |
| 1 | 445 | 126.191s | OK | 0 | 24/24 |
| 2 | 445 | 125.960s | FAILED (failures=1) | 1 | 24/24 |
| 3 | 445 | 126.233s | OK | 0 | 24/24 |
| 4 | 445 | 126.176s | FAILED (failures=1) | 1 | 24/24 |
| 5 | 445 | 125.504s | OK | 0 | 24/24 |
| 6 | 445 | 125.034s | OK | 0 | 24/24 |

All six runs executed the same 445 distinct method IDs (39 DashboardMotion methods). Runs 5 and 6 are consecutive complete passes on the final fixture version, with no failures, errors or skips; all applicable automated tests are green.

Final motion evidence:

| Run | States | Fresh dwell | Grace | QML stderr bytes |
| --- | ---: | ---: | ---: | ---: |
| 5 | 100 | 118 ms | 229 ms | 0 |
| 6 | 100 | 127 ms | 217 ms | 0 |

Final scoped git diff --check: PASS. Live service: MainPID=56973, NRestarts=0.

Raw logs: /tmp/rice-tests.zH6a2B (temporary; may disappear after reboot). SHA-256 of final logs:

- phase2-full5.log: `a72a357ef9116cb2a340e20b799b6e3f6dd87e2efa660087a9ce53605b4e4d7a`
- phase2-full6.log: `515f2ab7f865e2abdf6d70b0e39b4cb2397e27d1d0da6ce6b99131f3d70f7f0f`

No production source edits, commits, reset, checkout, or desktop restart were performed in phase 2. Earlier performance measurements are unchanged; these results establish regression coverage on the tested environment, not universal GPU/hardware certification.
