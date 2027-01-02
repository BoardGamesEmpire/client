import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import 'fake_plugin_unit_remote.dart';

/// A permission the server decides and hasn't been asked about, with what a
/// test varies. With [staleRisk] it was allowed at a lower risk, and its
/// [decision] is pending again.
PluginRequestedPermission requested(
  String slug, {
  bool required = true,
  PluginConsentScope scope = PluginConsentScope.server,
  bool decidable = true,
  PluginConsentDecision decision = PluginConsentDecision.pending,
  RiskLevel risk = RiskLevel.low,
  bool staleRisk = false,
  bool grantable = true,
  bool stagedOnly = false,
  String? reason,
  String? feature,
}) => PluginRequestedPermission(
  slug: slug,
  required: required,
  consentScope: scope,
  decidableByUnit: decidable,
  decision: decision,
  riskLevel: risk,
  staleRisk: staleRisk,
  grantable: grantable,
  stagedOnly: stagedOnly,
  reason: reason ?? 'Reason for $slug',
  feature: feature,
);

/// Where a feature stands, with what a test varies.
PluginFeatureState featureState(
  String name, {
  bool active = true,
  List<String> blocking = const [],
  List<String> perUnit = const [],
}) => PluginFeatureState(
  name: name,
  displayName: 'Feature $name',
  description: 'What $name does',
  active: active,
  blockingSlugs: blocking,
  perUnitSlugs: perUnit,
);

/// What the server holds about a plugin's permissions at one unit, which a
/// test's answers change and every read answers.
///
/// Where the unit lacks a permission, the entry's kind is worked out as the
/// backend does, from the permission alone. [kinds] stands in for what it
/// can't be worked out from, such as an answer somebody else owes.
class ConsentServer {
  ConsentServer(this.permissions);

  List<PluginRequestedPermission> permissions;

  Map<String, PluginConsentKind> kinds = {};
  List<PluginFeatureState> features = [];
  String sha = 'sha-1';
  PluginUnitState state = PluginUnitState.on;
  bool served = true;
  bool serverEnabled = true;
  PluginDormancy? dormancy;

  /// When the unit last answered or switched the plugin on.
  DateTime? lastActAt;

  /// A household's or a user's settings, null for a plugin with none.
  PluginSettings? settings;

  /// What an update waiting for a server admin asks for, null with none.
  List<PluginRequestedPermission>? update;
  String updateVersion = '2.0.0';
  String updateSha = 'sha-2';

  /// Scripts [remote] to answer from here.
  void attach(FakePluginUnitRemote remote) {
    remote
      ..onFetchConsent = (() async => surface)
      ..onFetchFeatures = (() async => unitFeatures)
      ..onFetchStaged = (() async {
        if (update == null) {
          throw const PluginNotFoundException('no update', statusCode: 404);
        }
        return updateSurface;
      })
      ..onToggle = ((answer) async => record([answer]))
      ..onReview = ((answers) async => record(answers));
  }

  /// As [attach], with what only a household's or a user's page reads and
  /// sends.
  void attachUnit(FakePluginUnitRemote remote) {
    attach(remote);
    remote
      ..onFetch = (() async => settings)
      ..onSwitchOn = ((answers) async {
        record(answers);
        state = PluginUnitState.on;
      })
      ..onSwitchOff = (() async => state = PluginUnitState.off);
  }

  /// Takes the refusal of a required permission as a household's or a user's
  /// review does: it switches the plugin off.
  void declinable(FakePluginUnitRemote remote) =>
      remote.onReview = (answers) async {
        record(answers);
        if (answers.any((answer) => !answer.granted)) {
          state = PluginUnitState.off;
        }
      };

  void record(List<PluginConsentAnswer> answers) {
    lastActAt = DateTime.utc(2027);
    for (final answer in answers) {
      change(
        answer.slug,
        (permission) => permission.copyWith(
          decision: answer.granted
              ? PluginConsentDecision.granted
              : PluginConsentDecision.denied,
          staleRisk: false,
        ),
      );
    }
  }

  /// Changes the permission [slug] as the plugin asks for it now, and as the
  /// waiting update does: a unit has one answer for both.
  void change(
    String slug,
    PluginRequestedPermission Function(PluginRequestedPermission permission)
    change,
  ) {
    List<PluginRequestedPermission> changed(
      List<PluginRequestedPermission> list,
    ) => [
      for (final permission in list)
        if (permission.slug == slug) change(permission) else permission,
    ];
    permissions = changed(permissions);
    if (update case final waiting?) update = changed(waiting);
  }

  /// The waiting update becomes the version the plugin runs.
  void activate() {
    permissions = [
      for (final permission in update!) permission.copyWith(stagedOnly: false),
    ];
    sha = updateSha;
    update = null;
  }

  PluginConsentSurface get surface => PluginConsentSurface(
    displayName: 'BoardGameGeek',
    description: 'Game data from BoardGameGeek',
    features: [
      for (final feature in features)
        PluginFeature(
          name: feature.name,
          displayName: feature.displayName,
          description: feature.description,
        ),
    ],
    version: '1.2.0',
    manifestSha256: sha,
    locale: 'en',
    permissions: permissions,
    stagedUpdate: update == null
        ? null
        : (version: updateVersion, sha256: updateSha),
  );

  PluginConsentSurface get updateSurface => surface.copyWith(
    version: updateVersion,
    manifestSha256: updateSha,
    permissions: update!,
    staged: true,
    stagedUpdate: null,
  );

  PluginUnitFeatures get unitFeatures => PluginUnitFeatures(
    standing: PluginUnitStanding(
      state: state,
      consent: standing,
      dormancy: dormancy,
    ),
    served: served,
    serverEnabled: serverEnabled,
    features: features,
  );

  PluginConsentStanding get standing => PluginConsentStanding(
    outstanding: [
      for (final permission in permissions)
        if (permission.required) ?_entry(permission),
    ],
    optionalOff: [
      for (final permission in permissions)
        if (!permission.required) ?_entry(permission),
    ],
    lastActAt: lastActAt,
  );

  PluginConsentEntry? _entry(PluginRequestedPermission permission) {
    final kind = kinds[permission.slug] ?? _kind(permission);
    if (kind == null) return null;
    return PluginConsentEntry(
      slug: permission.slug,
      kind: kind,
      required: permission.required,
      riskLevel: permission.riskLevel,
      reason: permission.reason,
      feature: permission.feature,
    );
  }

  static PluginConsentKind? _kind(PluginRequestedPermission permission) {
    if (!permission.decidableByUnit) return null;
    if (permission.decision == PluginConsentDecision.denied) {
      return PluginConsentKind.refused;
    }
    if (!permission.grantable) return PluginConsentKind.ungrantable;
    if (permission.staleRisk) return PluginConsentKind.riskRaised;
    return permission.decision == PluginConsentDecision.granted
        ? null
        : PluginConsentKind.neverAsked;
  }
}
