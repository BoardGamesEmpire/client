import 'package:equatable/equatable.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/api_key/risk_level.dart';
import 'package:models/src/domain/plugin/installed_plugin.dart';
import 'package:models/src/domain/plugin/plugin_enums.dart';

part 'plugin_consent.freezed.dart';

/// Where a plugin stands for one unit: the server, a household or the
/// signed-in user (#237, #801).
///
/// The server works it out on every read, and the client never stores it.
@freezed
abstract class PluginUnitStanding with _$PluginUnitStanding {
  const factory PluginUnitStanding({
    required PluginUnitState state,
    required PluginConsentStanding consent,

    /// What would keep the plugin from running here whatever the switches
    /// say. Null with nothing in the way.
    PluginDormancy? dormancy,
  }) = _PluginUnitStanding;
}

/// The permissions a unit's plugin doesn't have, and why (#237).
@freezed
abstract class PluginConsentStanding with _$PluginConsentStanding {
  const factory PluginConsentStanding({
    /// The required ones, which hold the unit in review.
    @Default(<PluginConsentEntry>[]) List<PluginConsentEntry> outstanding,

    /// The optional ones, each of which switches its feature off. One of the
    /// kind [PluginConsentKind.riskRaised] holds the unit in review too, with
    /// [outstanding] empty.
    @Default(<PluginConsentEntry>[]) List<PluginConsentEntry> optionalOff,

    /// When the unit last answered for the plugin as it is installed now.
    /// Switching it on is an answer, so null is a household or a user that has
    /// never had it on.
    DateTime? lastActAt,
  }) = _PluginConsentStanding;
  const PluginConsentStanding._();

  /// Whether anything that holds the unit in review is its own to answer. With
  /// nothing, a review waits for a server admin or a plugin update, and the
  /// unit can only wait (#801).
  bool get waitsForUnit =>
      outstanding.any(
        (entry) =>
            entry.kind != PluginConsentKind.outstandingElsewhere &&
            entry.kind != PluginConsentKind.ungrantable,
      ) ||
      optionalOff.any((entry) => entry.kind == PluginConsentKind.riskRaised);
}

/// One permission a plugin doesn't have at a unit (#237).
@freezed
abstract class PluginConsentEntry with _$PluginConsentEntry {
  const factory PluginConsentEntry({
    required String slug,
    required PluginConsentKind kind,

    /// Whether the plugin can't run whole without it.
    required bool required,

    /// Today's risk. [RiskLevel.unknown] also when the server has none, which
    /// is a permission it no longer knows.
    required RiskLevel riskLevel,

    /// Why the plugin asks, in its author's words and the request's language.
    required String reason,

    /// The name of the feature it is for, or null for the whole plugin.
    String? feature,
  }) = _PluginConsentEntry;
}

/// What a plugin asks of a unit, as it is shown before the unit answers
/// (#237).
///
/// An answer names the manifest and the language that were read, so it is sent
/// with the surface it was given on.
@freezed
abstract class PluginConsentSurface with _$PluginConsentSurface {
  const factory PluginConsentSurface({
    required String displayName,
    required String description,

    /// The version whose manifest this is.
    required String version,

    /// The checksum of that version's plugin artifact.
    required String manifestSha256,

    /// The language the server worded this in.
    required String locale,

    /// Everything the plugin asks for, in its own order, whoever decides it.
    required List<PluginRequestedPermission> permissions,
    @Default(<PluginFeature>[]) List<PluginFeature> features,

    /// Whether this is the staged update's manifest and not the one the plugin
    /// runs now.
    @Default(false) bool staged,

    /// The staged update that can be agreed to ahead of its approval. Null
    /// with none, and on the staged update's own surface.
    ({String version, String sha256})? stagedUpdate,
  }) = _PluginConsentSurface;
}

/// One permission a plugin asks for, and where its answer stands (#237).
@freezed
abstract class PluginRequestedPermission with _$PluginRequestedPermission {
  const factory PluginRequestedPermission({
    required String slug,

    /// Whether the plugin can't run whole without it.
    required bool required,

    /// Who decides it.
    required PluginConsentScope consentScope,

    /// Whether the unit this was read for is who decides it.
    required bool decidableByUnit,
    required PluginConsentDecision decision,

    /// Today's risk, which an answer sends back. [RiskLevel.unknown] also when
    /// the server has none.
    required RiskLevel riskLevel,

    /// Whether the unit allowed it while its risk was lower, so that it must
    /// be asked again.
    required bool staleRisk,

    /// Whether allowing it could ever give the plugin the permission.
    required bool grantable,

    /// Why the plugin asks, in its author's words and the request's language.
    required String reason,

    /// On a staged update's surface: whether only the update asks for it.
    @Default(false) bool stagedOnly,

    /// The name of the feature it is for, or null for the whole plugin.
    String? feature,
  }) = _PluginRequestedPermission;
  const PluginRequestedPermission._();

  /// Whether the unit can answer for it. An answer carries the risk that was
  /// shown, so one whose risk the client can't read can't be answered here.
  bool get answerable =>
      decidableByUnit && grantable && riskLevel != RiskLevel.unknown;
}

/// Whether each of a plugin's features is on for a unit, with the unit's
/// standing from the same read (#238, #801).
@freezed
abstract class PluginUnitFeatures with _$PluginUnitFeatures {
  const factory PluginUnitFeatures({
    required PluginUnitStanding standing,

    /// Whether the plugin runs for the unit at all. The permissions it lacks
    /// play no part.
    required bool served,

    /// The Server switch.
    required bool serverEnabled,
    required List<PluginFeatureState> features,
  }) = _PluginUnitFeatures;
}

/// Whether the permissions one feature needs are there, seen from a unit
/// (#238, #801).
@freezed
abstract class PluginFeatureState with _$PluginFeatureState {
  const factory PluginFeatureState({
    required String name,
    required String displayName,
    required String description,

    /// Whether every permission it needs, of those that count for the unit,
    /// is there. It says nothing of whether the plugin runs.
    required bool active,

    /// The permissions that keep it off.
    @Default(<String>[]) List<String> blockingSlugs,

    /// The permissions it needs that other units each decide for themselves,
    /// so that [active] is not the whole answer.
    @Default(<String>[]) List<String> perUnitSlugs,
  }) = _PluginFeatureState;
}

/// A unit's answer to one permission, with the risk it was shown at (#237).
final class PluginConsentAnswer extends Equatable {
  const PluginConsentAnswer({
    required this.slug,
    required this.granted,
    required this.shownRisk,
  });

  /// The answer to [permission] as it is shown.
  PluginConsentAnswer.to(
    PluginRequestedPermission permission, {
    required this.granted,
  }) : slug = permission.slug,
       shownRisk = permission.riskLevel;

  final String slug;

  /// Whether the unit allows it, and otherwise refuses it.
  final bool granted;

  /// The server refuses an answer whose risk is no longer today's.
  final RiskLevel shownRisk;

  @override
  List<Object?> get props => [slug, granted, shownRisk];
}
