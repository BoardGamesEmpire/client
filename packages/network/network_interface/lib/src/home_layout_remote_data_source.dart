import 'package:models/domain.dart';
import 'package:network_interface/src/remote_failure.dart';

/// Remote data source for home layouts: the caller's own, and the default a
/// server admin designs for everyone without one (#1371).
///
/// The caller's own is saved from the sync queue, so what a failure is
/// classified as decides whether the change is retried, parked or settled. An
/// admin's save of the default goes straight to the server.
///
/// Implementations run over a **per-server** authenticated transport: the
/// injected client carries the base URL and the session.
///
/// ## Wire contract
///
/// Backend `libs/api/home-layout`, under the `api` global prefix.
///
/// | Method | Path | Answer |
/// |---|---|---|
/// | [fetch] | `GET /api/users/me/home-layout` | 200 `{ layout, default }` |
/// | [save] | `PUT /api/users/me/home-layout` | 200 `{ layout }` |
/// | [remove] | `DELETE /api/users/me/home-layout?baseVersion=n` | 204 |
/// | [fetchDefault] | `GET /api/home-layout/default` | 200 `{ default }` |
/// | [saveDefault] | `PUT /api/home-layout/default` | 200 `{ default }` |
/// | [removeDefault] | `DELETE /api/home-layout/default?baseVersion=n` | 204 |
///
/// A layout is `{ entries, version, updatedAt }`, or null for none, with each
/// entry `{ id, hidden, settings? }`. A `PUT` sends `{ entries, baseVersion }`.
///
/// ## Versions
///
/// A write names the version of the layout it was made from, or null for none
/// expected there, and the server refuses one made from any other with the
/// layout as it stands. Two writes are never refused: a save of entries equal
/// to the stored ones, which answers them whatever its base version, and a
/// removal with nothing stored. So either can be sent again after its answer
/// was lost.
///
/// A version is opaque, and one the server never gives out twice. It is sent
/// back as it was read, never worked out.
///
/// ## Failure classification
///
/// Every transport failure is wrapped as a [HomeLayoutRemoteException];
/// callers never see a raw transport error.
///
/// - [HomeLayoutChangedException]: a write's 409 `HOME_LAYOUT_CHANGED`, with
///   the layout the server holds.
/// - [HomeLayoutTransientException]: no response at all, 401, 407, 408, 429,
///   every 5xx, a 403 or 404 without the API's error envelope, and a 1xx or
///   3xx. So is a write's 409 that says `retryable: true`, or that can't be
///   read, so that a change is never parked because a 409 was cut short.
/// - [HomeLayoutNotSupportedException]: a 404 with the envelope. No route here
///   names a row, so it is the API saying that it doesn't have the route, as
///   one older than home layouts does. It may gain it.
/// - [HomeLayoutPermanentException]: any other 4xx, including a 400 for a
///   layout the server won't keep and an enveloped 403, and a 2xx whose body
///   cannot be read as the contract above.
///
/// A call that cannot produce a valid request throws [ArgumentError]
/// unwrapped, before any request: a save of no entries, of more than
/// [HomeLayout.maxEntries], or of one `encodeHomeLayout` refuses, and a base
/// version below 1.
abstract interface class HomeLayoutRemoteDataSource {
  /// The caller's own layout and the default, in one read.
  ///
  /// A caller the server won't tell about their own layout still has the
  /// default read, and the answer says that their own was withheld.
  Future<HomeLayoutRead> fetch();

  /// Replaces the caller's own layout with [layout], made from the one at
  /// [baseVersion], or from none when that is null. Answers the layout as the
  /// server now holds it.
  Future<VersionedHomeLayout> save(
    HomeLayout layout, {
    required int? baseVersion,
  });

  /// Removes the caller's own layout, made from the one at [baseVersion], so
  /// that they follow the default.
  Future<void> remove({required int baseVersion});

  /// The default, or null when no server admin has designed one.
  Future<VersionedHomeLayout?> fetchDefault();

  /// Replaces the default, as [save] does the caller's own. Server admins
  /// only.
  Future<VersionedHomeLayout> saveDefault(
    HomeLayout layout, {
    required int? baseVersion,
  });

  /// Removes the default, as [remove] does the caller's own. Server admins
  /// only.
  Future<void> removeDefault({required int baseVersion});
}

/// Base class for every home layout remote failure.
sealed class HomeLayoutRemoteException implements RemoteFailure {
  const HomeLayoutRemoteException(
    this.message, {
    this.statusCode,
    this.cause,
  });

  /// A description for logs. Never shown to the user.
  final String message;

  /// The HTTP status, when the failure carried a response.
  @override
  final int? statusCode;

  /// The underlying error, when there was one.
  final Object? cause;

  @override
  RemoteFailureKind get kind => remoteFailureKind(
    statusCode: statusCode,
    transient:
        this is HomeLayoutTransientException ||
        this is HomeLayoutNotSupportedException,
  );

  @override
  String toString() =>
      // toString names the concrete subclass, so it needs the runtime type.
      // ignore: no_runtimetype_tostring
      '$runtimeType(message: $message, statusCode: $statusCode)';
}

/// The request did not get an answer from the API that says anything about
/// it. Trying again later may work.
final class HomeLayoutTransientException extends HomeLayoutRemoteException {
  const HomeLayoutTransientException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The API answered, and has no home layout routes: it is older than they are.
///
/// Trying again works once the server is updated, and until then says nothing
/// of any other request to it.
final class HomeLayoutNotSupportedException extends HomeLayoutRemoteException {
  const HomeLayoutNotSupportedException(
    super.message, {
    super.statusCode = 404,
    super.cause,
  });
}

/// The server refused the request, and sending it again will not change that,
/// or answered a 2xx that cannot be read.
final class HomeLayoutPermanentException extends HomeLayoutRemoteException {
  const HomeLayoutPermanentException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// 409 `HOME_LAYOUT_CHANGED`: the layout is at another version than the one
/// the write was made from. Nothing was written.
final class HomeLayoutChangedException extends HomeLayoutRemoteException {
  const HomeLayoutChangedException(
    this.current, {
    String message = 'the home layout changed since it was read',
    super.statusCode = 409,
    super.cause,
  }) : super(message);

  /// The layout as the server holds it, or null when it holds none.
  final VersionedHomeLayout? current;
}
