/// The plugin rows as the server spells them (#238), its reading of a plugin
/// artifact (#236), and a unit's settings (#1241) and permissions (#237).
///
/// Explicit rather than generated, so the mapping reads only what the models
/// hold. A name this client does not know degrades to its enum's `unknown`,
/// so one odd row does not fail a list.
library;

import 'package:dio_network/src/network/json_reads.dart';
import 'package:models/domain.dart';

/// An inventory entry, from the list or from a plugin's own read, which adds
/// `features`.
InstalledPlugin installedPluginFromJson(Map<String, dynamic> json) {
  final provenance = requireObject(json['provenance'], 'provenance');
  final unit = requireObject(json['unit'], 'unit');
  final mode = requireObject(json['executionMode'], 'executionMode');
  final pendingUpdate = json['pendingUpdate'] as Map<String, dynamic>?;
  return InstalledPlugin(
    id: json['id'] as String,
    slug: json['slug'] as String,
    category: PluginCategory.fromWire(json['category'] as String),
    scope: PluginScope.fromWire(json['scope'] as String),
    version: json['version'] as String,
    enabled: json['enabled'] as bool,
    installedAt: DateTime.parse(json['installedAt'] as String),
    provenance: PluginProvenance(
      sha256: provenance['sha256'] as String,
      url: provenance['url'] as String?,
      registrySlug: provenance['registrySlug'] as String?,
    ),
    standing: _standingFromJson(unit),
    effectiveMode: PluginExecutionMode.fromWire(mode['effective'] as String),
    requestedMode: _modeOrNull(mode['requested']),
    overrideMode: _modeOrNull(mode['override']),
    notRunning: [
      for (final entry in json['notRunning'] as List? ?? const [])
        _notRunningFromJson(entry as Map<String, dynamic>),
    ],
    displayName: json['displayName'] as String?,
    description: json['description'] as String?,
    manifestUnreadable: json['manifestUnreadable'] as bool,
    restartRequired: json['restartRequired'] as bool,
    restartProcessRoles: [
      for (final role in json['restartProcessRoles'] as List)
        PluginProcessRole.fromWire(role as String),
    ],
    uninstalledAt: dateOrNull(json['uninstalledAt']),
    pendingVersion: pendingUpdate?['version'] as String?,
    features: [
      for (final feature in json['features'] as List? ?? const [])
        pluginFeatureFromJson(feature as Map<String, dynamic>),
    ],
  );
}

/// A row of a household's or a user's own list (#801).
PluginUnitRow pluginUnitRowFromJson(Map<String, dynamic> json) {
  final unit = requireObject(json['unit'], 'unit');
  return PluginUnitRow(
    id: json['id'] as String,
    slug: json['slug'] as String,
    category: PluginCategory.fromWire(json['category'] as String),
    scope: PluginScope.fromWire(json['scope'] as String),
    displayName: json['displayName'] as String?,
    description: json['description'] as String?,
    manifestUnreadable: json['manifestUnreadable'] as bool,
    serverEnabled: json['serverEnabled'] as bool,
    anchored: unit['anchored'] as bool,
    enabled: unit['enabled'] as bool,
    standing: _standingFromJson(unit),
  );
}

/// A unit's standing, which the server spreads over the object that holds it.
PluginUnitStanding _standingFromJson(Map<String, dynamic> json) {
  final consent = requireObject(json['consent'], 'consent');
  final dormancy = json['dormancy'] as String?;
  final lastActAt = consent['lastActAt'] as String?;
  return PluginUnitStanding(
    state: PluginUnitState.fromWire(json['state'] as String),
    dormancy: dormancy == null ? null : PluginDormancy.fromWire(dormancy),
    consent: PluginConsentStanding(
      outstanding: _consentEntriesFromJson(consent['outstanding']),
      optionalOff: _consentEntriesFromJson(consent['optionalOff']),
      lastActAt: lastActAt == null ? null : DateTime.parse(lastActAt),
    ),
  );
}

List<PluginConsentEntry> _consentEntriesFromJson(Object? entries) => [
  for (final entry in entries! as List)
    _consentEntryFromJson(entry as Map<String, dynamic>),
];

PluginConsentEntry _consentEntryFromJson(Map<String, dynamic> json) =>
    PluginConsentEntry(
      slug: json['slug'] as String,
      kind: PluginConsentKind.fromWire(json['kind'] as String),
      required: json['required'] as bool,
      riskLevel: RiskLevel.fromWire(json['riskLevel'] as String?),
      reason: json['reason'] as String,
      feature: json['feature'] as String?,
    );

/// What a plugin asks of a unit, from the `presentation` of the server's
/// answer (#237).
PluginConsentSurface pluginConsentSurfaceFromJson(Map<String, dynamic> body) {
  final json = requireObject(body['presentation'], 'presentation');
  final update = json['stagedUpdate'] as Map<String, dynamic>?;
  return PluginConsentSurface(
    displayName: _textOf(json, 'displayName'),
    description: _textOf(json, 'description'),
    version: json['manifestVersion'] as String,
    manifestSha256: json['manifestSha256'] as String,
    locale: json['locale'] as String,
    staged: json['source'] as String == 'staged',
    stagedUpdate: update == null
        ? null
        : (
            version: update['manifestVersion'] as String,
            sha256: update['manifestSha256'] as String,
          ),
    features: [
      for (final feature in json['features'] as List)
        PluginFeature(
          name: (feature as Map<String, dynamic>)['name'] as String,
          displayName: _textOf(feature, 'displayName'),
          description: _textOf(feature, 'description'),
        ),
    ],
    permissions: [
      for (final check in json['checks'] as List)
        _requestedPermissionFromJson(check as Map<String, dynamic>),
    ],
  );
}

PluginRequestedPermission _requestedPermissionFromJson(
  Map<String, dynamic> json,
) => PluginRequestedPermission(
  slug: json['slug'] as String,
  required: json['required'] as bool,
  consentScope: PluginConsentScope.fromWire(json['consentScope'] as String),
  feature: json['feature'] as String?,
  decidableByUnit: json['decidableByUnit'] as bool,
  decision: PluginConsentDecision.fromWire(json['decision'] as String),
  riskLevel: RiskLevel.fromWire(json['riskLevel'] as String?),
  staleRisk: json['staleRisk'] as bool,
  grantable: json['grantable'] as bool,
  stagedOnly: json['stagedOnly'] as bool,
  reason: _textOf(json, 'reason'),
);

/// The text under [field], which the server sends with the language it came
/// from.
String _textOf(Map<String, dynamic> json, String field) =>
    requireObject(json[field], field)['value'] as String;

/// A unit's features, from the `featureState` of the server's answer (#238).
PluginUnitFeatures pluginUnitFeaturesFromJson(Map<String, dynamic> body) {
  final json = requireObject(body['featureState'], 'featureState');
  return PluginUnitFeatures(
    standing: _standingFromJson(json),
    served: json['served'] as bool,
    serverEnabled: json['serverEnabled'] as bool,
    features: [
      for (final feature in json['features'] as List)
        _featureStateFromJson(feature as Map<String, dynamic>),
    ],
  );
}

PluginFeatureState _featureStateFromJson(Map<String, dynamic> json) =>
    PluginFeatureState(
      name: json['name'] as String,
      displayName: json['displayName'] as String,
      description: json['description'] as String,
      active: json['state'] as String == 'active',
      blockingSlugs: _strings(json['blockingSlugs']),
      perUnitSlugs: _strings(json['perUnitSlugs']),
    );

PluginExecutionMode? _modeOrNull(Object? name) =>
    name == null ? null : PluginExecutionMode.fromWire(name as String);

PluginNotRunning _notRunningFromJson(Map<String, dynamic> json) =>
    PluginNotRunning(
      processRole: PluginProcessRole.fromWire(json['processRole'] as String),
      code: json['code'] as String,
      message: json['message'] as String,
    );

PluginFeature pluginFeatureFromJson(Map<String, dynamic> json) => PluginFeature(
  name: json['name'] as String,
  displayName: json['displayName'] as String,
  description: json['description'] as String,
);

/// What the server says about a plugin artifact it holds: one shape, from the
/// post, the read and the advisory check alike.
PluginArtifactReview pluginArtifactReviewFromJson(Map<String, dynamic> json) {
  final artifact = requireObject(json['artifact'], 'artifact');
  final manifest = requireObject(json['manifest'], 'manifest');
  final analysis = requireObject(json['analysis'], 'analysis');
  final installed = requireObject(json['installedPlugin'], 'installedPlugin');

  return PluginArtifactReview(
    sha256: artifact['sha256'] as String,
    slug: artifact['slug'] as String,
    version: artifact['version'] as String,
    compressedBytes: artifact['compressedBytes'] as int,
    expiresAt: DateTime.parse(artifact['expiresAt'] as String),
    url: artifact['url'] as String?,
    displayName: manifest['displayName'] as String,
    description: manifest['description'] as String,
    category: PluginCategory.fromWire(manifest['category'] as String),
    scope: PluginScope.fromWire(manifest['scope'] as String),
    outboundDomains: _strings(manifest['outboundDomains']),
    outboundDomainSettings: [
      for (final entry in manifest['outboundDomainSettings'] as List)
        PluginDomainSetting(
          setting: (entry as Map<String, dynamic>)['setting'] as String,
          title: entry['title'] as String?,
        ),
    ],
    features: [
      for (final feature in manifest['features'] as List)
        pluginFeatureFromJson(feature as Map<String, dynamic>),
    ],
    permissions: [
      for (final check in json['checks'] as List)
        _permissionFromJson(check as Map<String, dynamic>),
    ],
    locale: json['locale'] as String,
    criticalSlugsToReenter: _strings(json['criticalSlugsToReenter']),
    forbiddenImportsToAccept: _strings(json['forbiddenImportsToAccept']),
    dataGatewayNameConflict: json['dataGatewayNameConflict'] as String?,
    findings: [
      for (final finding in analysis['findings'] as List)
        _analysisFindingFromJson(finding as Map<String, dynamic>),
    ],
    findingsTruncated: analysis['truncated'] as bool,
    warnings: [
      for (final warning in json['warnings'] as List)
        PluginManifestIssue(
          code: (warning as Map<String, dynamic>)['code'] as String,
          path: warning['path'] as String,
          message: warning['message'] as String,
        ),
    ],
    advisoryCheck: _advisoryCheckFromJson(
      requireObject(json['advisoryCheck'], 'advisoryCheck'),
    ),
    installState: PluginInstallState.fromWire(installed['state'] as String),
    installedVersion: installed['version'] as String?,
  );
}

PluginPermissionRequest _permissionFromJson(Map<String, dynamic> json) =>
    PluginPermissionRequest(
      slug: json['slug'] as String,
      required: json['required'] as bool,
      consentScope: PluginConsentScope.fromWire(json['consentScope'] as String),
      riskLevel: RiskLevel.fromWire(json['riskLevel'] as String?),
      reason: _textOf(json, 'reason'),
      feature: json['feature'] as String?,
    );

PluginAnalysisFinding _analysisFindingFromJson(Map<String, dynamic> json) =>
    PluginAnalysisFinding(
      file: json['file'] as String,
      specifier: json['specifier'] as String?,
      forbidden: json['severity'] as String == 'forbidden',
    );

PluginAdvisoryCheck _advisoryCheckFromJson(Map<String, dynamic> json) {
  final findings = json['findings'] as List?;
  return PluginAdvisoryCheck(
    outcome: PluginAdvisoryOutcome.fromWire(json['outcome'] as String),
    message: json['message'] as String,
    checkedAt: DateTime.parse(json['checkedAt'] as String),
    findings: findings == null
        ? null
        : [
            for (final finding in findings)
              _advisoryFindingFromJson(finding as Map<String, dynamic>),
          ],
    packagesToReenter: _strings(json['packagesToReenter']),
    skipConfirmationRequired: json['skipConfirmationRequired'] as bool,
  );
}

PluginAdvisoryFinding _advisoryFindingFromJson(Map<String, dynamic> json) =>
    PluginAdvisoryFinding(
      packageName: json['packageName'] as String,
      version: json['version'] as String,
      severity: PluginAdvisorySeverity.fromWire(json['severity'] as String),
      title: json['title'] as String,
      advisoryUrl: json['advisoryUrl'] as String,
    );

/// One unit's settings, which the server answers as the body itself (#1241).
PluginSettings pluginSettingsFromJson(Map<String, dynamic> json) {
  final hosts = json['outboundHosts'];
  return PluginSettings(
    schema: requireObject(json['schema'], 'schema'),
    config: requireObject(json['config'], 'config'),
    secrets: [
      for (final secret in json['secrets'] as List)
        _secretFieldFromJson(secret as Map<String, dynamic>),
    ],
    // Absent for the server's settings.
    documentRequired: json['required'] as bool? ?? false,
    outboundHosts: hosts == null ? null : _strings(hosts),
  );
}

PluginSecretField _secretFieldFromJson(Map<String, dynamic> json) =>
    PluginSecretField(
      name: json['name'] as String,
      label: json['label'] as String,
      description: json['description'] as String?,
      required: json['required'] as bool,
      isSet: json['set'] as bool,
      updatedAt: dateOrNull(json['updatedAt']),
    );

List<String> _strings(Object? value) => [
  for (final item in value! as List) item as String,
];
