import 'package:models/domain.dart';

/// Remote data source for the caller's own settings on a server (#1332).
///
/// There is no local copy: the settings are read through this while a session
/// runs, and a change goes straight to the server.
///
/// Implementations run over a **per-server** authenticated transport, like
/// [UserRemoteDataSource]: the injected client carries the base URL and the
/// session, and this interface adds no auth handling of its own.
///
/// ## Wire contract
///
/// Backend `libs/api/user` (`settings/user-settings.controller.ts`), under the
/// `api` global prefix:
///
/// | Method | Path | Body |
/// |---|---|---|
/// | [fetch] | `GET /api/users/me/settings` | `{ settings: {...}, limits: {...} }` |
/// | [update] | `PATCH /api/users/me/settings` | the changed fields; `{ settings: {...}, limits: {...} }` |
///
/// Both answers carry all the settings and the server's invite policies,
/// `limits.householdInviteePolicy` and `limits.eventInviteePolicy`. A choice
/// looser than its limit is stored as chosen, and the stricter applies.
///
/// ## Failures
///
/// - [UserSettingsTransientException] and [UserSettingsPermanentException]:
///   the shared rules. A 400 or a 403 is permanent; a 404 is transient, as a
///   server that does not have the route yet may get it.
/// - [ArgumentError], unwrapped, from [update]: an empty patch, or an invite
///   reach the server refuses, which is [Reach.unknown] and
///   [Reach.extendedNetwork].
abstract interface class UserSettingsRemoteDataSource {
  /// The caller's settings and the server's limits on them.
  Future<UserSettings> fetch();

  /// Applies [patch] and returns everything as it is then stored.
  ///
  /// Throws [ArgumentError] for an invalid [patch], before any request.
  Future<UserSettings> update(UserSettingsPatch patch);
}

/// Base class for every settings remote failure.
sealed class UserSettingsRemoteException implements Exception {
  const UserSettingsRemoteException(
    this.message, {
    this.statusCode,
    this.cause,
  });

  /// A description for logs. Never shown to the user.
  final String message;

  /// The HTTP status, when the failure carried a response.
  final int? statusCode;

  /// The underlying error, when there was one.
  final Object? cause;

  @override
  String toString() =>
      // toString names the concrete subclass, so it needs the runtime type.
      // ignore: no_runtimetype_tostring
      '$runtimeType(message: $message, statusCode: $statusCode)';
}

/// The server refused the request, and sending it again will not change that.
final class UserSettingsPermanentException extends UserSettingsRemoteException {
  const UserSettingsPermanentException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The request did not get an answer from the API that says anything about
/// it. Trying again later may work.
final class UserSettingsTransientException extends UserSettingsRemoteException {
  const UserSettingsTransientException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}
