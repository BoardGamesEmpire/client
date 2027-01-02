import 'dart:typed_data';

import 'package:interfaces/plugins.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A checksum in the spelling the server uses.
const sha = 'a3f5c2b1d4e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2';

typedef PostHandler = Future<PluginArtifactReview> Function(
  PluginArtifactSource source, {
  void Function(int sent, int total)? onSendProgress,
  Future<void>? cancelled,
});

/// A [PluginArtifactRemoteDataSource] whose every answer the test scripts. An
/// unscripted call throws [StateError].
class FakePluginArtifactRemote implements PluginArtifactRemoteDataSource {
  final List<String> calls = [];
  final List<PluginInstallRequest> installs = [];

  PostHandler? onPost;
  Future<PluginArtifactReview> Function(String sha256)? onFetch;
  Future<PluginArtifactReview> Function(String sha256)? onRecheck;
  Future<InstalledPlugin> Function(PluginInstallRequest request)? onInstall;

  @override
  Future<PluginArtifactReview> post(
    PluginArtifactSource source, {
    required String sha256,
    void Function(int sent, int total)? onSendProgress,
    Future<void>? cancelled,
  }) {
    final from = switch (source) {
      PluginArtifactLink(:final url) => url,
      PluginArtifactUpload(:final file) => file.name,
    };
    calls.add('post($from, $sha256)');
    return _run(onPost, 'post')(
      source,
      onSendProgress: onSendProgress,
      cancelled: cancelled,
    );
  }

  @override
  Future<PluginArtifactReview> fetch(String sha256) {
    calls.add('fetch($sha256)');
    return _run(onFetch, 'fetch')(sha256);
  }

  @override
  Future<PluginArtifactReview> recheckAdvisories(String sha256) {
    calls.add('recheck($sha256)');
    return _run(onRecheck, 'recheck')(sha256);
  }

  @override
  Future<InstalledPlugin> install(PluginInstallRequest request) {
    calls.add('install(${request.sha256})');
    installs.add(request);
    return _run(onInstall, 'install')(request);
  }

  static T _run<T>(T? handler, String name) =>
      handler ?? (throw StateError('unscripted call: $name'));
}

/// A picker that answers with what the test hands it.
class FakePluginArtifactPicker implements PluginArtifactPicker {
  FakePluginArtifactPicker(this.onPick);

  Future<PickedPluginArtifact?> Function() onPick;

  @override
  Future<PickedPluginArtifact?> pick() => onPick();
}

/// A picked file that counts its releases.
class FakePickedFile implements PickedPluginArtifact {
  FakePickedFile({this.name = 'bgg.tgz', this.length = 2048});

  @override
  final String name;

  @override
  final int length;

  int releases = 0;

  @override
  Stream<Uint8List> open() => Stream.value(Uint8List(length));

  @override
  Future<void> release() async => releases++;
}

PluginRefusedException refused(
  PluginRefusalCode code, {
  String? reason,
  String? subject,
  List<String> names = const [],
  List<PluginManifestIssue> issues = const [],
}) => PluginRefusedException(
  PluginRefusal(
    code: code,
    reason: reason,
    subject: subject,
    names: names,
    issues: issues,
  ),
  statusCode: 422,
);

/// A plugin artifact that asks for nothing and needs nothing confirmed, with
/// what a test varies.
PluginArtifactReview review({
  String displayName = 'BoardGameGeek',
  String description = 'Game data from BoardGameGeek',
  String locale = 'en',
  PluginAdvisoryCheck? advisoryCheck,
  PluginInstallState installState = PluginInstallState.none,
  String? url = 'https://plugins.example.com/bgg.tgz',
  List<String> outboundDomains = const ['boardgamegeek.com'],
  List<PluginDomainSetting> outboundDomainSettings = const [],
  List<PluginFeature> features = const [],
  List<PluginPermissionRequest> permissions = const [],
  List<String> criticalSlugsToReenter = const [],
  List<String> forbiddenImportsToAccept = const [],
  String? dataGatewayNameConflict,
  List<PluginAnalysisFinding> findings = const [],
  bool findingsTruncated = false,
  List<PluginManifestIssue> warnings = const [],
  String? installedVersion,
}) => PluginArtifactReview(
  sha256: sha,
  slug: 'bgg',
  version: '1.2.0',
  compressedBytes: 2048,
  expiresAt: DateTime.utc(2026, 12, 30, 12),
  displayName: displayName,
  description: description,
  category: PluginCategory.dataGateway,
  scope: PluginScope.server,
  locale: locale,
  advisoryCheck: advisoryCheck ?? advisories(),
  installState: installState,
  url: url,
  outboundDomains: outboundDomains,
  outboundDomainSettings: outboundDomainSettings,
  features: features,
  permissions: permissions,
  criticalSlugsToReenter: criticalSlugsToReenter,
  forbiddenImportsToAccept: forbiddenImportsToAccept,
  dataGatewayNameConflict: dataGatewayNameConflict,
  findings: findings,
  findingsTruncated: findingsTruncated,
  warnings: warnings,
  installedVersion: installedVersion,
);

PluginAdvisoryCheck advisories({
  PluginAdvisoryOutcome outcome = PluginAdvisoryOutcome.checked,
  String message = 'npm lists no known security problems.',
  bool skipConfirmationRequired = false,
  List<PluginAdvisoryFinding>? findings = const [],
  List<String> packagesToReenter = const [],
}) => PluginAdvisoryCheck(
  outcome: outcome,
  message: message,
  checkedAt: DateTime.utc(2026, 12, 23, 12),
  skipConfirmationRequired: skipConfirmationRequired,
  findings: findings,
  packagesToReenter: packagesToReenter,
);
