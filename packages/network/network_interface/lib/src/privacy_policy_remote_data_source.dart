import 'package:models/domain.dart';

/// Remote data source for the server's privacy policy (#593).
///
/// A read with no local copy: the page reads it every time it opens, and an
/// answer is never kept. Anyone may read it, signed in or not, so
/// implementations run over a **per-server** transport that works both before
/// sign-in and after: the injected client carries the base URL, and this
/// interface adds no auth handling of its own.
///
/// ## Wire contract
///
/// Backend `libs/api/system-settings`, under the `api` global prefix:
///
/// | Method | Path | Body |
/// |---|---|---|
/// | [fetchPrivacyPolicy] | `GET <endpoint>`, e.g. `/api/privacy-policy`; query `lang` (at most [langMaxLength] characters) | `{ privacyPolicy: { language, markdown, updatedAt, source, availableLanguages } }` |
///
/// The path is the discovery document's `bge_privacy_policy_endpoint`. The
/// route allows anonymous reads, so it has no refusal of its own, and it
/// answers `Cache-Control: no-cache`.
///
/// ## Failure classification
///
/// Every transport failure is wrapped as a [PrivacyPolicyRemoteException];
/// callers never see a raw transport error. The classification is the shared
/// one all the per-server remotes use.
///
/// - [PrivacyPolicyRemoteTransientException]: no answer, a 5xx, a 401, 407,
///   408 or 429, a 409 carrying `retryable: true`, a 403 or 404 without the
///   API's error envelope, and a 404 with it. The route is absent on an older
///   server, which a later attempt may find otherwise.
/// - [PrivacyPolicyRemotePermanentException]: any other 4xx, and a 2xx whose
///   body cannot be read as the contract above.
///
/// An endpoint that is not root-relative, or a `lang` the server is guaranteed
/// to reject, throws [ArgumentError] before anything is sent.
abstract interface class PrivacyPolicyRemoteDataSource {
  /// The longest `lang` the server accepts. A longer one is a 400.
  static const int langMaxLength = 35;

  /// The privacy policy, in the best language the server has it in.
  ///
  /// [endpoint] is the discovery document's path: it must start with `/` and
  /// not `//`, or the request would leave the server, and an [ArgumentError]
  /// is thrown instead.
  ///
  /// [lang] is sent as `lang` when non-null, and is for the reader's own
  /// choice: leave it null to let the server pick. At most [langMaxLength]
  /// characters.
  ///
  /// [acceptLanguage] is sent as the `Accept-Language` header when non-null.
  /// A signed-in reader's stored language ranks above it on the server.
  Future<PrivacyPolicy> fetchPrivacyPolicy({
    required String endpoint,
    String? lang,
    String? acceptLanguage,
  });
}

/// Base class for every privacy policy remote failure.
sealed class PrivacyPolicyRemoteException implements Exception {
  const PrivacyPolicyRemoteException(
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
final class PrivacyPolicyRemotePermanentException
    extends PrivacyPolicyRemoteException {
  const PrivacyPolicyRemotePermanentException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The request did not get an answer from the API that says anything about
/// it. Trying again later may work.
final class PrivacyPolicyRemoteTransientException
    extends PrivacyPolicyRemoteException {
  const PrivacyPolicyRemoteTransientException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}
