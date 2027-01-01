import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/server_logs.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/log_records.dart';

const _message = 'Could not reach the DataGateway';

/// A row that opens and closes as the page's would.
class _Row extends StatefulWidget {
  const _Row({required this.record, required this.open, this.onScreenReader});

  final ServerLogRecord record;
  final bool open;
  final ValueChanged<bool>? onScreenReader;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  late bool open = widget.open;

  @override
  Widget build(BuildContext context) => ServerLogRow(
    record: widget.record,
    open: open,
    onToggle: () => setState(() => open = !open),
    onScreenReader: widget.onScreenReader,
  );
}

void main() {
  Future<void> show(
    WidgetTester tester, {
    ServerLogRecord? record,
    bool open = false,
    TargetPlatform platform = TargetPlatform.macOS,
    ThemeData? theme,
    ValueChanged<bool>? onScreenReader,
    Widget? child,
  }) async {
    useViewSize(tester, const Size(800, 1600));
    await tester.pumpWidget(
      MaterialApp(
        theme: (theme ?? BgeTheme.light()).copyWith(platform: platform),
        localizationsDelegates: ServerLogsLocalizations.localizationsDelegates,
        supportedLocales: ServerLogsLocalizations.supportedLocales,
        builder: BgeSelection.isEnabledOn(platform)
            ? underSelectionRegion
            : null,
        home: Scaffold(
          body: SingleChildScrollView(
            child:
                child ??
                _Row(
                  record: record ?? sampleRecord(),
                  open: open,
                  onScreenReader: onScreenReader,
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('closed', () {
    testWidgets('says the level, the process role, the context, the time and '
        'the message', (tester) async {
      await show(tester);

      for (final text in ['Error', 'API', 'ImportService', '14:32:07.418']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(tester.widget<Text>(find.text(_message)).maxLines, 3);
      expect(find.text('Copy record'), findsNothing);
      expect(find.text('Stack'), findsNothing);
    });

    testWidgets('says which request it is about, and how it was answered', (
      tester,
    ) async {
      await show(
        tester,
        record: sampleRecord(
          message: 'request completed',
          fields: const {
            'req': {'method': 'GET', 'url': '/api/games'},
            'res': {'statusCode': 200},
            'responseTime': 14,
          },
        ),
      );
      expect(find.text('GET /api/games'), findsOneWidget);
      expect(find.text('200 · 14 ms'), findsOneWidget);
    });

    testWidgets('cuts a long path, and never the answer after it', (
      tester,
    ) async {
      final path = '/api/${'long/' * 200}';
      await show(
        tester,
        record: sampleRecord(
          fields: {
            'req': {'method': 'GET', 'url': path},
            'res': const {'statusCode': 404},
          },
        ),
      );
      final asked = find.text('GET $path');
      expect(tester.widget<Text>(asked).maxLines, 2);
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: asked, matching: find.byType(RichText)),
      );
      expect(text.didExceedMaxLines, isTrue);
      expect(
        tester.getTopLeft(find.text('404')).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(asked).dy),
      );
    });

    testWidgets('says no request when there is none', (tester) async {
      await show(tester, record: sampleRecord(fields: const {}));

      expect(find.textContaining('/api'), findsNothing);
    });

    testWidgets('spends no line on a blank start, as a database error has', (
      tester,
    ) async {
      await show(tester, record: sampleRecord(message: '\nInvalid call\n'));
      expect(find.text('Invalid call'), findsOneWidget);

      await show(tester, record: sampleRecord(message: ' \n'));
      expect(find.text('No message'), findsOneWidget);
    });

    testWidgets('says so when there is no message', (tester) async {
      await show(tester, record: sampleRecord(message: null));

      expect(find.text('No message'), findsOneWidget);
    });

    testWidgets('names a process role it does not know by its own name', (
      tester,
    ) async {
      await show(tester, record: sampleRecord(processRole: 'plugin-host'));

      expect(find.text('plugin-host'), findsOneWidget);
    });

    testWidgets('is one button, read in order, that says it can open', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester);

      final row = find.semantics.byLabel(
        'Error\nAPI\nImportService\n14:32:07.418\n$_message\n'
        'POST /api/games/import\n503 · 5012 ms',
      );
      expect(
        row,
        isSemantics(
          isButton: true,
          hasExpandedState: true,
          isExpanded: false,
          hasTapAction: true,
          isFocusable: true,
        ),
      );

      tester.semantics.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Copy record'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('opens and closes from the keyboard, and keeps focus', (
      tester,
    ) async {
      await show(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Copy record'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Copy record'), findsNothing);
    });

    testWidgets('a mouse can select the message, and that opens nothing', (
      tester,
    ) async {
      final copies = captureClipboardCopies();
      await show(tester);
      final message = tester.getRect(find.text(_message));

      await mouseDrag(
        tester,
        message.centerLeft + const Offset(1, 0),
        message.centerRight + const Offset(20, 0),
      );
      await sendCopyShortcut(tester);

      expect(copies, [_message]);
      expect(find.text('Copy record'), findsNothing);
    });

    testWidgets('says when a screen reader comes and goes', (tester) async {
      final handle = tester.ensureSemantics();
      final heard = <bool>[];
      await show(tester, onScreenReader: heard.add);
      final node = tester.getSemantics(find.text(_message));

      for (final action in [
        SemanticsAction.didGainAccessibilityFocus,
        SemanticsAction.didLoseAccessibilityFocus,
      ]) {
        node.owner!.performAction(node.id, action);
      }

      expect(heard, [true, false]);
      handle.dispose();
    });
  });

  group('open', () {
    testWidgets('lays out everything in it', (tester) async {
      await show(tester, open: true, record: sampleRecord(truncated: true));

      expect(tester.widget<Text>(find.text(_message)).maxLines, isNull);
      for (final text in [
        'Time',
        serverLogTime(sampleTime),
        'Process instance',
        '3f2a',
        'Request',
        'POST /api/games/import · 503 · 5012 ms',
        'ConnectTimeoutError: timed out after 5000 ms',
        'Trace',
        '4bf92f3577b34da6',
        'Stack',
        'ConnectTimeoutError: timed out\n    at connect (net.js:1:2)',
        'More',
        '{\n  "req": {\n    "id": "r1"\n  },\n  "gatewayId": "cm3"\n}',
        'Cut short by the server',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      // The level, and the error's label.
      expect(find.text('Error'), findsNWidgets(2));
    });

    testWidgets('leaves out what a record does not have', (tester) async {
      await show(
        tester,
        open: true,
        record: sampleRecord(
          level: ServerLogLevel.info,
          instance: '',
          fields: const {},
        ),
      );

      for (final text in [
        'Process instance',
        'Error',
        'Request',
        'Trace',
        'Stack',
        'More',
        'Cut short by the server',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      expect(find.text('Time'), findsOneWidget);
    });

    testWidgets('names each part for a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, open: true);

      expect(
        find.semantics.byLabel('Trace\n4bf92f3577b34da6'),
        findsOneWidget,
      );
      expect(
        find.semantics.byLabel('Error\nAPI\nImportService\n14:32:07.418'),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );
      handle.dispose();
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
      testWidgets('says when a screen reader comes to any part of it, on '
          '${platform.name}', (tester) async {
        final handle = tester.ensureSemantics();
        final heard = <bool>[];
        await show(
          tester,
          open: true,
          platform: platform,
          record: sampleRecord(truncated: true),
          onScreenReader: heard.add,
        );
        void perform(String text, SemanticsAction action) {
          final node = tester.getSemantics(find.text(text));
          node.owner!.performAction(node.id, action);
        }

        for (final text in [
          _message,
          'Copy record',
          'Cut short by the server',
          serverLogTime(sampleTime),
          '3f2a',
          'POST /api/games/import · 503 · 5012 ms',
          'ConnectTimeoutError: timed out after 5000 ms',
          '4bf92f3577b34da6',
          'ConnectTimeoutError: timed out\n    at connect (net.js:1:2)',
          '{\n  "req": {\n    "id": "r1"\n  },\n  "gatewayId": "cm3"\n}',
        ]) {
          perform(text, SemanticsAction.didGainAccessibilityFocus);
          expect(heard, [true], reason: text);
          perform(text, SemanticsAction.didLoseAccessibilityFocus);
          expect(heard, [true, false], reason: text);
          heard.clear();
        }

        // The word that it left one part can come after it is on the next.
        perform(_message, SemanticsAction.didGainAccessibilityFocus);
        perform('Copy record', SemanticsAction.didGainAccessibilityFocus);
        perform(_message, SemanticsAction.didLoseAccessibilityFocus);
        expect(heard, isNot(contains(false)));
        handle.dispose();
      });
    }

    testWidgets('closed under a screen reader, says that it has left', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final heard = <bool>[];
      await show(tester, open: true, onScreenReader: heard.add);
      final node = tester.getSemantics(find.text('4bf92f3577b34da6'));
      node.owner!.performAction(
        node.id,
        SemanticsAction.didGainAccessibilityFocus,
      );

      await tester.tap(find.text('ImportService'));
      await tester.pumpAndSettle();
      expect(heard, [true, false]);
      handle.dispose();
    });

    testWidgets('closed from its button, leaves a screen reader there', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final heard = <bool>[];
      await show(tester, open: true, onScreenReader: heard.add);
      final button = tester.getSemantics(find.text('ImportService'));
      button.owner!
        ..performAction(button.id, SemanticsAction.didGainAccessibilityFocus)
        ..performAction(button.id, SemanticsAction.tap);
      await tester.pumpAndSettle();

      expect(find.text('Copy record'), findsNothing);
      expect(heard, [true]);
      handle.dispose();
    });

    testWidgets('copies the whole record', (tester) async {
      final copies = captureClipboardCopies();
      await show(tester, open: true);

      await tester.tap(find.text('Copy record'));
      await tester.pumpAndSettle();

      expect(copies, [serverLogRecordText(sampleRecord())]);
      expect(find.text('Record copied'), findsOneWidget);
    });

    testWidgets('a long press selects its text on a phone', (tester) async {
      final copies = captureClipboardCopies();
      await show(tester, open: true, platform: TargetPlatform.android);
      final stack = find.textContaining('at connect');

      await tester.longPressAt(
        tester.getTopLeft(stack) + const Offset(20, 10),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      expect(copies, ['ConnectTimeoutError']);
    });

    testWidgets('one drag of a mouse selects across its parts', (tester) async {
      final copies = captureClipboardCopies();
      await show(tester, open: true);

      await mouseDrag(
        tester,
        tester.getTopLeft(find.text(_message)) + const Offset(1, 5),
        tester.getBottomRight(find.text('4bf92f3577b34da6')) -
            const Offset(1, 5),
      );
      await sendCopyShortcut(tester);

      expect(copies.single, startsWith(_message));
      expect(copies.single, contains('POST /api/games/import'));
      expect(copies.single, contains('4bf92f3577b34da6'));
    });
  });

  group('colour', () {
    for (final (name, theme) in [
      ('light', BgeTheme.light()),
      ('dark', BgeTheme.dark()),
    ]) {
      testWidgets('is on the level alone, $name', (tester) async {
        final scheme = theme.colorScheme;
        final expected = {
          ServerLogLevel.fatal: scheme.onError,
          ServerLogLevel.error: scheme.error,
          ServerLogLevel.warn: scheme.tertiary,
          ServerLogLevel.info: scheme.onSurface,
          ServerLogLevel.debug: scheme.onSurfaceVariant,
          ServerLogLevel.trace: scheme.onSurfaceVariant,
        };
        final words = {
          ServerLogLevel.fatal: 'Fatal',
          ServerLogLevel.error: 'Error',
          ServerLogLevel.warn: 'Warning',
          ServerLogLevel.info: 'Info',
          ServerLogLevel.debug: 'Debug',
          ServerLogLevel.trace: 'Trace',
        };
        Color? colorOf(String text) => tester
            .widget<RichText>(
              find.descendant(
                of: find.text(text),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style
            ?.color;

        for (final level in ServerLogLevel.values) {
          await show(
            tester,
            theme: theme,
            record: sampleRecord(level: level),
          );

          expect(colorOf(words[level]!), expected[level], reason: level.name);
          expect(colorOf(_message), scheme.onSurface, reason: level.name);
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is DecoratedBox &&
                  widget.decoration is ShapeDecoration &&
                  (widget.decoration as ShapeDecoration).color == scheme.error,
            ),
            level == ServerLogLevel.fatal ? findsOneWidget : findsNothing,
            reason: level.name,
          );
        }
      });
    }

    testWidgets('each level has an icon of its own', (tester) async {
      final icons = <IconData?>{};
      for (final level in ServerLogLevel.values) {
        await show(tester, record: sampleRecord(level: level));
        icons.add(
          tester
              .widget<Icon>(
                find.descendant(
                  of: find.byType(ServerLogLevelLabel),
                  matching: find.byType(Icon),
                ),
              )
              .icon,
        );
      }

      expect(icons, hasLength(ServerLogLevel.values.length));
    });
  });

  group('the other lines', () {
    for (final (entry, text) in const [
      (
        ServerLogDroppedEntry(
          0,
          level: ServerLogLevel.info,
          processRole: 'worker',
          count: 1200,
        ),
        '1,200 records left out by the server (Worker, Info)',
      ),
      (
        ServerLogDroppedEntry(
          0,
          level: ServerLogLevel.warn,
          processRole: 'gateway-worker',
          count: 1,
        ),
        '1 record left out by the server (Gateway worker, Warning)',
      ),
      (
        ServerLogGapEntry(0),
        'The connection was lost here. Some records may be missing.',
      ),
      (
        ServerLogGapEntry(0, level: ServerLogLevel.warn),
        'Warning was off until here. Some of its records may be missing.',
      ),
      (
        ServerLogSkippedEntry(0, count: 40),
        '40 waiting records were let go to make room.',
      ),
      (
        ServerLogSkippedEntry(0, count: 1),
        '1 waiting record was let go to make room.',
      ),
    ]) {
      testWidgets(text, (tester) async {
        await show(tester, child: ServerLogLine(entry: entry));

        expect(find.text(text), findsOneWidget);
      });
    }
  });
}
