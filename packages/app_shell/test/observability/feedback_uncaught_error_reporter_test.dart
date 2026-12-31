import 'dart:convert';

import 'package:app_shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';

/// Semantics pinned:
///
/// - **Draft at capture, not at approval.** `report()` builds the crash
///   `FeedbackReport` immediately via `FeedbackService.buildReport`, so
///   the breadcrumb snapshot reflects the moments *before* the crash —
///   waiting for the user's approval (minutes later) would snapshot
///   post-crash noise instead. The user's comment is woven in at
///   approval time (`withUserComment`), which never re-snapshots.
/// - **Single slot, newest wins** — mirroring
///   `ShellObservability.lastUncaughtError`.
/// - **Never auto-submits.** Privacy contract: submission happens only
///   through the prompt, on explicit approval.
/// - **Total.** The hooks guard reporter throws, but a throwing
///   reporter still burns a warn per crash — buildReport failures are
///   swallowed here.
void main() {
  UncaughtErrorRecord record(String message) => UncaughtErrorRecord.capture(
    StateError(message),
    StackTrace.fromString('#0 main (file.dart:1)'),
  );

  group('FeedbackUncaughtErrorReporter', () {
    test('is an UncaughtErrorReporter', () {
      expect(
        FeedbackUncaughtErrorReporter(service: _FakeFeedbackService()),
        isA<UncaughtErrorReporter>(),
      );
    });

    test('builds a crash draft from the record at capture time and '
        'publishes it', () {
      final service = _FakeFeedbackService();
      final reporter = FeedbackUncaughtErrorReporter(service: service)
        ..report(record('bad state'));

      final call = service.buildCalls.single;
      expect(call.category, FeedbackCategory.crash);
      expect(call.severity, FeedbackSeverity.critical);
      expect(call.errorMessage, contains('bad state'));
      expect(call.stackTrace, contains('#0 main (file.dart:1)'));
      expect(call.title, contains('StateError'));

      expect(
        reporter.pendingCrashReport.value,
        same(service.builtReports.single),
      );
    });

    group('the message says what the framework was doing (#340)', () {
      String messageFor({
        String? library,
        String? frameworkContext,
        String text = 'bad state',
      }) {
        final service = _FakeFeedbackService();
        FeedbackUncaughtErrorReporter(service: service).report(
          UncaughtErrorRecord.capture(
            _TextError(text),
            StackTrace.empty,
            source: UncaughtErrorSource.framework,
            library: library,
            frameworkContext: frameworkContext,
          ),
        );
        return service.buildCalls.single.errorMessage!;
      }

      test('with a context and a library', () {
        expect(
          messageFor(
            frameworkContext: 'during a scheduler callback',
            library: 'scheduler library',
          ),
          'bad state\n\n'
          'Thrown during a scheduler callback (scheduler library)',
        );
      });

      test('with a library only', () {
        expect(
          messageFor(library: 'scheduler library'),
          'bad state\n\nCaught by the framework (scheduler library)',
        );
      });

      test('with a context only', () {
        expect(
          messageFor(frameworkContext: 'during a scheduler callback'),
          'bad state\n\nThrown during a scheduler callback',
        );
      });

      test("with neither, it is the error's text alone", () {
        expect(messageFor(), 'bad state');
      });

      // The emoji sits across the 10,000-character limit, so a cut there
      // that counted code units would leave half of it.
      final long = '${'a' * 9999}😀${'b' * 500}';

      test('an over-long error text is cut to leave the context its room', () {
        final message = messageFor(
          text: long,
          frameworkContext: 'during a scheduler callback',
          library: 'scheduler library',
        );

        expect(
          message.length,
          lessThanOrEqualTo(FeedbackConstants.maxMessageLength),
        );
        expect(message, startsWith('aaaa'));
        expect(
          message,
          endsWith(
            '\n\nThrown during a scheduler callback (scheduler library)',
          ),
        );
        expect(utf8.decode(utf8.encode(message)), message);
      });

      test('an over-long error text with no context fits too, and keeps no '
          'half character', () {
        final message = messageFor(text: long);

        expect(message, 'a' * 9999);
        expect(utf8.decode(utf8.encode(message)), message);
      });

      test('an over-long error text and an over-long library fit', () {
        final message = messageFor(text: long, library: 'l' * 12000);

        expect(
          message.length,
          lessThanOrEqualTo(FeedbackConstants.maxMessageLength),
        );
        expect(message, startsWith('aaaa'));
        expect(message, contains('\n\nCaught by the framework (lll'));
        expect(utf8.decode(utf8.encode(message)), message);
      });
    });

    test('every draft is about the client (#340)', () {
      final service = _FakeFeedbackService();
      FeedbackUncaughtErrorReporter(service: service)
          .report(record('bad state'));

      expect(service.buildCalls.single.context, FeedbackContext.client);
      expect(service.builtReports.single.context, FeedbackContext.client);
    });

    test('is single-slot — a newer crash replaces the pending draft', () {
      final service = _FakeFeedbackService();
      final reporter = FeedbackUncaughtErrorReporter(service: service)
        ..report(record('first'))
        ..report(record('second'));

      expect(service.buildCalls, hasLength(2));
      expect(
        reporter.pendingCrashReport.value,
        same(service.builtReports.last),
      );
    });

    test('never auto-submits — privacy contract', () {
      final service = _FakeFeedbackService();
      FeedbackUncaughtErrorReporter(
        service: service,
      ).report(record('bad state'));

      expect(service.submitted, isEmpty);
    });

    test('swallows a buildReport failure — the reporter stays total '
        'inside the error hooks', () {
      final service = _FakeFeedbackService(
        buildError: StateError('builder bug'),
      );
      final reporter = FeedbackUncaughtErrorReporter(service: service);

      expect(() => reporter.report(record('bad state')), returnsNormally);
      expect(reporter.pendingCrashReport.value, isNull);
    });

    test('clearPendingCrashReport empties the slot and notifies', () {
      final service = _FakeFeedbackService();
      final reporter = FeedbackUncaughtErrorReporter(service: service)
        ..report(record('bad state'));

      var notified = false;
      reporter.pendingCrashReport.addListener(() => notified = true);
      reporter.clearPendingCrashReport();

      expect(reporter.pendingCrashReport.value, isNull);
      expect(notified, isTrue);
    });
  });
}

/// An error whose text is exactly [text].
class _TextError {
  _TextError(this.text);

  final String text;

  @override
  String toString() => text;
}

class _BuildCall {
  _BuildCall({
    required this.category,
    required this.context,
    this.severity,
    this.title,
    this.errorMessage,
    this.stackTrace,
  });

  final FeedbackCategory category;
  final FeedbackContext context;
  final FeedbackSeverity? severity;
  final String? title;
  final String? errorMessage;
  final String? stackTrace;
}

class _FakeFeedbackService implements FeedbackService {
  _FakeFeedbackService({this.buildError});

  final Error? buildError;
  final List<_BuildCall> buildCalls = [];
  final List<FeedbackReport> builtReports = [];
  final List<FeedbackReport> submitted = [];

  @override
  FeedbackReport buildReport({
    required FeedbackCategory category,
    FeedbackContext context = FeedbackContext.unknown,
    FeedbackSeverity? severity,
    String? title,
    String? errorMessage,
    String? stackTrace,
    String? userComment,
  }) {
    if (buildError != null) throw buildError!;
    buildCalls.add(
      _BuildCall(
        category: category,
        context: context,
        severity: severity,
        title: title,
        errorMessage: errorMessage,
        stackTrace: stackTrace,
      ),
    );
    final report = FeedbackReport(
      category: category,
      context: context,
      severity: severity,
      message: errorMessage ?? userComment ?? 'built',
      stackTrace: stackTrace,
      title: title,
      clientRequestId: 'built-${buildCalls.length}',
    );
    builtReports.add(report);
    return report;
  }

  @override
  Future<FeedbackSubmitResult> submit(FeedbackReport report) async {
    submitted.add(report);
    return FeedbackSubmitResult.sent;
  }

  @override
  Future<int> drainPending() async => 0;
}
