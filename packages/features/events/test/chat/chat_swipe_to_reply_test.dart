import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_reactors_popup.dart';
import 'package:events/src/chat/chat_swipe_to_reply.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  Finder said(String text) => find.textContaining(text, findRichText: true);

  /// Moves a pointer from [at] through each of [moves] in small steps, and
  /// lets go.
  Future<void> drag(
    WidgetTester tester,
    Offset at,
    List<Offset> moves, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final pointer = await tester.startGesture(at, kind: kind);
    for (final move in moves) {
      for (var i = 0; i < 10; i++) {
        await pointer.moveBy(move / 10);
        await tester.pump(const Duration(milliseconds: 10));
      }
    }
    await pointer.up();
    await tester.pumpAndSettle();
  }

  group('on the page', () {
    ChatHarness one([String text = 'hers']) => ChatHarness()..server.post(text);

    void expectReply(WidgetTester tester, {required bool started}) {
      expect(
        find.text('Replying to Ada'),
        started ? findsOneWidget : findsNothing,
      );
      if (started) expect(focusIsWithin(field), isTrue);
    }

    for (final (name, moves, replies) in [
      ('80dp to the right replies', [const Offset(80, 0)], true),
      ('40dp does not', [const Offset(40, 0)], false),
      ('80dp to the left does not', [const Offset(-80, 0)], false),
      (
        '80dp to the right and back to 20dp does not',
        [const Offset(80, 0), const Offset(-60, 0)],
        false,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final chat = one();
        await chat.open(tester);
        await drag(tester, tester.getCenter(said('hers')), moves);
        expectReply(tester, started: replies);
        await chat.close(tester);
      });
    }

    for (final kind in [
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    ]) {
      testWidgets('a ${kind.name} replies too', (tester) async {
        final chat = one();
        await chat.open(tester);
        await drag(tester, tester.getCenter(said('hers')), [
          const Offset(80, 0),
        ], kind: kind);
        expectReply(tester, started: true);
        await chat.close(tester);
      });
    }

    testWidgets("a finger's drag replies under a desktop's selection region, "
        "and a mouse's selects text", (tester) async {
      final copies = captureClipboardCopies();
      final chat = one('Who is bringing the expansion');
      await chat.open(tester, theme: pointerPlatformTheme());
      final text = tester.getRect(said('expansion'));

      await mouseDrag(
        tester,
        text.centerLeft + const Offset(1, 0),
        text.centerLeft + const Offset(161, 0),
      );
      await sendCopyShortcut(tester);
      expect(copies.single, startsWith('Who is'));
      expectReply(tester, started: false);

      await drag(tester, text.center, [const Offset(80, 0)]);
      expectReply(tester, started: true);
      await chat.close(tester);
    });

    testWidgets('one that begins on a link, on who wrote it or on a reaction '
        'replies, and presses nothing', (tester) async {
      final chat = one('[the list](https://example.com/list)');
      final heart = ChatEmoji.redHeart.character;
      chat.server.reactAs(1, 'bo', heart);
      await chat.open(tester);
      for (final from in [
        said('the list'),
        find.byKey(ChatMessageRow.authorKey('m1')),
        find.byKey(ChatMessageRow.reactionKey('m1', heart)),
      ]) {
        await drag(tester, tester.getCenter(from), [const Offset(80, 0)]);
        expectReply(tester, started: true);
        await tester.tap(find.byKey(ChatComposer.cancelReplyKey));
        await tester.pumpAndSettle();
      }
      expect(chat.opened, isEmpty);
      expect(chat.people, isEmpty);
      expect(find.byType(ChatReactorsList), findsNothing);
      await chat.close(tester);
    });

    testWidgets('one that is mostly down the page scrolls it, and moves no '
        'message aside', (tester) async {
      final chat = ChatHarness();
      for (var i = 1; i <= 30; i++) {
        chat.server.post('message $i');
      }
      await chat.open(tester);
      final before = tester.getTopLeft(said('message 28'));
      final pointer = await tester.startGesture(before + const Offset(20, 5));
      for (var i = 0; i < 10; i++) {
        await pointer.moveBy(const Offset(6, 12));
        await tester.pump(const Duration(milliseconds: 10));
        expect(tester.getTopLeft(said('message 28')).dx, before.dx);
      }
      expect(tester.getTopLeft(said('message 28')).dy, greaterThan(before.dy));
      await pointer.up();
      await tester.pumpAndSettle();
      expectReply(tester, started: false);
      await chat.close(tester);
    });

    testWidgets('a deleted message does not move, nor one while an edit '
        'saves', (tester) async {
      final chat = one();
      chat.server
        ..post('mine', by: FakeEventChatServer.me)
        ..post('gone')
        ..remove(3);
      await chat.open(tester);

      Future<void> expectStill(String text) async {
        final at = tester.getTopLeft(said(text));
        final pointer = await tester.startGesture(
          tester.getCenter(said(text)),
        );
        for (var i = 0; i < 8; i++) {
          await pointer.moveBy(const Offset(10, 0));
          await tester.pump();
        }
        expect(tester.getTopLeft(said(text)), at);
        await pointer.up();
        await tester.pump();
        expect(find.text('Replying to Ada'), findsNothing);
      }

      await expectStill('Message deleted');

      await tester.tap(find.byKey(ChatMessageRow.menuKey('m2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ChatMessageRow.editKey('m2')));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'changed');
      await tester.pump();
      final answer = Completer<void>();
      chat.server
        ..hold = (() => answer.future)
        ..onFrame = null;
      await tester.tap(find.byKey(ChatComposer.sendKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await expectStill('hers');
      answer.complete();
      await chat.close(tester);
    });

    testWidgets('a page that goes from under a resting finger goes without an '
        'error', (tester) async {
      final chat = one();
      await chat.open(tester);
      final pointer = await tester.startGesture(tester.getCenter(said('hers')));
      await tester.pump(const Duration(milliseconds: 20));
      await chat.close(tester);
      expect(tester.takeException(), isNull);
      await pointer.up();
    });

    testWidgets("on iOS a swipe from the screen's edge goes back, and starts "
        'no reply', (tester) async {
      final chat = one();
      await tester.pumpWidget(
        chat.page(
          theme: pointerPlatformTheme(platform: TargetPlatform.iOS),
          pushed: true,
        ),
      );
      await tester.pump();
      await chat.join(tester);
      await tester.pumpAndSettle();
      final y = tester.getCenter(said('hers')).dy;
      await drag(tester, Offset(5, y), [const Offset(500, 0)]);
      expect(find.text(ChatHarness.beneath), findsOneWidget);
      expect(said('hers'), findsNothing);
      expect(find.text('Replying to Ada'), findsNothing);
      await chat.close(tester);
    });
  });

  group('by itself', () {
    late int replies;
    setUp(() => replies = 0);
    final message = find.text('message');

    Widget host({
      TextDirection direction = TextDirection.ltr,
      bool reduceMotion = false,
      bool offered = true,
    }) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Directionality(
          textDirection: direction,
          child: Center(
            child: SizedBox(
              width: 300,
              child: ChatSwipeToReply(
                onReply: offered ? () => replies++ : null,
                child: const Text('message'),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('right to left, it is to the left', (tester) async {
      await tester.pumpWidget(host(direction: TextDirection.rtl));
      final at = tester.getCenter(message);
      await drag(tester, at, [const Offset(80, 0)]);
      expect(replies, 0);
      await drag(tester, at, [const Offset(-80, 0)]);
      expect(replies, 1);
    });

    testWidgets('what is dragged follows as far as it has to go and no '
        'further, one tick says it is there, and it goes back', (tester) async {
      final ticks = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            ticks.add(call.arguments as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(host());
      final start = tester.getTopLeft(message).dx;
      final pointer = await tester.startGesture(tester.getCenter(message));
      Future<double> by(double dx) async {
        await pointer.moveBy(Offset(dx, 0));
        await tester.pump();
        return tester.getTopLeft(message).dx - start;
      }

      expect(await by(40), 40);
      expect(ticks, isEmpty);
      expect(await by(60), ChatSwipeToReply.threshold);
      expect(await by(-60), 40);
      expect(await by(60), ChatSwipeToReply.threshold);
      expect(ticks, ['HapticFeedbackType.lightImpact']);

      await pointer.up();
      expect(replies, 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.getTopLeft(message).dx - start,
        inExclusiveRange(0, ChatSwipeToReply.threshold),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(message).dx, start);
    });

    testWidgets('under reduced motion it is back at once', (tester) async {
      await tester.pumpWidget(host(reduceMotion: true));
      final start = tester.getTopLeft(message).dx;
      final pointer = await tester.startGesture(tester.getCenter(message));
      await pointer.moveBy(const Offset(80, 0));
      await tester.pump();
      await pointer.up();
      await tester.pump();
      expect(tester.getTopLeft(message).dx, start);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(replies, 1);
    });

    testWidgets('one that ends its offer mid-drag puts it back', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      final start = tester.getTopLeft(message).dx;
      final pointer = await tester.startGesture(tester.getCenter(message));
      await pointer.moveBy(const Offset(80, 0));
      await tester.pump();
      await tester.pumpWidget(host(offered: false));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(message).dx, start);
      await pointer.up();
      await tester.pumpAndSettle();
      expect(replies, 0);
    });

    testWidgets('one the system takes goes back, and does not reply', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      final start = tester.getTopLeft(message).dx;
      final pointer = await tester.startGesture(tester.getCenter(message));
      await pointer.moveBy(const Offset(100, 0));
      await tester.pump();
      await pointer.cancel();
      await tester.pumpAndSettle();
      expect(replies, 0);
      expect(tester.getTopLeft(message).dx, start);

      await drag(tester, tester.getCenter(message), [const Offset(80, 0)]);
      expect(replies, 1);
    });

    testWidgets("a pen's button pressed on the way ends it without a reply", (
      tester,
    ) async {
      await tester.pumpWidget(host());
      final start = tester.getTopLeft(message).dx;
      final pointer = await tester.startGesture(
        tester.getCenter(message),
        pointer: 7,
        kind: PointerDeviceKind.stylus,
      );
      await pointer.moveBy(const Offset(100, 0));
      await tester.pump();
      await tester.sendEventToBinding(
        PointerMoveEvent(
          pointer: 7,
          kind: PointerDeviceKind.stylus,
          position: tester.getCenter(message),
          buttons: kPrimaryStylusButton | kPrimaryButton,
        ),
      );
      await tester.pumpAndSettle();
      expect(replies, 0);
      expect(tester.getTopLeft(message).dx, start);
      await pointer.up();
      await tester.pumpAndSettle();
      expect(replies, 0);
    });

    testWidgets('a screen reader meets the message alone', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host());
      expect(
        tester.getSemantics(message),
        isSemantics(
          label: 'message',
          hasScrollLeftAction: false,
          hasScrollRightAction: false,
        ),
      );
      handle.dispose();
    });
  });
}
