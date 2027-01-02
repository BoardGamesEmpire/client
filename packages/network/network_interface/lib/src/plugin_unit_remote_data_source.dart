import 'package:models/domain.dart';

import 'package:network_interface/src/plugin_refusal.dart';
import 'package:network_interface/src/plugin_remote_data_source.dart';
import 'package:network_interface/src/plugin_remote_exception.dart';

/// Remote data source for what one unit decides about a plugin: the server,
/// a household or the signed-in user (#237, #1241).
///
/// Nothing here has a local copy: a page reads through this every time it
/// opens, and every change goes straight to the server.
///
/// Implementations run over a **per-server** authenticated transport, as
/// [PluginRemoteDataSource]'s do.
///
/// ## Wire contract
///
/// Backend `libs/api/plugin`, all under the `api` global prefix:
///
/// | Unit | Settings |
/// |---|---|
/// | [PluginServerUnit] | `/api/plugins/:slug/settings` |
/// | [PluginHouseholdUnit] | `/api/households/:id/plugins/:slug/settings` |
/// | [PluginUserUnit] | `/api/users/me/plugins/:slug/settings` |
///
/// [fetchSettings] is a `GET`, which answers `{ schema, required?, config,
/// outboundHosts?, secrets }`. [saveSettings] is a `PATCH` of `{ config?,
/// secrets? }`, and answers the unit's database row, which nothing reads.
///
/// ## Failure classification
///
/// As [PluginRemoteDataSource] files them, on routes that name one plugin.
abstract class PluginUnitRemoteDataSource {
  /// The settings of [unit] for the plugin [slug], or null when the plugin
  /// has no settings for that kind of unit.
  Future<PluginSettings?> fetchSettings(PluginUnit unit, String slug);

  /// Saves [write], which must carry a document, secrets or both: one with
  /// neither throws [ArgumentError].
  ///
  /// Throws [PluginRefusedException], among others with
  /// [PluginRefusalCode.settingsInvalid] and its settings issues.
  Future<void> saveSettings(
    PluginUnit unit,
    String slug,
    PluginSettingsWrite write,
  );
}
