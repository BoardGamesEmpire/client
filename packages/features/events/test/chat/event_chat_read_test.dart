import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_date_choice.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

/// Marking a chat read as it is read, and the line above what is new (#1439).
void main() {
  const offline = EventChatTransientException('offline');

  final newMessages = find.byKey(EventChatScreen.newMessagesKey);
  final divider = find.byKey(EventChatScreen.newDividerKey);
  // By predicate: the page's is a subclass.
  final page = find.byWidgetPredicate((widget) => widget is CustomScrollView);

  Finder row(int sequence) =>
      find.byKey(EventChatScreen.messageKey('m$sequence'));

  ChatStanding standing(int read, [int unread = 0]) =>
      ChatStanding(lastReadSequence: read, unreadCount: unread);

  /// A chat of [count] messages, all Ada's.
  ChatHarness chatOf(int count, {bool live = true, String? date}) =>
      ChatHarness(live: live, date: date)..server.fill(count, date: date);

  /// The cached event, saying the chat was read up to [read].
  EventDetail eventAt(int read, {List<EventOccurrence> dates = const []}) =>
      chatEvent(dates: dates).copyWith(chat: standing(read, 1));

  /// Past the least time between two marks.
  Future<void> later(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  Future<void> arrive(
    WidgetTester tester,
    ChatHarness chat,
    String body,
  ) async {
    chat.server.post(body);
    await tester.pumpAndSettle();
  }

  Future<void> scrollUp(WidgetTester tester, [double by = 400]) async {
    await tester.drag(page, Offset(0, by));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String? date) async {
    await tester.tap(find.byKey(ChatDateChoice.buttonKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ChatDateChoice.itemKey(date)));
    await tester.pumpAndSettle();
  }

  Future<void> lifecycle(
    WidgetTester tester,
    List<AppLifecycleState> states,
  ) async {
    states.forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
  }

  group('marking as read', () {
    testWidgets('opening a chat marks its newest message, and saves what the '
        'server answers', (tester) async {
      final chat = chatOf(5);

      await chat.open(tester);

      expect(chat.server.marks, [5]);
      expect(chat.saved, [standing(5)]);
      await chat.close(tester);
    });

    testWidgets('an arrival at the foot is marked too', (tester) async {
      final chat = chatOf(5);
      await chat.open(tester);
      await later(tester);

      await arrive(tester, chat, 'six');

      expect(chat.server.marks, [5, 6]);
      await chat.close(tester);
    });

    testWidgets('a chat left within a second is still marked read', (
      tester,
    ) async {
      final chat = chatOf(5);
      await chat.open(tester);
      chat.server.post('six');
      await tester.pump();
      await tester.pump();
      expect(chat.server.marks, [5], reason: 'the second mark waits');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      expect(chat.server.marks, [5, 6]);
      expect(chat.saved.last, standing(6));
    });

    testWidgets('a chat left while its mark is out saves the answer', (
      tester,
    ) async {
      final chat = chatOf(5);
      final hold = Completer<void>();
      chat.server.holdMark = () => hold.future;
      await chat.open(tester);
      expect(chat.server.marks, [5]);
      expect(chat.saved, isEmpty);

      await tester.pumpWidget(const SizedBox());
      hold.complete();
      await tester.pump();

      expect(chat.saved, [standing(5)]);
    });

    testWidgets('leaving with messages held back asks for their count', (
      tester,
    ) async {
      final chat = chatOf(40);
      await chat.open(tester);
      await scrollUp(tester);
      await arrive(tester, chat, 'unseen');

      await chat.close(tester);

      expect(chat.server.marks, [40, 40]);
      expect(chat.saved.last, standing(40, 1));
    });

    testWidgets('scrolled up, an arrival is not marked until the reader goes '
        'to it', (tester) async {
      final chat = chatOf(40);
      await chat.open(tester);
      await scrollUp(tester);
      await later(tester);

      await arrive(tester, chat, 'new');
      await later(tester);
      expect(chat.server.marks, [40]);

      await tester.tap(newMessages);
      await tester.pumpAndSettle();

      expect(chat.server.marks, [40, 41]);
      await chat.close(tester);
    });

    testWidgets('scrolling back to the foot marks what was held back', (
      tester,
    ) async {
      final chat = chatOf(40);
      await chat.open(tester);
      await scrollUp(tester);
      await later(tester);
      await arrive(tester, chat, 'new');

      await scrollUp(tester, -2000);

      expect(chat.server.marks, [40, 41]);
      await chat.close(tester);
    });

    testWidgets('with a date chosen nothing is marked, and widening marks the '
        'newest', (tester) async {
      final chat = chatOf(5, date: 'o1')
        ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      await chat.open(tester);
      await arrive(tester, chat, 'for another date');
      await later(tester);
      expect(chat.server.marks, isEmpty);

      await choose(tester, null);

      expect(chat.server.marks, [6]);
      await chat.close(tester);
    });

    testWidgets(
      'narrowing to a date after a mark asks for no count on leaving',
      (
        tester,
      ) async {
        final chat = chatOf(5)
          ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)]);
        await chat.open(tester);
        await choose(tester, 'o1');
        await arrive(tester, chat, 'six');

        await chat.close(tester);

        expect(chat.server.marks, [5]);
      },
    );

    testWidgets('with the app out of the foreground an arrival waits for it', (
      tester,
    ) async {
      final chat = chatOf(5);
      await chat.open(tester);
      await later(tester);

      // Inactive still draws, so the page is asked and says no.
      await lifecycle(tester, [AppLifecycleState.inactive]);
      await arrive(tester, chat, 'six');
      await later(tester);
      expect(chat.server.marks, [5]);
      await lifecycle(tester, [AppLifecycleState.resumed]);
      expect(chat.server.marks, [5, 6]);

      await later(tester);
      await lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);
      await arrive(tester, chat, 'seven');
      await later(tester);
      expect(chat.server.marks, [5, 6]);

      await lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      expect(chat.server.marks, [5, 6, 7]);
      await chat.close(tester);
    });

    testWidgets('under a pushed page an arrival waits for its pop', (
      tester,
    ) async {
      final chat = chatOf(5);
      await chat.open(tester);
      await later(tester);
      final navigator =
          Navigator.of(tester.element(find.byType(EventChatScreen)))..push(
            MaterialPageRoute<void>(builder: (_) => const Scaffold()),
          );
      await tester.pumpAndSettle();
      await arrive(tester, chat, 'six');
      await later(tester);
      expect(chat.server.marks, [5]);

      navigator.pop();
      await tester.pumpAndSettle();

      expect(chat.server.marks, [5, 6]);
      await chat.close(tester);
    });

    // In the app the chat is on the shell's navigator, and pop-ups are on the
    // root one, so the chat's own route stays current under them.
    testWidgets('under a pop-up on the navigator outside, an arrival waits for '
        'it to close', (tester) async {
      final chat = chatOf(5);
      await chat.open(tester, nested: true);
      await later(tester);
      final root = tester.state<NavigatorState>(find.byType(Navigator).first);

      unawaited(
        showDialog<void>(
          context: root.context,
          builder: (_) => const AlertDialog(content: Text('over it')),
        ),
      );
      await tester.pumpAndSettle();
      await arrive(tester, chat, 'six');
      await later(tester);
      expect(chat.server.marks, [5]);

      root.pop();
      await tester.pumpAndSettle();

      expect(chat.server.marks, [5, 6]);
      await chat.close(tester);
    });

    testWidgets('offline at the foot, it is marked once the chat is joined '
        'again, and not asked over and over meanwhile', (tester) async {
      final chat = chatOf(5);
      await chat.open(tester);
      await later(tester);

      chat.server.markErrors.add(offline);
      await arrive(tester, chat, 'six');
      await tester.pump(const Duration(minutes: 1));
      expect(chat.server.marks, [5, 6]);
      expect(chat.saved, [standing(5)]);

      chat.server.markErrors.add(offline);
      await chat.hear(tester, const LiveTopicInterrupted());
      await tester.pump(const Duration(minutes: 1));
      expect(chat.server.marks, [5, 6, 6]);

      await chat.join(tester);
      await tester.pumpAndSettle();

      expect(chat.server.marks, [5, 6, 6, 6]);
      expect(chat.saved.last, standing(6));
      await chat.close(tester);
    });

    testWidgets('with no live topic, it is marked once the device is back '
        'online', (tester) async {
      final chat = chatOf(5, live: false);
      chat.server.markErrors.add(offline);
      await chat.open(tester, offline: true);
      await tester.pump(const Duration(minutes: 1));
      expect(chat.server.marks, [5]);

      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();

      expect(chat.server.marks, [5, 5]);
      expect(chat.saved, [standing(5)]);
      await chat.close(tester);
    });

    testWidgets('a message the server keeps from this reader does not hold the '
        'mark back', (tester) async {
      final chat = chatOf(5);
      chat.server.withheld.add(3);

      await chat.open(tester);

      expect(chat.server.marks, [5]);
      await chat.close(tester);
    });

    testWidgets('a missing message is marked past once the server has been '
        'asked for it', (tester) async {
      final chat = chatOf(5);
      await chat.open(tester);
      await later(tester);

      chat.server
        ..withheld.add(6)
        ..post('kept back', frame: false);
      await arrive(tester, chat, 'seven');
      expect(chat.server.marks, [5], reason: 'six may still be on its way');

      // The wait for it, and the read.
      await later(tester);

      expect(chat.server.marks, [5, 7]);
      await chat.close(tester);
    });

    testWidgets('a chat that is turned off is marked no more, on leaving '
        'either', (tester) async {
      final chat = chatOf(40);
      await chat.open(tester);
      await scrollUp(tester);
      await later(tester);
      await arrive(tester, chat, 'held back');

      await chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      );
      await chat.close(tester);

      expect(chat.server.marks, [40]);
    });

    testWidgets('a chat with nothing in it marks nothing', (tester) async {
      final chat = ChatHarness();

      await chat.open(tester);
      await chat.close(tester);

      expect(chat.server.marks, isEmpty);
    });
  });

  group('the new messages line', () {
    /// Whether the line sits between the rows of [above] and [below].
    void expectBetween(WidgetTester tester, int above, int below) {
      final line = tester.getCenter(divider).dy;
      expect(line, greaterThan(tester.getBottomLeft(row(above)).dy - 1));
      expect(line, lessThan(tester.getTopLeft(row(below)).dy + 1));
    }

    testWidgets('sits above the first unread message, and stays once the chat '
        'is marked and more arrives', (tester) async {
      final chat = chatOf(5)..event = eventAt(2);

      await chat.open(tester);

      expect(chat.saved, [standing(5)], reason: 'the cache says 5 now');
      expect(find.text('New messages'), findsOneWidget);
      expectBetween(tester, 2, 3);
      // What is under it starts a new run.
      expect(find.text('Ada'), findsNWidgets(2));

      await later(tester);
      await arrive(tester, chat, 'six');

      expectBetween(tester, 2, 3);
      expect(divider, findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('is plain text, neither a live region nor a heading', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = chatOf(5)..event = eventAt(2);
      await chat.open(tester);

      final node = tester.getSemantics(find.text('New messages'));

      expect(node.label, 'New messages');
      expect(node.flagsCollection.isLiveRegion, isFalse);
      expect(node.flagsCollection.isHeader, isFalse);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('passes over what was deleted and what the viewer wrote', (
      tester,
    ) async {
      final chat = chatOf(2);
      chat.server
        ..post('mine', by: FakeEventChatServer.me)
        ..post('gone')
        ..remove(4)
        ..post('theirs');
      chat.event = eventAt(2);

      await chat.open(tester);

      expectBetween(tester, 4, 5);
      await chat.close(tester);
    });

    testWidgets('is not there with nothing unread, and a later arrival gets '
        'none', (tester) async {
      final chat = chatOf(5)..event = eventAt(5);
      await chat.open(tester);
      expect(divider, findsNothing);

      await later(tester);
      await arrive(tester, chat, 'six');

      expect(divider, findsNothing);
      await chat.close(tester);
    });

    testWidgets('is not there where only the viewer wrote since', (
      tester,
    ) async {
      final chat = chatOf(2);
      chat.server
        ..post('mine', by: FakeEventChatServer.me)
        ..post('mine again', by: FakeEventChatServer.me);
      chat.event = eventAt(2);

      await chat.open(tester);

      expect(divider, findsNothing);
      await chat.close(tester);
    });

    testWidgets('is not there with a date chosen, and is once it is widened', (
      tester,
    ) async {
      final chat = chatOf(5, date: 'o1')
        ..event = eventAt(2, dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      await chat.open(tester);
      expect(divider, findsNothing);

      await choose(tester, null);

      expect(divider, findsOneWidget);
      expectBetween(tester, 2, 3);

      await choose(tester, 'o1');
      expect(divider, findsNothing);
      await chat.close(tester);
    });

    testWidgets('opened on a date, is above what is unread of the others once '
        'it is widened', (tester) async {
      final chat = chatOf(3, date: 'o1')
        ..event = eventAt(3, dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      chat.server.fill(2, date: 'o2');
      await chat.open(tester);

      await choose(tester, null);

      expectBetween(tester, 3, 4);
      await chat.close(tester);
    });

    for (final (deleted, read) in [(3, 2), (5, 4)]) {
      testWidgets('stays where it is when the message under it, $deleted of 5, '
          'is deleted', (tester) async {
        final chat = chatOf(5)..event = eventAt(read);
        await chat.open(tester);
        expectBetween(tester, read, deleted);

        chat.server.remove(deleted);
        await tester.pumpAndSettle();

        expect(divider, findsOneWidget);
        expectBetween(tester, read, deleted);
        await chat.close(tester);
      });
    }

    testWidgets('comes back where it was after a date is chosen and left', (
      tester,
    ) async {
      final chat = chatOf(5, date: 'o1')
        ..event = eventAt(2, dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      await chat.open(tester);
      await choose(tester, null);
      expectBetween(tester, 2, 3);

      await choose(tester, 'o1');
      expect(divider, findsNothing);
      chat.server.remove(3);
      await tester.pumpAndSettle();
      await choose(tester, null);

      expectBetween(tester, 2, 3);
      // What is under it still starts a new run.
      expect(find.text('Ada'), findsNWidgets(2));
      await chat.close(tester);
    });

    testWidgets('is not placed by an edit heard while the chat is being read '
        'again', (tester) async {
      final chat = chatOf(80)
        ..event = eventAt(10, dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      await chat.open(tester);
      await choose(tester, 'o1');
      final hold = Completer<void>();
      chat.server.hold = () => hold.future;
      // By pumps: a read in progress never settles.
      Future<void> pumps() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.tap(find.byKey(ChatDateChoice.buttonKey));
      await pumps();
      await tester.tap(find.byKey(ChatDateChoice.itemKey(null)));
      await pumps();
      chat.server.rewrite(70, 'edited');
      await pumps();
      // The edit's row is all the page holds, under its spinner.
      expect(
        find.byKey(EventChatScreen.messageKey('m70'), skipOffstage: false),
        findsOneWidget,
      );
      chat.server.hold = null;
      hold.complete();
      await tester.pumpAndSettle();

      // Built, on screen or just off it, and no line.
      expect(
        find.byKey(EventChatScreen.messageKey('m70'), skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.byKey(EventChatScreen.newDividerKey, skipOffstage: false),
        findsNothing,
      );
      await chat.close(tester);
    });

    testWidgets('waits for the first unread message to be loaded', (
      tester,
    ) async {
      final chat = chatOf(80)..event = eventAt(10);
      await chat.open(tester);
      // To the top of what is loaded, where the line would be.
      final older = find.byKey(EventChatScreen.olderKey);
      await tester.scrollUntilVisible(older, 500, scrollable: _list(page));
      await tester.pumpAndSettle();
      expect(divider, findsNothing);

      await tester.tap(older);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(divider, 300, scrollable: _list(page));
      // The line is brought in at the foot of the view, so on to what is
      // under it.
      await scrollUp(tester, -200);

      expectBetween(tester, 10, 11);
      await chat.close(tester);
    });

    testWidgets('is not there where no cached event says where the chat was '
        'read to, nor once one says it after a mark', (tester) async {
      final chat = chatOf(5);
      await chat.open(tester);
      expect(chat.server.marks, [5]);

      chat.cache(eventAt(2));
      await tester.pumpAndSettle();

      expect(divider, findsNothing);
      await chat.close(tester);
    });

    testWidgets('takes its place from the first cached event that says one', (
      tester,
    ) async {
      final chat = chatOf(5);
      final hold = Completer<void>();
      chat.server.holdMark = () => hold.future;
      await chat.open(tester);
      expect(divider, findsNothing);

      chat.cache(eventAt(2));
      await tester.pumpAndSettle();
      expectBetween(tester, 2, 3);

      chat.cache(eventAt(4));
      await tester.pumpAndSettle();

      expectBetween(tester, 2, 3);
      hold.complete();
      await chat.close(tester);
    });

    testWidgets('fits at 320dp × 2.0', (tester) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final chat = chatOf(5)..event = eventAt(4);

      await chat.open(tester);

      expect(divider, findsOneWidget);
      expect(tester.takeException(), isNull);
      await chat.close(tester);
    });

    group('accessibility audit', () {
      late ChatHarness chat;

      auditScreen(
        'new messages',
        pump: (tester, theme) async {
          chat = chatOf(5)..event = eventAt(2);
          addTearDown(() => chat.close(tester));
          await chat.open(tester, theme: theme);
        },
      );
    });
  });
}

/// The message list's own scrollable: the footer has others.
Finder _list(Finder page) => find
    .descendant(
      of: page,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.up,
      ),
    )
    .first;
