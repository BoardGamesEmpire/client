import 'package:app_shell/src/observability/cut_text.dart';
import 'package:observability/observability.dart';

/// Which hook caught an uncaught error.
enum UncaughtErrorSource {
  /// `FlutterError.onError`: the framework caught it, in a build, a layout, a
  /// callback or the like.
  framework,

  /// `PlatformDispatcher.onError`: nothing caught it. Usually async code.
  platform,
}

/// Immutable, RAM-only record of the last uncaught error (issue #34).
///
/// One instance feeds two consumers: `ShellObservability`'s single-slot
/// last-error notifier (read later by the alpha "ask each time" feedback
/// prompt) and the injectable `UncaughtErrorReporter` seam.
///
/// ## Sanitisation at capture
///
/// [message] is the error's `toString()` with a database error's bound
/// values removed ([Redaction.stripBoundValues], which can be a user id or
/// what the user wrote, #463) and then run through
/// [Redaction.redactEmailsIn], at construction — matching the
/// BreadcrumbBuffer's capture-time philosophy, so nothing downstream has
/// to remember to redact. The raw error object is deliberately **not**
/// retained: keeping it would reintroduce the unredacted text through the
/// back door.
///
/// [frameworkContext] can hold a widget's own text, so it is redacted in the
/// same way at the same point (#340). [library] is a name the framework or a
/// package gives itself, so it is only capped.
///
/// ## Stack traces
///
/// [stackTrace] is kept verbatim — it is the one piece
/// `FeedbackService.buildReport` needs untouched (tail-preserving
/// truncation against protocol caps happens there, not here). Traces are
/// not pattern-redacted anywhere; the privacy control is that this record
/// lives only in RAM and never persists to disk, so it is wiped when the
/// OS ends the process. It leaves the device only inside a feedback
/// report the user has explicitly reviewed and submitted.
final class UncaughtErrorRecord {
  /// Captures [error] and [stackTrace], redacting the error text now.
  ///
  /// [library] and [frameworkContext] come with a framework error only. Each
  /// is cut to [maxFrameworkTextLength], and a blank one is null.
  ///
  /// [timestamp] defaults to construction time; injectable for tests.
  UncaughtErrorRecord.capture(
    Object error,
    this.stackTrace, {
    this.source = UncaughtErrorSource.platform,
    String? library,
    String? frameworkContext,
    DateTime? timestamp,
  }) : message = _redacted(error.toString()),
       errorType = error.runtimeType.toString(),
       library = _capped(library),
       frameworkContext = _capped(
         // Redacted before it is cut: a cut through an email address would
         // leave a part the mask no longer recognises.
         frameworkContext == null ? null : _redacted(frameworkContext),
       ),
       timestamp = timestamp ?? DateTime.now();

  /// The most [library] and [frameworkContext] each hold, in code units. The
  /// start is kept, since it names the operation.
  static const int maxFrameworkTextLength = 500;

  static String _redacted(String text) =>
      Redaction.redactEmailsIn(Redaction.stripBoundValues(text));

  static String? _capped(String? text) {
    final trimmed = text?.trim() ?? '';
    return trimmed.isEmpty ? null : cutText(trimmed, maxFrameworkTextLength);
  }

  /// The error's `toString()`, without bound values and email-redacted, as
  /// of capture.
  final String message;

  /// The error's runtime type name (e.g. `StateError`) — safe to put in
  /// breadcrumb context and report titles without leaking message
  /// contents.
  final String errorType;

  /// Which hook caught the error.
  final UncaughtErrorSource source;

  /// The part of the framework that caught the error, such as
  /// `widgets library`. Null for a platform error, and for a framework error
  /// that names none.
  final String? library;

  /// What the framework was doing, such as `during a scheduler callback`,
  /// without bound values and email-redacted. It reads on from "Thrown".
  /// Null for a platform error, and for a framework error that doesn't say.
  final String? frameworkContext;

  /// The stack trace exactly as thrown. Never logged into the breadcrumb
  /// ring; see the class docs for where it is (and isn't) allowed to go.
  final StackTrace stackTrace;

  /// When the error was captured.
  final DateTime timestamp;

  /// Deliberately excludes [message], [frameworkContext] and [stackTrace] so
  /// an incidental `toString()` (interpolation, `Object?` logging) can't
  /// re-leak details outside the reviewed feedback path.
  @override
  String toString() => 'UncaughtErrorRecord($errorType at $timestamp)';
}
