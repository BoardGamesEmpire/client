import 'package:models/domain.dart';

/// Remote data source for the signed-in user's upstream accounts (#1051).
///
/// Reads with no local copy: the page reads them every time it opens. Every
/// route needs the session, so implementations run over an authenticated,
/// **per-server** transport: the injected client carries the base URL and the
/// session, and this interface adds no auth handling of its own.
///
/// ## Wire contract
///
/// Backend `libs/api/upstream-account`, under the `api` global prefix:
///
/// | Method | Path | Body |
/// |---|---|---|
/// | [fetch] | `GET /api/users/me/upstream-accounts` | `{ upstreamAccounts, linkableUpstreams, privacyPolicy }` |
/// | [linkBoardGameGeek] | `POST /api/users/me/upstream-accounts/boardgamegeek` `{ username }` | `201 { message, upstreamAccount }` |
/// | [unlink] | `DELETE /api/users/me/upstream-accounts/:upstream` | `{ message }` |
///
/// ## Failure classification
///
/// Every transport failure is wrapped as an [UpstreamAccountRemoteException];
/// callers never see a raw transport error. The server's `message` is never
/// read: a caller words a refusal by its type.
///
/// Each call reads only its own codes, and only from a body in the API's error
/// envelope:
///
/// - all three: a 403 is [UpstreamAccountForbiddenException], with a code or
///   without one.
/// - [linkBoardGameGeek]: its codes below, two of them 503s.
/// - [unlink]: `UPSTREAM_ACCOUNT_NOT_FOUND` is
///   [UpstreamAccountNotFoundException].
///
/// Anything else is read by the classification all the per-server remotes
/// share. [UpstreamAccountTransientException]: no answer, a timeout, a 5xx, a
/// 401, 407, 408 or 429, a 409 carrying `retryable: true`, a 403 without the
/// envelope, and a 404 under any other code.
/// [UpstreamAccountPermanentException]: any other 4xx, and a 2xx whose body
/// cannot be read.
abstract interface class UpstreamAccountRemoteDataSource {
  /// The longest username the server takes, trimmed and counted as
  /// `serverStringLength` counts.
  static const int maxUsernameLength = 64;

  /// The user's accounts, what the server can link now, and the privacy policy
  /// to offer before a link.
  ///
  /// [acceptLanguage] is sent as the `Accept-Language` header when non-null,
  /// and chooses the policy's language and date for a user who has stored none.
  Future<UpstreamAccounts> fetch({String? acceptLanguage});

  /// Links the BoardGameGeek account named [username] to the user, unverified,
  /// and answers it as BoardGameGeek writes it.
  ///
  /// [username] is sent trimmed. One that is then empty, longer than
  /// [maxUsernameLength] or holding a NUL throws an [ArgumentError] that names
  /// the rule and not the username, and nothing is sent.
  ///
  /// The server waits on BoardGameGeek, for up to 50 seconds.
  Future<UpstreamAccount> linkBoardGameGeek(String username);

  /// Deletes the server's record of the user's account at [upstream], with its
  /// sync history. Throws an [ArgumentError] for an [upstream] that is empty or
  /// would name another route.
  Future<void> unlink(String upstream);
}

/// Base class for every upstream account remote failure.
sealed class UpstreamAccountRemoteException implements Exception {
  const UpstreamAccountRemoteException(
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

/// The upstream has no user by the name (`UPSTREAM_ACCOUNT_UNKNOWN_USERNAME`).
final class UpstreamAccountUnknownUsernameException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountUnknownUsernameException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The server has no way to link this upstream now
/// (`UPSTREAM_NOT_LINKABLE`).
final class UpstreamAccountNotLinkableException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountNotLinkableException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The user already has an account at this upstream
/// (`UPSTREAM_ACCOUNT_ALREADY_LINKED`).
final class UpstreamAccountAlreadyLinkedException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountAlreadyLinkedException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The server refuses this caller: an anonymous user, or anything but the
/// user's own session on a link.
final class UpstreamAccountForbiddenException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountForbiddenException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The upstream is getting too many requests from the server, so nothing was
/// done (`UPSTREAM_THROTTLED`).
final class UpstreamAccountThrottledException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountThrottledException(
    super.message, {
    this.retryAfter,
    super.statusCode,
    super.cause,
  });

  /// How long the server asks the client to wait, when it says.
  final Duration? retryAfter;
}

/// The server couldn't reach the upstream, or it didn't answer in time, so
/// nothing was done (`UPSTREAM_UNREACHABLE`).
final class UpstreamAccountUnreachableException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountUnreachableException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The user has no account at the upstream (`UPSTREAM_ACCOUNT_NOT_FOUND`).
final class UpstreamAccountNotFoundException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountNotFoundException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// No answer says whether the request was done. Trying again later may work.
final class UpstreamAccountTransientException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountTransientException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The server refused the request, or answered it with a body this client
/// cannot read.
final class UpstreamAccountPermanentException
    extends UpstreamAccountRemoteException {
  const UpstreamAccountPermanentException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}
