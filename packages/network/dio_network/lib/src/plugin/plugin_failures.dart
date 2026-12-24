/// How the plugin sources read a request that did not succeed (#238).
library;

import 'package:dio/dio.dart';
import 'package:dio_network/src/network/api_error_envelope.dart';
import 'package:dio_network/src/network/decode_json_body.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:network_interface/network_interface.dart';

/// The codes the client has words for. One listed here is a refusal at any
/// status, a 5xx included.
const Map<String, PluginRefusalCode> _wordedCodes = {};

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
  final code =
      _wordedCodes[wire] ??
      (status < 500 && !_ownException.contains(status)
          ? PluginRefusalCode.unknown
          : null);
  if (code == null) return null;

  return PluginRefusedException(
    PluginRefusal(code: code),
    message: '$action returned $status',
    statusCode: status,
    cause: cause,
  );
}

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
