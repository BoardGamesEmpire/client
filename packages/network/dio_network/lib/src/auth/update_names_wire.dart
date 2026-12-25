import 'package:dio/dio.dart' show Dio, DioException, Headers, Options;
import 'package:dio_network/src/auth/auth_wire_errors.dart';
import 'package:dio_network/src/auth/rate_limited.dart';
import 'package:http_status/http_status.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

// The `update-user` request the native `AuthRepositoryImpl` and the web
// `WebAuthRepositoryImpl` both send (#1478), so that the two can't read one
// answer two ways. Each repository keeps its own `_plainBody` (#360) and
// passes it in.

final BgeLogger _log = BgeLogger('bge.auth.update_names');

/// Sends [patch] to better-auth's `update-user`, as
/// [AuthRepository.updateOwnNames] documents.
///
/// Only the names that changed are in the body, a cleared one as `null`. The
/// route's `name` is the username, so it is never sent.
///
/// [options] is the calling repository's own plain-body options (#360). A
/// refusal is classified by its status alone, whether the Dio resolved it (a
/// platform factory's permissive `validateStatus`) or threw it as a
/// `badResponse` (an injected Dio's default).
Future<void> postOwnNames(
  Dio dio,
  ServerIdentity identity,
  OwnNamesPatch patch, {
  required Options options,
}) async {
  if (patch.isEmpty) {
    throw ArgumentError.value(patch, 'patch', 'changes no name');
  }

  final int? status;
  final Object? body;
  final Headers headers;
  try {
    final response = await dio.post<String>(
      '${identity.authBasePath}/update-user',
      data: {
        if (patch.firstName case final name?) 'firstName': _wireValue(name),
        if (patch.lastName case final name?) 'lastName': _wireValue(name),
      },
      options: options,
    );
    (status, body, headers) = (
      response.statusCode,
      response.data,
      response.headers,
    );
  } on DioException catch (e) {
    final thrown = e.response;
    if (thrown?.statusCode == null) {
      throw mapAuthDioException(e, credentialGrant: false);
    }
    throw _refusal(thrown!.statusCode, thrown.data, thrown.headers);
  }

  if (!isAuthSuccessStatus(status)) throw _refusal(status, body, headers);
}

String? _wireValue(SettingValue<String> change) => switch (change) {
  SettingSet(:final value) => value,
  SettingClear() => null,
};

/// The [AuthException] a non-2xx answer means: a 429 is the rate limit, and
/// anything else a server fault for [status].
///
/// A 401 or 403 keeps its status. Neither is a wrong password here, as it is
/// for a credential grant.
///
/// Logs the status and the code only. The body's message can quote a name.
AuthException _refusal(int? status, Object? body, Headers headers) {
  _log.warn(
    'Changing the names was refused',
    context: {'status': status, 'code': authRejectionCode(body)},
  );

  if (status == HttpStatusCode.tooManyRequests) return rateLimitedFrom(headers);

  return AuthServerException(
    message: 'Unexpected $status during changing the names.',
    statusCode: status,
  );
}
