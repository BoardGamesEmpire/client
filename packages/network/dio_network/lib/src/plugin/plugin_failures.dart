/// How the plugin sources read a request that did not succeed (#238).
library;

import 'package:dio/dio.dart';
import 'package:dio_network/src/network/api_error_envelope.dart';
import 'package:dio_network/src/network/decode_json_body.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:models/domain.dart'
    show PluginManifestIssue, PluginSettingsIssue;
import 'package:network_interface/network_interface.dart';

/// A code the client has words for, and which of the body's fields fill the
/// [PluginRefusal] it becomes.
typedef _Worded = ({
  PluginRefusalCode code,
  String? reason,
  String? names,
  String? subject,
});

_Worded _worded(
  PluginRefusalCode code, {
  String? reason,
  String? names,
  String? subject,
}) => (code: code, reason: reason, names: names, subject: subject);

/// The codes the client has words for. One listed here is a refusal at any
/// status, a 5xx included.
final Map<String, _Worded> _wordedCodes = {
  'PLUGIN_ARTIFACT_CHECKSUM_MISMATCH': _worded(
    PluginRefusalCode.checksumMismatch,
    subject: 'actualSha256',
  ),
  'PLUGIN_ARCHIVE_REFUSED': _worded(
    PluginRefusalCode.archiveRefused,
    reason: 'rule',
    subject: 'entry',
  ),
  'PLUGIN_ARTIFACT_LINK_REFUSED': _worded(
    PluginRefusalCode.linkRefused,
    reason: 'reason',
  ),
  'PLUGIN_ARTIFACT_DOWNLOAD_FAILED': _worded(
    PluginRefusalCode.downloadFailed,
    reason: 'reason',
    subject: 'upstreamStatus',
  ),
  'PLUGIN_ARTIFACT_TOO_LARGE': _worded(
    PluginRefusalCode.tooLarge,
    subject: 'limitBytes',
  ),
  'PLUGIN_ARTIFACT_UPLOAD_INVALID': _worded(PluginRefusalCode.uploadInvalid),
  'PLUGIN_ARTIFACT_SOURCE': _worded(PluginRefusalCode.sourceInvalid),
  'PLUGIN_ARTIFACT_NOT_FOUND': _worded(PluginRefusalCode.artifactNotFound),
  'PLUGIN_INSTALL_MANIFEST': _worded(PluginRefusalCode.manifestInvalid),
  'PLUGIN_STATIC_ANALYSIS_UNAVAILABLE': _worded(
    PluginRefusalCode.analysisUnavailable,
  ),
  'PLUGIN_ADVISORY_CONFIRMATION': _worded(
    PluginRefusalCode.advisoryConfirmation,
    reason: 'problem',
    names: 'expectedPackages',
  ),
  'PLUGIN_INSTALL_CRITICAL_CONFIRMATION': _worded(
    PluginRefusalCode.criticalConfirmation,
    names: 'expectedSlugs',
  ),
  'PLUGIN_INSTALL_STATIC_ANALYSIS': _worded(
    PluginRefusalCode.staticAnalysis,
    names: 'unacknowledgedSpecifiers',
  ),
  'PLUGIN_CONSENT_ACT_STALE': _worded(PluginRefusalCode.consentStale),
  'PLUGIN_CONSENT_ACT_LOCALE': _worded(PluginRefusalCode.consentLocale),
  'PLUGIN_CONSENT_ACT_REQUIRED_SET': _worded(
    PluginRefusalCode.consentRequiredSet,
  ),
  'PLUGIN_CONSENT_ACT_ANSWER': _worded(PluginRefusalCode.consentAnswer),
  'PLUGIN_CONSENT_ACT_UNGRANTABLE': _worded(
    PluginRefusalCode.consentUngrantable,
  ),
  'PLUGIN_CONSENT_ACT_NO_USER_SCOPE': _worded(
    PluginRefusalCode.consentNoUserScope,
  ),
  'PLUGIN_CONSENT_ACT_UNIT_OFF': _worded(PluginRefusalCode.unitOff),
  'PLUGIN_UNIT_SCOPE': _worded(PluginRefusalCode.unitScope),
  'PLUGIN_INSTALL_CONFLICT': _worded(PluginRefusalCode.installConflict),
  'PLUGIN_REINSTALL_CONFLICT': _worded(PluginRefusalCode.reinstallConflict),
  'PLUGIN_INSTALL_DATA_GATEWAY_NAME_CONFLICT': _worded(
    PluginRefusalCode.dataGatewayNameConflict,
    subject: 'dataGatewayName',
  ),
  'PLUGIN_INSTALL_PERMISSION_COLLISION': _worded(
    PluginRefusalCode.permissionCollision,
    names: 'collidingSlugs',
  ),
  'PLUGIN_INSTALL_UNKNOWN_CORE_PERMISSION': _worded(
    PluginRefusalCode.unknownCorePermission,
    names: 'missingSlugs',
  ),
  'PLUGIN_INSTALL_FORBIDDEN_PERMISSION': _worded(
    PluginRefusalCode.forbiddenPermission,
    subject: 'permissionSlug',
  ),
  'PLUGIN_INSTALL_AUTHORITY': _worded(PluginRefusalCode.installAuthority),
  'PLUGIN_EXECUTION_MODE_UNSUPPORTED': _worded(
    PluginRefusalCode.executionModeUnsupported,
  ),
  'PLUGIN_SERVER_SETTINGS_REQUIRED': _worded(
    PluginRefusalCode.serverSettingsRequired,
  ),
  'PLUGIN_UNIT_CONFIG_REQUIRED': _worded(
    PluginRefusalCode.unitSettingsRequired,
  ),
  'PLUGIN_CONFIG_VALIDATION': _worded(PluginRefusalCode.settingsInvalid),
  'PLUGIN_SETTINGS_UNDECLARED': _worded(PluginRefusalCode.settingsUndeclared),
  'PLUGIN_CONFIG_SCHEMA_UNUSABLE': _worded(PluginRefusalCode.settingsUnusable),
  'PLUGIN_LIFECYCLE_PLUGIN_CHANGED': _worded(PluginRefusalCode.pluginChanged),
  'PLUGIN_UNIT_PLUGIN_CHANGED': _worded(PluginRefusalCode.pluginChanged),
  'PLUGIN_UNIT_NOT_ENROLLED': _worded(PluginRefusalCode.neverSwitchedOn),
  // A 500 each, by what was asked: the consent, the features, and the settings
  // or an answer (#801).
  for (final code in const [
    'PLUGIN_CONSENT_PRESENTATION_MANIFEST',
    'PLUGIN_FEATURE_STATE_MANIFEST',
    'PLUGIN_UNIT_MANIFEST',
  ])
    code: _worded(PluginRefusalCode.manifestUnreadable),
};

/// The statuses that say nothing about the request, whatever their body says:
/// the session, a proxy, a timeout and the throttle.
const Set<int> _notAboutTheRequest = {401, 407, 408, 429};

/// The statuses that keep their own exception when the code has no words.
const Set<int> _ownException = {403, 404, 410};

/// The largest refusal that is read. A refusal can list every finding or
/// manifest issue, so the 4 KiB the shared probe reads is not enough.
const int _maxRefusalLength = 1024 * 1024;

/// The server's coded refusal in an answer, or null when the answer is not
/// one and the shared classifier reads it.
///
/// Only the API's own envelope counts. A code with no words is a refusal on a
/// 4xx other than 403, 404 and 410; on a 5xx it stays transient.
///
/// A 409 saying `retryable: true` is a [PluginTransientException] from here:
/// the shared classifier reads no more than 4 KiB, so a long one handed on to
/// it would read as permanent.
///
/// [body] is the raw text the request asked for.
Future<PluginRemoteException?> pluginRefusalFor(
  int? status,
  Object? body, {
  required String action,
  Object? cause,
}) async {
  if (status == null || status < 400 || _notAboutTheRequest.contains(status)) {
    return null;
  }
  if (body is! String || body.length > _maxRefusalLength) return null;

  final Object? decoded;
  try {
    decoded = await decodeJsonBody(body);
  } on Object {
    // Not JSON, or no isolate to decode it on. Either way there is no code to
    // read, and the status alone decides.
    return null;
  }
  if (decoded is! Map || !isApiErrorEnvelope(decoded, status)) return null;
  if (isRetryableRefusal(decoded)) {
    return status == 409
        ? PluginTransientException(
            '$action returned $status; the server asked for a retry',
            statusCode: status,
            cause: cause,
          )
        : null;
  }

  final wire = apiErrorField(decoded, 'code');
  if (wire == null) return null;
  final worded =
      _wordedCodes[wire] ??
      (status < 500 && !_ownException.contains(status)
          ? _worded(PluginRefusalCode.unknown)
          : null);
  if (worded == null) return null;

  return PluginRefusedException(
    PluginRefusal(
      code: worded.code,
      reason: _textIn(decoded, worded.reason),
      names: _namesIn(decoded, worded.names),
      subject: _textIn(decoded, worded.subject),
      issues: _issuesIn(decoded),
      settingsIssues: _settingsIssuesIn(decoded),
      documentRequired: decoded['documentRequired'] == true,
    ),
    message: '$action returned $status',
    statusCode: status,
    cause: cause,
  );
}

/// The text or number under [field], as text. A field that is missing or odd
/// is null: the code alone still says why.
String? _textIn(Map<dynamic, dynamic> body, String? field) =>
    switch (field == null ? null : body[field]) {
      final String text => text,
      final num number => '$number',
      _ => null,
    };

List<String> _namesIn(Map<dynamic, dynamic> body, String? field) =>
    switch (field == null ? null : body[field]) {
      final List<dynamic> names => [...names.whereType<String>()],
      _ => const [],
    };

/// What a refusal says is wrong with the manifest. An issue that is not one is
/// left out.
List<PluginManifestIssue> _issuesIn(Map<dynamic, dynamic> body) =>
    switch (body['issues']) {
      final List<dynamic> issues => [
        for (final issue in issues)
          if (issue case {
            'code': final String code,
            'path': final String path,
            'message': final String message,
          })
            PluginManifestIssue(code: code, path: path, message: message),
      ],
      _ => const [],
    };

/// What a refusal says is wrong with a unit's settings, read as [_issuesIn]
/// reads a manifest's. The two bodies share `issues`, and a settings issue is
/// the one with a `keyword`.
List<PluginSettingsIssue> _settingsIssuesIn(Map<dynamic, dynamic> body) =>
    switch (body['issues']) {
      final List<dynamic> issues => [
        for (final issue in issues)
          if (issue case {
            'keyword': final String keyword,
            'path': final String path,
            'message': final String message,
          })
            PluginSettingsIssue(
              keyword: keyword,
              path: path,
              message: message,
            ),
      ],
      _ => const [],
    };

/// Sends [request] and returns what answered it, except what [pluginRefusalFor]
/// reads, which it throws.
///
/// The refusal is read here, before the shared classifier, which files every
/// 5xx as transient and reads no code, whether Dio returned the response or
/// threw it. A caller hands the response on to `sendForJson` or
/// `sendForParsed` outside this, so a refusal is not wrapped a second time.
Future<Response<String>> sendPluginRequest(
  Future<Response<String>> Function() request, {
  required String action,
  required PluginFailures family,
}) async {
  final Response<String> response;
  try {
    response = await request();
  } on DioException catch (error) {
    throw await pluginRefusalFor(
          error.response?.statusCode,
          error.response?.data,
          action: action,
          cause: error,
        ) ??
        failureForDioException(family, error, action: action);
  } on Object catch (error) {
    throw family.transient('$action failed unexpectedly', cause: error);
  }

  final refused = await pluginRefusalFor(
    response.statusCode,
    response.data,
    action: action,
  );
  if (refused != null) throw refused;
  return response;
}

/// How the plugin sources build their failures for the shared classifier.
final class PluginFailures extends RemoteFailureFamily<PluginRemoteException> {
  const PluginFailures({required this.namesPlugin})
    : super(
        transient: PluginTransientException.new,
        permanent: PluginPermanentException.new,
      );

  /// Whether the path names one plugin, which is what lets an application 404
  /// or 410 mean that plugin is gone.
  final bool namesPlugin;

  @override
  PluginRemoteException? refused(RemoteRefusal refusal) {
    if (!refusal.fromApi) return null;

    final status = refusal.status;
    final message = refusal.message;
    final cause = refusal.cause;
    return switch (status) {
      403 => PluginForbiddenException(
        message,
        statusCode: status,
        cause: cause,
      ),
      404 when namesPlugin => PluginNotFoundException(
        message,
        statusCode: status,
        cause: cause,
      ),
      410 when namesPlugin => PluginUninstalledException(
        message,
        statusCode: status,
        cause: cause,
      ),
      _ => null,
    };
  }
}
