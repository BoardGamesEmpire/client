/// Shared application shell for Board Games Empire.
///
/// Owns the bootstrap sequence (`AppBootstrapCubit` over a platform-supplied
/// `PlatformBootstrap`), the `go_router` route table (including reserved
/// deep-link paths, #10), deep-link reception/normalization and the
/// pending-link slot (#10), global uncaught-error capture (#34) with the
/// "ask each time" crash-report flow (#69) and the full review/redaction
/// surface (#76), app-level i18n — the generated `ShellLocalizations` plus
/// the active-locale seam (#33) — the shell screens (splash, bootstrap
/// failure, placeholders, not-yet-available), the settings surface with
/// its persisted theme-mode and locale controllers (#120), and the admin
/// dashboard that lists the server administration sections (#684).
///
/// Platform composition roots live in `packages/platform/*`; the apps under
/// `apps/*` are thin `main.dart` wrappers that hand a `PlatformBootstrap`
/// to `runBgeApp`.
library;

export 'l10n/shell_localizations.dart';
export 'src/admin/admin_section.dart';
export 'src/bootstrap/app_bootstrap_cubit.dart';
export 'src/bootstrap/app_bootstrap_state.dart';
export 'src/bootstrap/failure_kind.dart';
export 'src/bootstrap/local_data_in_use_error.dart';
export 'src/bootstrap/platform_bootstrap.dart';
export 'src/bootstrap/run_bge_app.dart';
export 'src/bootstrap/server_add_composition_error.dart';
export 'src/data_export/export_label_resolvers.dart';
export 'src/deep_links/deep_link_consumer.dart';
export 'src/deep_links/deep_link_failure.dart';
export 'src/deep_links/deep_link_handler.dart';
export 'src/deep_links/deep_link_normalizer.dart';
export 'src/deep_links/deep_link_redaction.dart';
export 'src/deep_links/deep_link_source.dart';
export 'src/deep_links/known_server_lookup.dart';
export 'src/deep_links/pending_deep_link_holder.dart';
export 'src/home/default_home_layout_editing.dart';
export 'src/home/default_home_page_host.dart';
export 'src/home/home_layout_editing.dart';
export 'src/home/home_layout_resolution.dart';
export 'src/home/home_layout_view.dart';
export 'src/home/home_resource_types.dart';
export 'src/home/home_section_access.dart';
export 'src/home/home_section_ids.dart';
export 'src/home/sync/home_layout_hydrate_installer.dart';
export 'src/home/sync/home_layout_hydration_status.dart';
export 'src/home/sync/home_layout_refresher.dart';
export 'src/home/sync/home_layout_saver.dart';
export 'src/home/user_home_layout_editing.dart';
export 'src/i18n/active_locale.dart';
export 'src/navigation/menu_drawer.dart';
export 'src/navigation/nav_destination.dart';
export 'src/navigation/navigation_shell.dart';
export 'src/observability/feedback_uncaught_error_reporter.dart';
export 'src/observability/global_error_hooks.dart';
export 'src/observability/shell_observability.dart';
export 'src/observability/uncaught_error_record.dart';
export 'src/router/app_router.dart';
export 'src/screens/admin_dashboard_screen.dart';
export 'src/screens/bootstrap_error_screen.dart';
export 'src/screens/feedback_flow_screen.dart';
export 'src/screens/home_customize_screen.dart';
export 'src/screens/home_menu_entry.dart';
export 'src/screens/home_screen.dart';
export 'src/screens/home_sections.dart' show HomeSection;
export 'src/screens/not_yet_available_screen.dart';
export 'src/screens/route_not_found_screen.dart';
export 'src/screens/settings_screen.dart';
export 'src/screens/shell_placeholder_screen.dart';
export 'src/screens/splash_screen.dart';
export 'src/screens/unknown_server_link_screen.dart';
export 'src/servers/registered_servers.dart';
export 'src/settings/entries/api_keys_settings_entry.dart';
export 'src/settings/entries/data_export_settings_entry.dart';
export 'src/settings/entries/home_layout_settings_entry.dart';
export 'src/settings/entries/language_settings_entry.dart';
export 'src/settings/entries/linked_accounts_settings_entry.dart';
export 'src/settings/entries/name_settings_entry.dart';
export 'src/settings/entries/privacy_policy_settings_entry.dart';
export 'src/settings/entries/privacy_settings_entry.dart';
export 'src/settings/entries/profile_settings_entry.dart';
export 'src/settings/entries/sign_in_methods_settings_entry.dart';
export 'src/settings/entries/theme_mode_settings_entry.dart';
export 'src/settings/locale_cubit.dart';
export 'src/settings/settings_entry.dart';
export 'src/settings/settings_scope.dart';
export 'src/settings/settings_section.dart';
export 'src/settings/settings_sections_builder.dart';
export 'src/settings/theme_mode_cubit.dart';
export 'src/widgets/bge_app.dart';
export 'src/widgets/build_error_view.dart';
export 'src/widgets/crash_report_prompt.dart';
export 'src/widgets/database_recovery_notice.dart';
export 'src/widgets/feedback_review_screen.dart';
export 'src/widgets/router_back_interceptor.dart';
export 'src/widgets/session_rehydrate_trigger.dart';
