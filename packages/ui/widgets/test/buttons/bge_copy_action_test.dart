import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/ui.dart';

/// Copying text and saying how it went (#526), whatever the button looks
/// like.
void main() {
  const copied = 'Venue copied.';
  const failed = "We couldn't copy the venue.";

  Future<void> show(WidgetTester tester, {bool action = true}) =>
      tester.pumpWidget(
        hostAtSize(
          tester,
          Scaffold(
            body: action
                ? BgeCopyAction(
                    text: ' The Mill\nLeeds ',
                    copiedMessage: copied,
                    failedMessage: failed,
                    builder: (context, copy) =>
                        TextButton(onPressed: copy, child: const Text('Copy')),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      );

  /// Answers each copy with what [onCopy] does.
  void answerCopies(Future<void> Function() onCopy) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') await onCopy();
            return null;
          });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  testWidgets('copies the text and says so', (tester) async {
    final copies = captureClipboardCopies();
    await show(tester);

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();

    expect(copies, [' The Mill\nLeeds ']);
    expect(find.text(copied), findsOneWidget);
  });

  group('lazy', () {
    Future<void> showLazy(WidgetTester tester, String Function() textOf) =>
        tester.pumpWidget(
          hostAtSize(
            tester,
            Scaffold(
              body: BgeCopyAction.lazy(
                textOf: textOf,
                copiedMessage: copied,
                failedMessage: failed,
                builder: (context, copy) =>
                    TextButton(onPressed: copy, child: const Text('Copy')),
              ),
            ),
          ),
        );

    testWidgets('makes the text at each press and not before', (tester) async {
      final copies = captureClipboardCopies();
      var made = 0;
      await showLazy(tester, () => 'copy ${++made}');
      expect(made, 0);

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      expect(copies, ['copy 1', 'copy 2']);
    });

    testWidgets('says it failed when the text could not be made', (
      tester,
    ) async {
      final copies = captureClipboardCopies();
      await showLazy(tester, () => throw StateError('no text'));

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      expect(copies, isEmpty);
      expect(find.text(failed), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('says when it failed', (tester) async {
    answerCopies(() async => throw PlatformException(code: 'denied'));
    await show(tester);

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(failed), findsOneWidget);
    expect(find.text(copied), findsNothing);
  });

  testWidgets('a slow first copy that fails says nothing after a second that '
      'worked', (tester) async {
    final writes = <Completer<void>>[];
    answerCopies(() {
      writes.add(Completer<void>());
      return writes.last.future;
    });
    await show(tester);

    await tester.tap(find.text('Copy'));
    await tester.pump();
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(writes, hasLength(2));

    writes[1].complete();
    await tester.pumpAndSettle();
    writes[0].completeError(PlatformException(code: 'denied'));
    await tester.pumpAndSettle();

    expect(find.text(copied), findsOneWidget);
    expect(find.text(failed), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says nothing once it has gone', (tester) async {
    final write = Completer<void>();
    answerCopies(() => write.future);
    await show(tester);

    await tester.tap(find.text('Copy'));
    await tester.pump();
    await show(tester, action: false);
    write.complete();
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
