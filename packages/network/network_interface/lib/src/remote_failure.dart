import 'package:models/domain.dart';

/// What a failed request's answer means, whichever family raised it (#727).
enum RemoteFailureKind {
  /// No answer, or one that says nothing about the request: no response, a
  /// 1xx or a 3xx.
  noAnswer,

  /// A 401: the session was refused.
  sessionRejected,

  /// A 408 or 429.
  throttled,

  /// A 403, 404 or 407 the family called transient: an answer the remote
  /// could not attribute to the request.
  ///
  /// Mostly that is something in front of the application, a proxy or a
  /// WAF, answering without the API's error envelope. It is also an
  /// enveloped 404, which a route missing from a partial deploy answers
  /// too (#297), and a refusal a family kept transient because the read
  /// that would explain it failed, such as the collection sharing remote's
  /// enveloped 403.
  notTheApi,

  /// A status this list has no other kind for, on a variant the family
  /// called transient: a 5xx, or a 4xx such as a 400 or 422 that a family
  /// chose to retry. Not necessarily a fault on the server; the name says
  /// the application answered, and nothing says the answer will last.
  serverError,

  /// A 409 the family called transient, which it does only when the body
  /// says it is retryable (#431).
  retryableConflict,

  /// The family did not call the failure transient, and its status is not a
  /// 2xx, which is [unreadableSuccess] whichever variant carries it.
  ///
  /// For the family's permanent variant that means the API refused the
  /// request and will refuse it again. It comes from the variant, not the
  /// status, so it is also the kind of every other non-transient variant,
  /// including ones a re-read can change, such as a write conflict or a row
  /// already gone. See [RemoteFailure.kind].
  refused,

  /// A 2xx the client could not read: the server most likely applied it.
  unreadableSuccess,
}

/// A remote exception that says what kind of failure it is (#727).
///
/// The families the sync drain handles implement it, each deriving [kind]
/// from the status it carries and whether it is the family's transient
/// variant. A drain reads [kind] for the variants it has no clause of its
/// own for.
abstract interface class RemoteFailure implements Exception {
  /// What the failure's answer means.
  ///
  /// A 2xx is [RemoteFailureKind.unreadableSuccess], whichever variant
  /// carries it. At any other status the kind is meaningful for the family's
  /// transient and permanent variants only. Every other variant a family
  /// names, such as one that settles an op or says a row is gone, then reads
  /// as [RemoteFailureKind.refused], which does not mean it should be dropped
  /// or parked. A consumer handles an unreadable success, then matches the
  /// variants it treats differently, as the sync drain does, and reads [kind]
  /// for the rest.
  RemoteFailureKind get kind;

  /// The HTTP status, when the failure carried a response.
  int? get statusCode;
}

/// The kind for a failure carrying [statusCode], raised as its family's
/// transient variant when [transient] is true.
///
/// In order:
/// 1. A 2xx is [RemoteFailureKind.unreadableSuccess], whichever variant
///    carries it.
/// 2. A variant that is not transient is [RemoteFailureKind.refused].
/// 3. No status is [RemoteFailureKind.noAnswer].
/// 4. A 401 is [RemoteFailureKind.sessionRejected].
/// 5. A 408 or 429 is [RemoteFailureKind.throttled].
/// 6. A 403, 404 or 407 is [RemoteFailureKind.notTheApi]: the remotes call
///    those transient only when they cannot attribute them to the request,
///    as that kind's doc lists.
/// 7. A 409 is [RemoteFailureKind.retryableConflict]: it is transient only
///    when it says it is retryable (#431).
/// 8. A status below 200, or a 3xx, is [RemoteFailureKind.noAnswer].
/// 9. Anything else is [RemoteFailureKind.serverError]. The application
///    answered a status this list doesn't know, so it counts: bounding an
///    answer is safer than retrying it forever.
///
/// Rules 3 to 9 restate `remoteVerdictFor` in `dio_network`, which reads
/// the same statuses when it builds the failure. Its
/// `remote_failure_test.dart` checks that the two agree on every transient
/// verdict.
RemoteFailureKind remoteFailureKind({
  required int? statusCode,
  required bool transient,
}) {
  if (statusCode != null && statusCode >= 200 && statusCode < 300) {
    return RemoteFailureKind.unreadableSuccess;
  }
  if (!transient) return RemoteFailureKind.refused;
  return switch (statusCode) {
    null => RemoteFailureKind.noAnswer,
    401 => RemoteFailureKind.sessionRejected,
    408 || 429 => RemoteFailureKind.throttled,
    403 || 404 || 407 => RemoteFailureKind.notTheApi,
    409 => RemoteFailureKind.retryableConflict,
    < 200 || (>= 300 && < 400) => RemoteFailureKind.noAnswer,
    _ => RemoteFailureKind.serverError,
  };
}

/// A remote exception that can be a refusal by a limit (#1498).
abstract interface class QuotaRefusedFailure {
  /// The limit that refused the request, or null when none did.
  QuotaRefusal? get quota;
}

/// The limit that refused [error]'s request, or null when none did.
QuotaRefusal? quotaRefusalOf(Object error) =>
    error is QuotaRefusedFailure ? error.quota : null;
