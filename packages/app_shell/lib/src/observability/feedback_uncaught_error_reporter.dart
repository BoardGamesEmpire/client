import 'package:app_shell/src/observability/cut_text.dart';
import 'package:app_shell/src/observability/global_error_hooks.dart';
import 'package:app_shell/src/observability/uncaught_error_record.dart';
import 'package:flutter/foundation.dart';
import 'package:observability/observability.dart';

/// [UncaughtErrorReporter] backing the alpha "ask each time" flow (#69).
///
/// On a captured error, builds a draft [FeedbackReport] **at capture
/// time** — so the breadcrumb snapshot reflects the moments *before* the
/// error; building at approval time (minutes later) would snapshot
/// later noise instead — and publishes it on [pendingCrashReport]
/// for the shell's prompt overlay. The user's comment is woven in at
/// approval via `withUserComment`, which never re-snapshots.
///
/// ## How an error is filed (#624)
///
/// By where it was caught, which says how much of it the user felt:
///
/// | Caught by | Category | Severity | Prompt |
/// |---|---|---|---|
/// | the framework, its widgets or rendering library | Crash | Critical | yes |
/// | `PlatformDispatcher.onError` (uncaught async) | Bug | High | yes |
/// | the framework, any other library | Bug | Medium | yes |
/// | the framework, marked `silent` | not filed | none | no |
///
/// A build or layout that failed leaves an error on screen. The framework
/// recovers from the rest, a failed frame callback for one, but they still
/// prompt: one that didn't would never be reported. The last row is a `warn`
/// breadcrumb and never gets here: the hooks stop it
/// (`installGlobalErrorHooks`).
///
/// ## One draft waits at a time
///
/// A new error replaces the waiting draft only when it is at least as severe,
/// so between equals the newest wins. One that is less severe leaves the
/// draft, and any review of it, alone. It is still in the breadcrumbs.
///
/// Privacy contract (#34): this reporter **never submits**. The draft
/// lives in RAM only; submission happens exclusively through the prompt,
/// on explicit approval, via [service].
///
/// Total by construction: the hooks guard reporter throws, but a
/// throwing reporter still burns a warn-level log per error — a
/// `buildReport` failure is swallowed here (the draft slot stays as it
/// was; capture itself — logging, breadcrumbs, the last-error slot —
/// already happened upstream in the hooks).
final class FeedbackUncaughtErrorReporter implements UncaughtErrorReporter {
  FeedbackUncaughtErrorReporter({required this._service});

  final FeedbackService _service;
  final ValueNotifier<FeedbackReport?> _pending =
      ValueNotifier<FeedbackReport?>(null);

  /// The device-global service, exposed so the prompt wiring can submit
  /// the (comment-woven) draft on approval.
  FeedbackService get service => _service;

  /// The draft awaiting the user's decision, or null.
  ValueListenable<FeedbackReport?> get pendingCrashReport => _pending;

  @override
  void report(UncaughtErrorRecord record) {
    try {
      final (category, severity) = _triage(record);
      // Before the report is built, not after: building one copies the
      // breadcrumbs, and an error can repeat on every frame.
      final waiting = _pending.value?.severity;
      if (waiting != null && waiting.index > severity.index) return;
      _pending.value = _service.buildReport(
        category: category,
        context: FeedbackContext.client,
        severity: severity,
        title: record.errorType,
        errorMessage: _messageFor(record),
        stackTrace: record.stackTrace.toString(),
      );
    } on Object {
      // Total — see class doc.
    }
  }

  /// The class doc's table.
  static (FeedbackCategory, FeedbackSeverity) _triage(
    UncaughtErrorRecord record,
  ) => switch ((record.source, record.library)) {
    (
      UncaughtErrorSource.framework,
      'widgets library' || 'rendering library',
    ) =>
      (FeedbackCategory.crash, FeedbackSeverity.critical),
    (UncaughtErrorSource.platform, _) => (
      FeedbackCategory.bug,
      FeedbackSeverity.high,
    ),
    (UncaughtErrorSource.framework, _) => (
      FeedbackCategory.bug,
      FeedbackSeverity.medium,
    ),
  };

  /// The error's text, then a paragraph saying what the framework was doing
  /// (#340).
  ///
  /// The error's text is cut to leave that paragraph its room, so the message
  /// is always within [FeedbackConstants.maxMessageLength]. A longer one makes
  /// the report unsendable. The record caps both parts of the paragraph, so
  /// it takes about 1,000 characters at most.
  static String _messageFor(UncaughtErrorRecord record) {
    final doing = switch ((record.frameworkContext, record.library)) {
      (final context?, final library?) => 'Thrown $context ($library)',
      (final context?, null) => 'Thrown $context',
      (null, final library?) => 'Caught by the framework ($library)',
      (null, null) => null,
    };
    final paragraph = doing == null ? '' : '\n\n$doing';
    final room = FeedbackConstants.maxMessageLength - paragraph.length;
    return '${cutText(record.message, room)}$paragraph';
  }

  /// Empties the draft slot (submitted, or declined), notifying the
  /// prompt overlay.
  void clearPendingCrashReport() => _pending.value = null;
}
