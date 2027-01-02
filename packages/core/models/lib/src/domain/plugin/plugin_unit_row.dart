import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/plugin/plugin_consent.dart';
import 'package:models/src/domain/plugin/plugin_enums.dart';

part 'plugin_unit_row.freezed.dart';

/// A plugin as a household or a user finds it in their own list (#801).
///
/// Read from the server whenever the list opens and never stored on the
/// device. It says nothing of how or when the plugin was installed, which is
/// the server admins' to know.
@freezed
abstract class PluginUnitRow with _$PluginUnitRow {
  const factory PluginUnitRow({
    required String id,

    /// The install identity every plugin route is addressed by.
    required String slug,
    required PluginCategory category,
    required PluginScope scope,

    /// The Server switch, under which the unit's own sits.
    required bool serverEnabled,

    /// Whether the unit has ever switched it on.
    required bool anchored,

    /// The unit's own switch.
    required bool enabled,

    /// Where the plugin stands for the unit.
    required PluginUnitStanding standing,

    /// The manifest's name and description, in the request's language. Null
    /// when the server can't read the manifest it stored.
    String? displayName,
    String? description,

    /// The server can't read this plugin's manifest, so nothing that comes
    /// from it can be shown.
    @Default(false) bool manifestUnreadable,
  }) = _PluginUnitRow;
  const PluginUnitRow._();

  /// What to call the plugin: its name, or its slug when the manifest can't be
  /// read.
  String get label => displayName ?? slug;

  /// Whether the plugin is anything to the user whose row this is: they have
  /// switched it on before, or it asks something of them. The server lists
  /// every plugin it has, and most ask nothing of a user.
  bool get concernsUser =>
      anchored ||
      standing.consent.outstanding.any(_asksTheUnit) ||
      standing.consent.optionalOff.any(_asksTheUnit);

  static bool _asksTheUnit(PluginConsentEntry entry) =>
      entry.kind != PluginConsentKind.outstandingElsewhere;
}
