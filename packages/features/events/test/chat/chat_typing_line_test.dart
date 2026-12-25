import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_typing_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

LiveTopicFrame _typing(String userId) =>
    LiveTopicFrame(event: 'chat:typing', data: {'userId': userId});

/// Who is typing in an event's chat (#1438): the line over the field, and what
/// the page tells of the viewer's own.
void main() {
  final line = find.byKey(ChatTypingLine.lineKey);
  final field = find.byKey(ChatComposer.fieldKey);

  group('the line', () {
    Future<void> show(
      WidgetTester tester,
      List<String> typing, {
      double width = 800,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        locale: const Locale('en', 'US'),
        localizationsDelegates: EventsLocalizations.localizationsDelegates,
        supportedLocales: EventsLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ChatTypingLine(
                typing: typing,
                names: ChatNames(
                  timeline: const ChatTimeline.empty(),
                  roster: chatEvent().snapshot.attendees!,
                  dates: const [],
                  now: ChatHarness.today,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    for (final (typing, words) in [
      (<String>[], ''),
      (['ada'], 'Ada is typing'),
      (['ada', 'bo'], 'Ada and Bo are typing'),
      (['bo', 'ada'], 'Bo and Ada are typing'),
      (['ada', 'bo', 'cy'], 'Several people are typing'),
      (['zz'], 'Someone is typing'),
      (['ada', 'zz'], 'Several people are typing'),
      (['zz', 'yy'], 'Several people are typing'),
    ]) {
      testWidgets('says "$words" of $typing', (tester) async {
        await show(tester, typing);

        expect(tester.widget<Text>(line).data, words);
      });
    }

    for (final scale in [1.0, 2.0]) {
      testWidgets('keeps one height at $scale text, empty or full', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await show(tester, const [], width: 120);
        final empty = tester.getSize(line).height;
        expect(empty, greaterThan(0));

        for (final typing in [
          ['ada'],
          ['ada', 'bo', 'cy'],
        ]) {
          await show(tester, typing, width: 120);
          expect(tester.getSize(line).height, empty, reason: '$typing');
          expect(tester.takeException(), isNull);
        }
        // Every glyph of the test font is as tall as the next, so the heights
        // above can't show what a taller one, as in a name, would do.
        expect(
          tester.widget<Text>(line).strutStyle?.forceStrutHeight,
          isTrue,
        );
      });
    }

    testWidgets('gives a screen reader its whole sentence, though cut short, '
        'and announces nothing', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester, ['ada', 'bo'], width: 60);

      final node = tester.getSemantics(line);
      expect(node.label, 'Ada and Bo are typing');
      expect(node.flagsCollection.isLiveRegion, isFalse);
      semantics.dispose();
    });
  });

  group('on the page', () {
    /// Whether [node] or any above it is a live region.
    bool isAnnounced(SemanticsNode? node) =>
        node != null &&
        (node.flagsCollection.isLiveRegion || isAnnounced(node.parent));

    testWidgets('names who is typing, and no live region says so', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final chat = ChatHarness();
      await chat.open(tester);

      await chat.hear(tester, _typing('ada'));
      expect(tester.widget<Text>(line).data, 'Ada is typing');
      expect(find.bySemanticsLabel('Ada is typing'), findsOneWidget);
      expect(isAnnounced(tester.getSemantics(line)), isFalse);

      await chat.hear(tester, _typing('bo'));
      expect(tester.widget<Text>(line).data, 'Ada and Bo are typing');

      await tester.pump(const Duration(seconds: 6));
      expect(tester.widget<Text>(line).data, '');
      semantics.dispose();
      await chat.close(tester);
    });

    for (final (size, scale) in [
      (const Size(360, 700), 1.0),
      (const Size(320, 640), 2.0),
    ]) {
      testWidgets('nothing moves as people start typing, at ${size.width}dp × '
          '$scale', (tester) async {
        useViewSize(tester, size);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final chat = ChatHarness();
        chat.server.post('hello', by: FakeEventChatServer.bo);
        await chat.open(tester);
        final message = find.byKey(ChatMessageRow.menuKey('m1'));
        List<Rect> rects() => [
          tester.getRect(line),
          tester.getRect(field),
          tester.getRect(message),
        ];
        final empty = rects();

        for (final id in ['ada', 'bo', 'cy']) {
          await chat.hear(tester, _typing(id));
        }

        expect(tester.widget<Text>(line).data, 'Several people are typing');
        // The line keeps its width to itself; where it is, and what is
        // around it, stays.
        expect(rects().map((rect) => rect.top), empty.map((rect) => rect.top));
        expect(
          rects().map((rect) => rect.height),
          empty.map((rect) => rect.height),
        );
        expect(tester.takeException(), isNull);
        await chat.close(tester);
      });
    }

    testWidgets("tells of the viewer's typing in a new message", (
      tester,
    ) async {
      final chat = ChatHarness();
      await chat.open(tester);

      await tester.enterText(field, 'h');
      await tester.pump();

      expect(chat.topics!.current.signals, ['typing']);
      await chat.close(tester);
    });

    testWidgets('tells of none for an edit', (tester) async {
      final chat = ChatHarness();
      chat.server.post('mine', by: FakeEventChatServer.me);
      await chat.open(tester);
      await tester.tap(find.byKey(ChatMessageRow.menuKey('m1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ChatMessageRow.editKey('m1')));
      await tester.pumpAndSettle();

      await tester.enterText(field, 'mine, changed');
      await tester.pump();

      expect(chat.topics!.current.signals, isEmpty);
      await chat.close(tester);
    });

    testWidgets('tells of none as a failed message is taken back', (
      tester,
    ) async {
      var now = ChatHarness.today;
      final chat = ChatHarness(now: () => now);
      await chat.open(tester);
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.messageEmpty,
        ),
      );
      await tester.enterText(field, '<!-- x -->');
      await tester.pump();
      await tester.tap(find.byKey(ChatComposer.sendKey));
      await tester.pumpAndSettle();
      final key = chat.server.sends.single.key;
      final sent = [...chat.topics!.current.signals];
      // Long enough that another would go out.
      now = now.add(const Duration(seconds: 3));

      await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(field).controller!.text,
        '<!-- x -->',
      );
      expect(chat.topics!.current.signals, sent);
      await chat.close(tester);
    });
  });
}
