import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_date_choice.dart';
import 'package:events/src/chat/chat_mention_suggestions.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_status_line.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';
import '../support/fake_event_remote.dart';

void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  final send = find.byKey(ChatComposer.sendKey);
  final newMessages = find.byKey(EventChatScreen.newMessagesKey);
  // By predicate: the page's is a subclass.
  final page = find.byWidgetPredicate((widget) => widget is CustomScrollView);
  const closed = Key('event_chat.closed');

  Finder row(int sequence) =>
      find.byKey(EventChatScreen.messageKey('m$sequence'));

  ScrollPosition list(WidgetTester tester) => tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .map((state) => state.position)
      .firstWhere((position) => position.axisDirection == AxisDirection.up);

  /// Draws what the bloc has said, and lets no time pass.
  Future<void> show(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  Future<void> scrollUp(WidgetTester tester, [double by = 400]) async {
    await tester.drag(page, Offset(0, by));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
  }

  Future<void> write(WidgetTester tester, String text) async {
    await type(tester, text);
    await tester.tap(send);
    await tester.pumpAndSettle();
  }

  Future<void> reply(WidgetTester tester, String id) async {
    final menu = find.byKey(ChatMessageRow.menuKey(id));
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ChatMessageRow.replyKey(id)));
    await tester.pumpAndSettle();
  }

  group('reading', () {
    testWidgets('the newest message is at the foot, and each says who wrote it '
        'and when', (tester) async {
      final chat = ChatHarness();
      chat.server
        ..post('first', at: DateTime(2026, 12, 21, 9))
        ..post(
          'second',
          by: FakeEventChatServer.bo,
          at: DateTime(2026, 12, 22, 9, 30),
        );
      await chat.open(tester);

      expect(find.text('Chat: Catan night'), findsOneWidget);
      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('Mon, Dec 21 · 9:00 AM'), findsOneWidget);
      expect(find.text('9:30 AM'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('first')).dy,
        lessThan(tester.getTopLeft(find.text('second')).dy),
      );
      expect(find.byKey(EventChatScreen.startKey), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a line break in a message shows as one', (tester) async {
      final chat = ChatHarness();
      chat.server.post('one\ntwo');
      await chat.open(tester);

      expect(find.text('one\ntwo', findRichText: true), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a run by one author draws the name once, and says it each '
        'time', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = ChatHarness();
      chat.server
        ..post('one')
        ..post('two')
        ..post(
          'much later',
          at: FakeEventChatServer.start.add(
            const Duration(hours: 2),
          ),
        );
      await chat.open(tester);

      expect(find.text('Ada'), findsNWidgets(2));
      final second = find.ancestor(
        of: find.textContaining('two', findRichText: true),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              (widget.properties.label ?? '').startsWith('Ada, '),
        ),
      );
      expect(second, findsOneWidget);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('a run ends where the date a message is for changes, a removed '
        'one too', (tester) async {
      final chat = ChatHarness();
      ChatOccurrenceTag removed(String label) =>
          ChatOccurrenceTag(removed: true, label: label);
      for (final (index, tag) in [
        null,
        removed('Friday'),
        removed('Friday'),
        removed('Saturday'),
        const ChatOccurrenceTag(removed: false, id: 'o1', label: 'Finals'),
        // The same date, renamed since.
        const ChatOccurrenceTag(removed: false, id: 'o1', label: 'The final'),
      ].indexed) {
        chat.server.post('text $index');
        chat.server.rows[index] = chat.server.rows[index].copyWith(
          occurrence: tag,
          createdAt: FakeEventChatServer.start,
        );
      }
      await chat.open(tester);

      expect(find.text('Ada'), findsNWidgets(4));
      expect(find.textContaining('For Friday'), findsOneWidget);
      expect(find.textContaining('For Saturday'), findsOneWidget);
      expect(find.textContaining('For Finals'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('names what is missing: a deleted user, a deleted message, a '
        'quote out of reach', (tester) async {
      final chat = ChatHarness();
      chat.server
        ..post('orphan', by: null)
        ..post('SECRET', by: FakeEventChatServer.bo)
        ..remove(2)
        ..post('answer', replyTo: 'm2');
      chat.server.rows.add(
        chat.server
            .post('to nothing', frame: false)
            .copyWith(
              id: 'm9',
              sequence: 9,
              replyTo: const ChatQuote(id: 'gone', sequence: 1, revision: 1),
            ),
      );
      await chat.open(tester);

      expect(find.text('Deleted user'), findsOneWidget);
      expect(find.text('Message deleted'), findsNWidgets(2));
      expect(find.text('Message unavailable'), findsOneWidget);
      expect(find.textContaining('SECRET', findRichText: true), findsNothing);
      await chat.close(tester);
    });

    testWidgets('an edit says so, and tells of the date a message is for', (
      tester,
    ) async {
      final chat = ChatHarness()
        ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      chat.server
        ..post('one', date: 'o1')
        ..rewrite(1, 'one more');
      await chat.open(tester);

      expect(find.textContaining('For o1 · Edited'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a mention is named from the message, then the chat, then the '
        'roster, and else by id', (tester) async {
      final chat = ChatHarness();
      final first = chat.server.post('<@me> <@bo> <@cy> <@zz>');
      chat.server.rows[0] = first.copyWith(
        mentions: const [
          ChatMention(userId: 'me', username: 'me', displayName: 'Mei Lin'),
        ],
      );
      chat.server.post(
        'hello',
        by: FakeEventChatServer.bo.copyWith(displayName: 'Bo B'),
      );
      await chat.open(tester);

      expect(
        find.text('@Mei Lin @Bo B @Cyrus @zz', findRichText: true),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('a mention is named from a quote whose author has left', (
      tester,
    ) async {
      final chat = ChatHarness();
      const gone = ChatAuthor(id: 'zz', username: 'zz', displayName: 'Zoe');
      final quoted = chat.server.post('first', by: gone);
      final answer = chat.server.post('thanks <@zz>', replyTo: quoted.id);
      chat.server.rows
        ..clear()
        ..add(answer);
      await chat.open(tester);

      expect(find.text('thanks @Zoe', findRichText: true), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a picture in a message is its words, and is not fetched', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.post('![a map](https://example.com/map.png)');
      await chat.open(tester);

      expect(
        find.textContaining('Image: a map', findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(Image), findsNothing);
      await chat.close(tester);
    });

    testWidgets('an author opens their profile, and a link leaves the app', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.post('[the list](https://example.com/list)');
      await chat.open(tester);

      await tester.tap(find.byKey(ChatMessageRow.authorKey('m1')));
      expect(chat.people.single.userId, 'ada');
      await tester.tap(find.textContaining('the list', findRichText: true));
      expect(chat.opened, [Uri.parse('https://example.com/list')]);
      await chat.close(tester);
    });

    testWidgets('earlier messages load on request, and a failure offers to '
        'try again', (tester) async {
      final chat = ChatHarness();
      chat.server.fill(60);
      await chat.open(tester);
      final older = find.byKey(EventChatScreen.olderKey);
      await tester.scrollUntilVisible(
        older,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(older);
      await tester.pumpAndSettle();
      expect(find.byKey(EventChatScreen.startKey), findsNothing);

      chat.server.readErrors.add(const EventChatTransientException('x'));
      await tester.tap(older);
      await tester.pumpAndSettle();
      expect(find.text("Couldn't load earlier messages."), findsOneWidget);

      await tester.ensureVisible(older);
      await tester.pumpAndSettle();
      // Its foot: it loses its author's name to the row that comes above it.
      final foot = tester.getBottomLeft(row(11));
      await tester.tap(older);
      await tester.pumpAndSettle();
      expect(chat.server.reads.last.before, 11);
      expect(row(10), findsOneWidget);
      expect(
        tester.getBottomLeft(row(11)),
        foot,
        reason: 'the rows that were there stay where they were',
      );
      await chat.close(tester);
    });

    testWidgets('without a client there is no chat, and no field', (
      tester,
    ) async {
      final chat = ChatHarness();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: EventsLocalizations.localizationsDelegates,
          home: EventChatScreen(
            eventId: 'e1',
            repository: chat.repository,
            remote: null,
            viewerUserId: () => 'me',
            onOpenLink: (_) {},
          ),
        ),
      );
      expect(find.byKey(closed), findsOneWidget);
      expect(field, findsNothing);
    });
  });

  group('when a read fails', () {
    testWidgets('with nothing held it says why, and tries again', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server
        ..post('hello')
        ..readsRefused = const EventChatTransientException('x');
      await chat.open(tester);
      expect(find.text("Couldn't load the chat"), findsOneWidget);

      chat.server.readsRefused = null;
      await tester.tap(find.byKey(EventChatScreen.retryKey));
      await tester.pumpAndSettle();
      expect(find.textContaining('hello', findRichText: true), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('with messages held they stay, under a banner that tries '
        'again', (tester) async {
      final chat = ChatHarness();
      chat.server.post('hello');
      await chat.open(tester);
      chat.server.readsRefused = const EventChatTransientException('x');
      await tester.tap(find.byKey(EventChatScreen.refreshKey));
      await tester.pumpAndSettle();

      expect(find.byKey(EventChatScreen.staleKey), findsOneWidget);
      expect(find.textContaining('hello', findRichText: true), findsOneWidget);

      chat.server.readsRefused = null;
      await tester.tap(find.byKey(EventChatScreen.staleRetryKey));
      await tester.pumpAndSettle();
      expect(find.byKey(EventChatScreen.staleKey), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a chat read as empty says so, and that it may not be now', (
      tester,
    ) async {
      final chat = ChatHarness();
      await chat.open(tester);
      expect(find.byKey(EventChatScreen.emptyKey), findsOneWidget);
      expect(find.byKey(EventChatScreen.staleKey), findsNothing);

      chat.server
        ..post('hello', frame: false)
        ..readsRefused = const EventChatTransientException('x');
      await tester.tap(find.byKey(EventChatScreen.refreshKey));
      await tester.pumpAndSettle();
      expect(find.byKey(EventChatScreen.emptyKey), findsOneWidget);
      expect(find.byKey(EventChatScreen.staleKey), findsOneWidget);

      chat.server.readsRefused = null;
      await tester.tap(find.byKey(EventChatScreen.staleRetryKey));
      await tester.pumpAndSettle();
      expect(find.textContaining('hello', findRichText: true), findsOneWidget);
      expect(find.byKey(EventChatScreen.staleKey), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a refresh shows that it runs, whatever else it changes', (
      tester,
    ) async {
      final chat = ChatHarness();
      await chat.open(tester);
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 403,
          code: EventChatRefusedException.readOnly,
        ),
      );
      await write(tester, 'mine');
      final gate = Completer<void>();
      chat.server.hold = () => gate.future;
      await tester.tap(find.byKey(EventChatScreen.refreshKey));
      await show(tester);
      bool runs() => tester
          .widget<BgeRefreshButton>(find.byType(BgeRefreshButton))
          .refreshing;
      expect(runs(), isTrue);

      gate.complete();
      await tester.pumpAndSettle();
      expect(runs(), isFalse);
      await chat.close(tester);
    });

    testWidgets('a live message does not hide that the rest is missing', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server
        ..fill(40)
        ..readsRefused = const EventChatTransientException('x');
      await chat.open(tester);
      chat.server.post('live');
      await tester.pumpAndSettle();

      expect(row(41), findsOneWidget);
      expect(find.byKey(EventChatScreen.staleKey), findsOneWidget);
      final retry = find.byKey(EventChatScreen.retryKey);
      expect(
        tester.getTopLeft(retry).dy,
        lessThan(tester.getTopLeft(row(41)).dy),
      );

      chat.server.readsRefused = null;
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(row(40), findsOneWidget);
      expect(retry, findsNothing);
      expect(find.byKey(EventChatScreen.staleKey), findsNothing);
      await chat.close(tester);
    });

    testWidgets("nor does the viewer's own, with no live updates", (
      tester,
    ) async {
      final chat = ChatHarness(live: false);
      chat.server
        ..fill(3)
        ..readsRefused = const EventChatTransientException('x');
      await chat.open(tester);
      await write(tester, 'mine');

      expect(find.textContaining('mine', findRichText: true), findsOneWidget);
      expect(find.byKey(EventChatScreen.staleKey), findsOneWidget);
      expect(find.byKey(EventChatScreen.retryKey), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a send while the first read runs leaves it saying so', (
      tester,
    ) async {
      final chat = ChatHarness();
      final held = Completer<void>();
      chat.server
        ..fill(3)
        ..hold = () => held.future;
      await tester.pumpWidget(chat.page());
      await show(tester);
      chat.server.hold = null;
      await type(tester, 'mine');
      await tester.tap(send);
      await show(tester);

      expect(find.textContaining('mine', findRichText: true), findsOneWidget);
      expect(find.byKey(EventChatScreen.loadingKey), findsOneWidget);
      expect(find.byKey(EventChatScreen.startKey), findsNothing);

      held.complete();
      await tester.pumpAndSettle();
      expect(row(3), findsOneWidget);
      expect(find.byKey(EventChatScreen.loadingKey), findsNothing);
      await chat.close(tester);
    });
  });

  group("the reader's place", () {
    testWidgets('a message arriving while scrolled up moves nothing', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester);
      final visible = [
        for (var n = 1; n <= 40; n++)
          if (find.text('text $n').hitTestable().evaluate().isNotEmpty) n,
      ];
      final top = visible.first;
      final before = tester.getTopLeft(row(top));

      chat.server.post('one\n\ntall\n\nmessage');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row(top)), before);
      expect(row(41), findsNothing);
      expect(find.text('1 new message'), findsOneWidget);

      chat.server.post('two');
      chat.server.post('three');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row(top)), before);
      expect(find.text('3 new messages'), findsOneWidget);

      await tester.tap(newMessages);
      await tester.pumpAndSettle();
      expect(list(tester).pixels, 0);
      expect(row(43), findsOneWidget);
      expect(newMessages, findsNothing);
      await chat.close(tester);
    });

    testWidgets("a deleted user's message counts as new where the viewer isn't "
        'known', (tester) async {
      final chat = ChatHarness(viewer: null);
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester);
      chat.server.post('new', by: null);
      await tester.pumpAndSettle();

      expect(find.text('1 new message'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('scrolling back to the foot shows what was held back', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester);
      chat.server.post('new');
      await tester.pumpAndSettle();
      expect(row(41), findsNothing);

      await scrollUp(tester, -2000);
      expect(row(41), findsOneWidget);
      expect(newMessages, findsNothing);
      await chat.close(tester);
    });

    testWidgets('at the foot an arrival shows at once', (tester) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      chat.server.post('new');
      await tester.pumpAndSettle();

      expect(find.text('new').hitTestable(), findsOneWidget);
      expect(list(tester).pixels, 0);
      await chat.close(tester);
    });

    testWidgets("the viewer's own send goes to the foot", (tester) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester);
      await write(tester, 'mine');

      expect(list(tester).pixels, 0);
      expect(
        find.textContaining('mine', findRichText: true).hitTestable(),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('a message deleted while held back never shows its text', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester);
      chat.server.post('SECRET');
      await tester.pumpAndSettle();
      expect(find.textContaining('SECRET', findRichText: true), findsNothing);
      chat.server.remove(41);
      await tester.pumpAndSettle();
      await tester.tap(newMessages);
      await tester.pumpAndSettle();

      expect(find.textContaining('SECRET', findRichText: true), findsNothing);
      expect(row(41), findsOneWidget);
      expect(find.text('Message deleted'), findsOneWidget);
      await chat.close(tester);
    });

    /// Opens a chat of 40 with a message of the viewer's on its way, and the
    /// reader scrolled up a little, so that its row is near.
    Future<(ChatHarness, Completer<void>)> sendingBelow(
      WidgetTester tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      final held = Completer<void>();
      chat.server.holdSend = () => held.future;
      await type(tester, 'mine');
      await tester.tap(send);
      await show(tester);
      await scrollUp(tester, 150);
      expect(list(tester).pixels, greaterThan(1));
      return (chat, held);
    }

    testWidgets("the viewer's own message stays, and moves nothing, as the "
        'server takes it', (tester) async {
      final (chat, held) = await sendingBelow(tester);
      final before = tester.getTopLeft(row(36));

      held.complete();
      // Not settled, which would hide a jump put right a frame later.
      for (var i = 0; i < 6; i++) {
        await tester.pump();
        expect(tester.getTopLeft(row(36)), before, reason: 'frame $i');
      }
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row(36)), before);
      expect(
        find.text('Sending…', skipOffstage: false),
        findsNothing,
      );
      expect(
        find.textContaining('mine', findRichText: true, skipOffstage: false),
        findsOneWidget,
      );
      expect(newMessages, findsNothing);

      // Someone else's is still held back.
      chat.server.post('new');
      await tester.pumpAndSettle();
      expect(find.text('1 new message'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a message that fails below moves nothing', (tester) async {
      final (chat, held) = await sendingBelow(tester);
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      final before = tester.getTopLeft(row(36));

      held.complete();
      for (var i = 0; i < 6; i++) {
        await tester.pump();
        expect(tester.getTopLeft(row(36)), before, reason: 'frame $i');
      }
      await tester.pumpAndSettle();
      expect(find.text('1 message may not have been sent'), findsOneWidget);
      expect(tester.getTopLeft(row(36)), before);
      await chat.close(tester);
    });

    testWidgets('an edit or a delete below moves nothing', (tester) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester, 150);
      final before = tester.getTopLeft(row(34));

      for (final change in [
        () => chat.server.rewrite(39, 'one\n\nmuch\n\ntaller\n\nmessage'),
        () => chat.server.remove(39),
        () => chat.server.rewrite(40, 'two\n\nlines'),
      ]) {
        change();
        for (var i = 0; i < 4; i++) {
          await tester.pump();
          expect(tester.getTopLeft(row(34)), before);
        }
      }
      await chat.close(tester);
    });

    testWidgets('the button hands keyboard focus to the field', (tester) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      await scrollUp(tester);
      chat.server.post('new');
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(find.text('1 new message')),
      ).requestFocus();
      await tester.pump();
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);

      expect(focusIsWithin(field), isTrue);
      await chat.close(tester);
    });
  });

  group('what a screen reader is told', () {
    testWidgets('three arrivals within 3 seconds are announced once, as 3 new '
        'messages', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = ChatHarness();
      chat.server.post('hello');
      await chat.open(tester);
      final announced = find.bySemanticsLabel(RegExp('new message'));

      chat.server.post('SECRET one');
      await show(tester);
      await tester.pump(const Duration(seconds: 1));
      chat.server.post('two');
      await tester.pump(const Duration(seconds: 1));
      chat.server.post('three');
      await show(tester);
      expect(announced, findsNothing);

      await tester.pump(const Duration(milliseconds: 1100));
      expect(announced, findsOneWidget);
      expect(
        tester.getSemantics(announced),
        isSemantics(label: '3 new messages', isLiveRegion: true),
      );

      // One right behind it doesn't cut the words short, and is told of next.
      chat.server.post('four');
      await show(tester);
      expect(find.bySemanticsLabel('3 new messages'), findsOneWidget);
      await tester.pump(ChatAnnouncer.stay);
      expect(announced, findsNothing);
      await tester.pump(ChatAnnouncer.gather);
      expect(find.bySemanticsLabel('1 new message'), findsOneWidget);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('an arrival at the first rebuild is announced', (tester) async {
      Widget announcer(int arrived) => MaterialApp(
        localizationsDelegates: EventsLocalizations.localizationsDelegates,
        home: ChatAnnouncer(arrived: arrived, failed: null),
      );
      await tester.pumpWidget(announcer(4));
      await tester.pumpWidget(announcer(5));
      await tester.pump(ChatAnnouncer.gather);
      await tester.pump();

      expect(find.bySemanticsLabel('1 new message'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets("the viewer's own message is not announced", (tester) async {
      final handle = tester.ensureSemantics();
      final chat = ChatHarness();
      await chat.open(tester);
      await write(tester, 'mine');
      await tester.pump(ChatAnnouncer.gather);
      await tester.pump();

      expect(find.bySemanticsLabel(RegExp('new message')), findsNothing);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('an interruption is said once it has lasted 2 seconds', (
      tester,
    ) async {
      final chat = ChatHarness();
      await chat.open(tester);
      chat.topics!.hear(const LiveTopicInterrupted());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 1900));
      expect(find.text('Reconnecting…'), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Reconnecting…'), findsOneWidget);

      await chat.join(tester);
      expect(find.text('Reconnecting…'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('nothing is said of live updates while they first connect', (
      tester,
    ) async {
      final chat = ChatHarness();
      await tester.pumpWidget(chat.page());
      expect(find.byKey(ChatStatusLine.lineKey), findsNothing);
      await show(tester);
      expect(find.byKey(ChatStatusLine.lineKey), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a message is met as its author, its text and its menu, for '
        'the first of a run and for the next', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = ChatHarness();
      chat.server
        ..post('first')
        ..post('second');
      await chat.open(tester);

      final met = [
        for (final node in tester.semantics.simulatedAccessibilityTraversal())
          // A button's name can be on a node merged into this one.
          '${node.label}${node.getSemanticsData().tooltip}'.replaceAll(
            '\n',
            ' ',
          ),
      ].where(RegExp('Ada|first|second').hasMatch).toList();
      expect(met, [
        startsWith('Ada'),
        'first',
        startsWith("Actions for Ada's"),
        allOf(startsWith('Ada, '), endsWith('second')),
        startsWith("Actions for Ada's"),
      ]);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('Tab meets them in the same order', (tester) async {
      final chat = ChatHarness();
      chat.server
        ..post('[a link](https://example.com/a)')
        ..post('[another](https://example.com/b)');
      await chat.open(tester);
      final author = find.byKey(ChatMessageRow.authorKey('m1'));
      await tabUntilFocusWithin(tester, author);

      for (final next in [
        (row(1), false),
        (find.byKey(ChatMessageRow.menuKey('m1')), true),
        (row(2), false),
        (find.byKey(ChatMessageRow.menuKey('m2')), true),
      ]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final (within, isMenu) = next;
        expect(focusIsWithin(within), isTrue);
        expect(
          focusIsWithin(find.byWidgetPredicate((w) => w is IconButton)),
          isMenu,
        );
      }
      await chat.close(tester);
    });

    testWidgets('without live updates it says to refresh', (tester) async {
      final chat = ChatHarness(live: false);
      await chat.open(tester);
      expect(find.byKey(ChatStatusLine.lineKey), findsOneWidget);
      await chat.close(tester);
    });
  });

  group('sending', () {
    testWidgets('a sent message shows at once, and keeps its place when the '
        'server has it', (tester) async {
      final chat = ChatHarness();
      await chat.open(tester);
      final held = Completer<void>();
      chat.server
        // The answer settles it, and not the frame that beats the answer.
        ..onFrame = null
        ..hold = () => held.future;
      await type(tester, 'mine');
      await tester.tap(send);
      await show(tester);
      expect(find.text('Sending…'), findsOneWidget);
      expect(find.text('mine'), findsOneWidget);
      expect(focusIsWithin(field), isTrue);

      held.complete();
      await tester.pumpAndSettle();
      expect(find.text('Sending…'), findsNothing);
      expect(find.textContaining('mine', findRichText: true), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a failed message offers Try again and Discard, and both are '
        'reached by Tab', (tester) async {
      final chat = ChatHarness();
      await chat.open(tester);
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      await write(tester, '<div>hi</div>');
      final key = chat.server.sends.single.key;
      final retry = find.byKey(PendingMessageRow.retryKey(key));
      final discard = find.byKey(PendingMessageRow.discardKey(key));

      expect(
        find.text("May not have been sent. The server couldn't be reached."),
        findsOneWidget,
      );
      // Markdown would draw nothing for it.
      expect(find.text('<div>hi</div>'), findsOneWidget);

      await tabUntilFocusWithin(tester, retry);
      await tabUntilFocusWithin(tester, discard);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(focusIsWithin(retry), isTrue);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);

      expect(chat.server.sends, hasLength(2));
      expect(chat.server.sends.last.key, key);
      expect(chat.server.rows, hasLength(1));
      expect(focusIsWithin(field), isTrue);
      expect(retry, findsNothing);
      await chat.close(tester);
    });

    testWidgets('Discard gives it up', (tester) async {
      final chat = ChatHarness();
      await chat.open(tester);
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      await write(tester, 'never mind');
      final key = chat.server.sends.single.key;
      await tester.tap(find.byKey(PendingMessageRow.discardKey(key)));
      await tester.pumpAndSettle();

      expect(find.text('never mind'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('one that can never be sent goes back to the field instead', (
      tester,
    ) async {
      final chat = ChatHarness();
      await chat.open(tester);
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.messageEmpty,
        ),
      );
      await write(tester, '<!-- x -->');
      final key = chat.server.sends.single.key;
      expect(find.byKey(PendingMessageRow.retryKey(key)), findsNothing);

      await type(tester, 'since typed');
      await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
      await tester.pumpAndSettle();

      final text = tester.widget<TextField>(field).controller!.text;
      expect(text, '<!-- x -->\nsince typed');
      expect(
        find.text("Not sent. There's nothing in it to show."),
        findsNothing,
      );
      expect(focusIsWithin(field), isTrue);
      await chat.close(tester);
    });

    testWidgets('a failure below a reader who has scrolled up is counted', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      final held = Completer<void>();
      chat.server
        ..hold = (() => held.future)
        ..sendErrors.add(const EventChatTransientException('x'));
      await type(tester, 'mine');
      await tester.tap(send);
      await show(tester);
      await scrollUp(tester);
      held.complete();
      await tester.pumpAndSettle();

      expect(find.text('1 message may not have been sent'), findsOneWidget);
      await tester.tap(newMessages);
      await tester.pumpAndSettle();
      expect(find.text('Try again').hitTestable(), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('only what the server may have is said to be uncertain', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      const refused = EventChatRefusedException(
        'x',
        statusCode: 400,
        code: EventChatRefusedException.messageEmpty,
      );
      chat.server.sendErrors.add(refused);
      await write(tester, 'refused');
      expect(
        find.text("Not sent. There's nothing in it to show."),
        findsOneWidget,
      );
      await scrollUp(tester);
      chat.server.post('one');
      await tester.pumpAndSettle();
      expect(
        find.text("1 new message\n1 message wasn't sent"),
        findsOneWidget,
      );

      await tester.tap(newMessages);
      await tester.pumpAndSettle();
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      await write(tester, 'lost');
      await scrollUp(tester);
      chat.server.post('two');
      await tester.pumpAndSettle();
      expect(
        find.text('1 new message\n2 messages may not have been sent'),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('a failure does not hide how many have arrived', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.fill(40);
      await chat.open(tester);
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      await write(tester, 'mine');
      await scrollUp(tester);
      chat.server
        ..post('one')
        ..post('two');
      await tester.pumpAndSettle();

      expect(
        find.text('2 new messages\n1 message may not have been sent'),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('text typed before a mute is still there after it', (
      tester,
    ) async {
      final chat = ChatHarness();
      await chat.open(tester);
      await type(tester, 'half a thought');
      await chat.hear(
        tester,
        LiveTopicStateChanged(
          state: chatTopicJson(
            postRefusal: EventChatRefusedException.muted,
            mutedUntil: DateTime(2026, 12, 22, 19),
          ),
        ),
      );
      expect(
        find.text('A host has muted you in this chat until 7:00 PM.'),
        findsOneWidget,
      );
      expect(find.text('half a thought'), findsOneWidget);
      expect(tester.widget<TextField>(field).readOnly, isTrue);

      await chat.hear(tester, LiveTopicStateChanged(state: chatTopicJson()));
      expect(find.text('half a thought'), findsOneWidget);
      expect(tester.widget<TextField>(field).readOnly, isFalse);
      await chat.close(tester);
    });
  });

  group('replying', () {
    testWidgets('Reply puts the message over the field, gives the field focus, '
        'and is sent with the answer', (tester) async {
      final chat = ChatHarness();
      chat.server.post('who has **dice**?');
      await chat.open(tester);
      await reply(tester, 'm1');

      expect(find.text('Replying to Ada'), findsOneWidget);
      expect(find.text('who has dice?'), findsNWidgets(2));
      expect(focusIsWithin(field), isTrue);

      await write(tester, 'me');
      expect(chat.server.sends.single.replyToId, 'm1');
      expect(find.text('Replying to Ada'), findsNothing);
      expect(find.text('Reply to Ada'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('the menu works from the keyboard', (tester) async {
      final chat = ChatHarness();
      chat.server.post('hello');
      await chat.open(tester);
      await tabUntilFocusWithin(
        tester,
        find.byKey(ChatMessageRow.menuKey('m1')),
      );
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      // Past the emoji.
      await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowDown);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Replying to Ada'), findsOneWidget);
      expect(focusIsWithin(field), isTrue);
      await chat.close(tester);
    });

    testWidgets('a message deleted while it is answered loses its words there '
        'too', (tester) async {
      final chat = ChatHarness();
      chat.server.post('SECRET');
      await chat.open(tester);
      await reply(tester, 'm1');
      chat.server.remove(1);
      await tester.pumpAndSettle();

      expect(find.textContaining('SECRET', findRichText: true), findsNothing);
      expect(find.text('Message deleted'), findsNWidgets(2));
      await chat.close(tester);
    });

    testWidgets('a deleted message has nothing to do to it, and no menu', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server
        ..post('one')
        ..post('two')
        ..remove(1);
      await chat.open(tester);

      expect(find.byKey(ChatMessageRow.menuKey('m1')), findsNothing);
      expect(find.byKey(ChatMessageRow.menuKey('m2')), findsOneWidget);
      await chat.close(tester);
    });

    for (final open in [false, true]) {
      testWidgets('focus goes on when the menu it is '
          '${open ? 'in' : 'on'} goes with the message', (tester) async {
        final chat = ChatHarness();
        chat.server
          ..post('one')
          ..post('two');
        await chat.open(tester);
        await tabUntilFocusWithin(
          tester,
          find.byKey(ChatMessageRow.menuKey('m1')),
        );
        if (open) await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
        chat.server.remove(1);
        await tester.pumpAndSettle();

        expect(find.byKey(ChatMessageRow.replyKey('m1')), findsNothing);
        expect(
          focusIsWithin(find.byKey(ChatMessageRow.menuKey('m2'))),
          isTrue,
        );
        await chat.close(tester);
      });
    }

    testWidgets('losing the chat while replying leaves no quote on screen', (
      tester,
    ) async {
      for (final (code, title) in [
        (EventChatRefusedException.off, 'The chat is turned off'),
        ('LIVE_TOPIC_NOT_FOUND', "There's no chat here for you"),
      ]) {
        final chat = ChatHarness();
        chat.server.fill(40);
        chat.server.post('SECRET');
        await chat.open(tester);
        await reply(tester, 'm41');
        chat.server.sendErrors.add(const EventChatTransientException('x'));
        await write(tester, 'an answer that failed');
        await reply(tester, 'm41');
        await type(tester, 'my own words');
        await scrollUp(tester);
        chat.server.post('SECRET too');
        await tester.pumpAndSettle();
        await chat.hear(tester, LiveTopicLost(code: code));

        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('SECRET', findRichText: true), findsNothing);
        expect(find.textContaining('text 4', findRichText: true), findsNothing);
        expect(find.text('Replying to Ada'), findsNothing);
        expect(field, findsNothing);
        expect(newMessages, findsNothing);
        await chat.close(tester);
      }
    });

    testWidgets('a chat turned on again has what was typed, and no quote', (
      tester,
    ) async {
      final chat = ChatHarness();
      chat.server.post('hello');
      await chat.open(tester);
      await reply(tester, 'm1');
      await type(tester, 'my own words');
      await chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      );
      expect(field, findsNothing);
      await tester.tap(find.byKey(EventChatScreen.refreshKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('hello', findRichText: true), findsOneWidget);
      expect(find.text('my own words'), findsOneWidget);
      expect(find.text('Replying to Ada'), findsNothing);
      await chat.close(tester);
    });
  });

  group("an event that isn't on the device", () {
    FakeEventRemote serving({bool roster = true}) => FakeEventRemote.detail(
      (_) => chatEvent(roster: roster).snapshot,
    );

    testWidgets('is read once, and the title then names it', (tester) async {
      final events = serving();
      final chat = ChatHarness(events: events)..event = null;
      await chat.open(tester);

      expect(events.detailRequests, ['e1']);
      expect(find.text('Chat: Catan night'), findsOneWidget);

      // What the cache says next asks for nothing more.
      chat.cache(null);
      await tester.pumpAndSettle();
      expect(events.detailRequests, ['e1']);
      await chat.close(tester);
    });

    testWidgets('one cached from a list, with no roster, is read, and its '
        'people can then be mentioned', (tester) async {
      final events = serving();
      final chat = ChatHarness(events: events)
        ..event = chatEvent(roster: false);
      await chat.open(tester);

      expect(events.detailRequests, ['e1']);
      await type(tester, '@A');
      await tester.pumpAndSettle();
      expect(
        find.byKey(ChatMentionSuggestions.personKey('ada')),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('one cached with its roster is not read', (tester) async {
      final events = serving();
      final chat = ChatHarness(events: events);
      await chat.open(tester);

      // Nor when the roster is later gone from the cache: it is the first
      // answer that says whether to read.
      chat.cache(chatEvent(roster: false));
      await tester.pumpAndSettle();

      expect(events.detailRequests, isEmpty);
      await chat.close(tester);
    });

    testWidgets('one not yet on the server is not read', (tester) async {
      final events = serving();
      final held = chatEvent(roster: false);
      final chat = ChatHarness(events: events)
        ..event = held.copyWith(
          snapshot: held.snapshot.copyWith(
            event: held.snapshot.event.copyWith(isLocalOnly: true),
          ),
        );
      await chat.open(tester);

      expect(events.detailRequests, isEmpty);
      await chat.close(tester);
    });

    for (final (name, error) in <(String, Object)>[
      ('a 404', const EventRemoteNotFoundException('gone')),
      ('an unreachable server', const EventRemoteTransientException('off')),
    ]) {
      testWidgets('$name leaves the plain title and a chat that works', (
        tester,
      ) async {
        // The fake throws what it is handed.
        // ignore: only_throw_errors
        final events = FakeEventRemote.detail((_) => throw error);
        final chat = ChatHarness(events: events)..event = null;
        chat.server.post('first');
        await chat.open(tester);

        expect(events.detailRequests, ['e1']);
        expect(find.text('Chat'), findsOneWidget);
        expect(row(1), findsOneWidget);
        await write(tester, 'hello');
        expect(
          find.textContaining('hello', findRichText: true),
          findsOneWidget,
        );
        expect(chat.server.sends, hasLength(1));
        expect(tester.takeException(), isNull);
        await chat.close(tester);
      });
    }

    testWidgets("the page's session check covers the read", (tester) async {
      var confirmed = true;
      final events = FakeEventRemote.detail((_) {
        confirmed = false;
        return chatEvent().snapshot;
      });
      final chat = ChatHarness(
        events: events,
        confirmSession: () async => confirmed,
      )..event = null;
      await chat.open(tester);

      expect(events.detailRequests, ['e1']);
      expect(find.text('Chat: Catan night'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a chat marked read while its event is being read is written '
        "with the mark's standing, which is saved once", (tester) async {
      final answer = Completer<EventSnapshot>();
      final events = FakeEventRemote.detail((_) => answer.future);
      final chat = ChatHarness(events: events)..event = null;
      chat.server.post('first');
      await chat.open(tester);
      // Marked read while the event is still being read, when the cache has
      // no row to save it on.
      expect(chat.saved, hasLength(1));
      expect(chat.event, isNull);

      // Sent before the mark, so from where the chat was.
      answer.complete(
        chatEvent().snapshot.copyWith(
          attendance: const EventAttendance(
            attendeeId: 'att-me',
            status: EventParticipationStatus.attending,
            chat: ChatStanding(lastReadSequence: 0, unreadCount: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(chat.event?.chat, chat.saved.single);
      expect(chat.saved, hasLength(1));
      await chat.close(tester);
    });

    testWidgets('what was unread is under the line, though the chat was marked '
        'read before the event was', (tester) async {
      final answer = Completer<EventSnapshot>();
      final chat = ChatHarness(
        events: FakeEventRemote.detail((_) => answer.future),
      )..event = null;
      chat.server.fill(7);
      await chat.open(tester);
      expect(chat.server.marks, [7]);
      final divider = find.byKey(EventChatScreen.newDividerKey);
      expect(divider, findsNothing);

      answer.complete(
        chatEvent().snapshot.copyWith(
          attendance: const EventAttendance(
            attendeeId: 'att-me',
            status: EventParticipationStatus.attending,
            chat: ChatStanding(lastReadSequence: 3, unreadCount: 4),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(chat.event?.chat?.lastReadSequence, 7);
      expect(divider, findsOneWidget);
      final line = tester.getCenter(divider).dy;
      expect(line, greaterThan(tester.getCenter(row(3)).dy));
      expect(line, lessThan(tester.getCenter(row(4)).dy));
      await chat.close(tester);
    });

    testWidgets('a page left before the event is read takes nothing from it', (
      tester,
    ) async {
      final answer = Completer<EventSnapshot>();
      final chat = ChatHarness(
        events: FakeEventRemote.detail((_) => answer.future),
      )..event = null;
      await chat.open(tester);
      await chat.close(tester);

      answer.complete(chatEvent().snapshot);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(chat.event, isNotNull, reason: 'it is still kept');
    });

    testWidgets('its host moderates once it is read, with no live topic to say '
        'so', (tester) async {
      final answer = Completer<EventSnapshot>();
      final chat = ChatHarness(
        live: false,
        events: FakeEventRemote.detail((_) => answer.future),
      )..event = null;
      chat.server.post('his', by: FakeEventChatServer.bo);
      await chat.open(tester);
      final more = find.byKey(EventChatScreen.moreActionsKey);
      expect(more, findsNothing);

      answer.complete(chatEvent(role: EventRole.host).snapshot);
      await tester.pumpAndSettle();

      expect(more, findsOneWidget);
      await tester.tap(find.byKey(ChatMessageRow.menuKey('m1')));
      await tester.pumpAndSettle();
      expect(find.byKey(ChatMessageRow.muteKey('m1')), findsOneWidget);
      await chat.close(tester);
    });
  });

  group('dates', () {
    ChatHarness twoDates({String? date}) =>
        ChatHarness(date: date)
          ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)]);
    final choice = find.byKey(ChatDateChoice.buttonKey);

    testWidgets('choosing one shows its messages, says what a send is for, and '
        'tells the route', (tester) async {
      final chat = twoDates();
      chat.server
        ..post('for one', date: 'o1')
        ..post('for all');
      await chat.open(tester);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ChatDateChoice.itemKey('o1')));
      await tester.pumpAndSettle();

      expect(chat.datesChosen, ['o1']);
      expect(
        find.textContaining('for one', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('for all', findRichText: true), findsNothing);
      expect(find.textContaining('Sending for Sat, Jan 9'), findsOneWidget);
      await write(tester, 'mine');
      expect(chat.server.sends.single.occurrenceId, 'o1');

      await tester.tap(choice);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ChatDateChoice.itemKey(null)));
      await tester.pumpAndSettle();
      expect(chat.datesChosen, ['o1', null]);
      expect(
        find.textContaining('for all', findRichText: true),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets("another date's message still being sent shows under its own", (
      tester,
    ) async {
      final chat = twoDates(date: 'o1');
      await chat.open(tester);
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      await write(tester, 'mine');
      expect(find.text('mine'), findsOneWidget);

      await tester.pumpWidget(chat.page(date: 'o2'));
      await tester.pumpAndSettle();
      expect(chat.server.reads.last.occurrenceId, 'o2');
      expect(find.textContaining('Sending for Sat, Jan 16'), findsOneWidget);
      expect(find.text('mine'), findsNothing);

      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      expect(find.text('mine'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a message taken back keeps the date it was for, and the '
        'message it answered', (tester) async {
      final chat = twoDates();
      chat.server
        ..post('for one', date: 'o1')
        ..fill(60);
      await chat.open(tester);
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      await reply(tester, 'm1');
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.tooManyMentions,
        ),
      );
      await write(tester, 'mine');
      final key = chat.server.sends.single.key;

      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();
      expect(row(1), findsNothing);
      expect(find.textContaining('Sending for'), findsNothing);
      await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sending for Sat, Jan 9'), findsOneWidget);
      expect(find.byKey(ChatComposer.cancelReplyKey), findsOneWidget);
      // Out of reach here, so nobody's words.
      expect(find.text('Message unavailable'), findsOneWidget);

      // Still there after something else has arrived.
      chat.server.post('since');
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(chat.server.sends.last.occurrenceId, 'o1');
      expect(chat.server.sends.last.replyToId, 'm1');

      // The next one is a new message.
      expect(find.textContaining('Sending for'), findsNothing);
      await write(tester, 'another');
      expect(chat.server.sends.last.occurrenceId, isNull);
      expect(chat.server.sends.last.replyToId, isNull);
      await chat.close(tester);
    });

    testWidgets('one taken back that was for no date, and no reply, leaves '
        'those of the text it joins', (tester) async {
      const refused = EventChatRefusedException(
        'x',
        statusCode: 400,
        code: EventChatRefusedException.tooManyMentions,
      );
      final chat = twoDates();
      chat.server.post('for one', date: 'o1');
      await chat.open(tester);
      chat.server.sendErrors.addAll([refused, refused]);
      await write(tester, 'plain');
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      await reply(tester, 'm1');
      await write(tester, 'mine');
      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();
      final [plain, mine] = [for (final send in chat.server.sends) send.key];

      for (final key in [mine, plain]) {
        final edit = find.byKey(PendingMessageRow.editKey(key));
        await tester.ensureVisible(edit);
        await tester.pumpAndSettle();
        await tester.tap(edit);
        await tester.pumpAndSettle();
      }
      expect(tester.widget<TextField>(field).controller!.text, 'plain\nmine');
      // Said over the field, before it is sent.
      expect(find.textContaining('Sending for Sat, Jan 9'), findsOneWidget);
      expect(find.byKey(ChatComposer.cancelReplyKey), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('emptying the field drops the date of the message taken back', (
      tester,
    ) async {
      final chat = twoDates();
      await chat.open(tester);
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.tooManyMentions,
        ),
      );
      await write(tester, 'mine');
      final key = chat.server.sends.single.key;
      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
      await tester.pumpAndSettle();
      await type(tester, 'mine, edited');
      expect(find.textContaining('Sending for Sat, Jan 9'), findsOneWidget);

      await type(tester, '');
      expect(find.textContaining('Sending for'), findsNothing);
      await write(tester, 'another');
      expect(chat.server.sends.last.occurrenceId, isNull);
      await chat.close(tester);
    });

    testWidgets('emptying the field of an edit keeps the date of the message '
        'taken back', (tester) async {
      final chat = twoDates();
      chat.server.post('said', by: FakeEventChatServer.me);
      await chat.open(tester);
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.tooManyMentions,
        ),
      );
      await write(tester, 'mine');
      final key = chat.server.sends.single.key;
      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
      await tester.pumpAndSettle();

      final menu = find.byKey(ChatMessageRow.menuKey('m1'));
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ChatMessageRow.editKey('m1')));
      await tester.pumpAndSettle();
      await type(tester, '');
      await tester.tap(find.byKey(ChatComposer.cancelEditKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('Sending for Sat, Jan 9'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a date chosen since takes the place of the one a message '
        'taken back was for', (tester) async {
      final chat = twoDates();
      await chat.open(tester);
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.tooManyMentions,
        ),
      );
      await write(tester, 'mine');
      final key = chat.server.sends.single.key;
      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
      await tester.pumpAndSettle();

      await tester.pumpWidget(chat.page(date: 'o2'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sending for Sat, Jan 16'), findsOneWidget);
      await tester.pumpWidget(chat.page());
      await tester.pumpAndSettle();
      expect(find.textContaining('Sending for'), findsNothing);
      await chat.close(tester);
    });

    testWidgets("another date's failure isn't counted, since pressing would "
        'show nothing', (tester) async {
      final chat = twoDates(date: 'o1');
      chat.server.fill(40, date: 'o2');
      await chat.open(tester);
      chat.server.sendErrors.add(const EventChatTransientException('x'));
      await write(tester, 'mine');
      await tester.pumpWidget(chat.page(date: 'o2'));
      await tester.pumpAndSettle();
      await scrollUp(tester);
      // Has the page drawn again.
      chat.server.rewrite(40, 'edited');
      await tester.pumpAndSettle();

      expect(newMessages, findsNothing);
      await chat.close(tester);
    });

    testWidgets('a link to a date, with no event cached, can be widened', (
      tester,
    ) async {
      final chat = ChatHarness(date: 'o1')..event = null;
      chat.server.post('for all');
      await chat.open(tester);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ChatDateChoice.itemKey(null)));
      await tester.pumpAndSettle();

      expect(chat.datesChosen, [null]);
      expect(
        find.textContaining('for all', findRichText: true),
        findsOneWidget,
      );
      expect(choice, findsNothing);
      await chat.close(tester);
    });

    testWidgets('a date the server no longer has says how to go on', (
      tester,
    ) async {
      final chat = ChatHarness(date: 'o1')..event = null;
      chat.server.readsRefused = const EventChatRefusedException(
        'x',
        statusCode: 404,
        code: EventChatRefusedException.occurrenceNotFound,
      );
      await chat.open(tester);

      expect(
        find.text(
          'That date is no longer part of this event. '
          'Choose All dates to read the chat.',
        ),
        findsOneWidget,
      );
      expect(choice, findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('there is nothing to choose with one date', (tester) async {
      final chat = ChatHarness()..event = chatEvent(dates: [chatDate('o1')]);
      await chat.open(tester);
      expect(choice, findsNothing);
      await chat.close(tester);
    });

    testWidgets("a route's date that isn't the event's shows them all", (
      tester,
    ) async {
      final chat = twoDates(date: 'gone');
      chat.server.post('hello');
      await chat.open(tester);
      expect(chat.datesChosen, [null]);
      expect(find.textContaining('hello', findRichText: true), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets("a date the route changes to that isn't the event's shows them "
        'all, and is never read', (tester) async {
      final chat = twoDates(date: 'o1');
      chat.server
        ..post('for one', date: 'o1')
        ..post('for all');
      await chat.open(tester);

      await tester.pumpWidget(chat.page(date: 'gone'));
      await tester.pumpAndSettle();
      expect(chat.datesChosen, [null]);
      expect(
        chat.server.reads.map((read) => read.occurrenceId),
        isNot(contains('gone')),
      );
      expect(
        find.textContaining('for all', findRichText: true),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('it waits for the roster before it gives a date up', (
      tester,
    ) async {
      final chat = twoDates(date: 'o3')..event = chatEvent(roster: false);
      await chat.open(tester);
      expect(chat.datesChosen, isEmpty);
      chat.cache(
        chatEvent(dates: [chatDate('o1'), chatDate('o3', day: 23)]),
      );
      await tester.pumpAndSettle();
      expect(chat.datesChosen, isEmpty);
      expect(find.textContaining('Sending for Sat, Jan 23'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets("a reader who can't post is told which date is shown", (
      tester,
    ) async {
      final chat = twoDates(date: 'o1');
      await chat.open(
        tester,
        state: chatTopicJson(postRefusal: EventChatRefusedException.readOnly),
      );
      expect(
        find.textContaining('Showing messages for Sat, Jan 9'),
        findsOneWidget,
      );
      await chat.close(tester);
    });
  });

  testWidgets('the composer and one message fit at 320dp × 2.0 with the '
      'keyboard up', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetViewInsets);
    final chat = ChatHarness();
    chat.server.post('hello');
    await chat.open(tester);

    expect(tester.takeException(), isNull);
    expect(field.hitTestable(), findsOneWidget);
    expect(send.hitTestable(), findsOneWidget);
    expect(
      find.textContaining('hello', findRichText: true).hitTestable(),
      findsOneWidget,
    );
    await chat.close(tester);
  });

  group('accessibility audit', () {
    ChatHarness full() {
      final chat = ChatHarness()
        ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)]);
      chat.server
        ..post('Who is bringing the **expansion**, <@bo>?')
        ..post('A second line from the same person')
        ..post('I am', by: FakeEventChatServer.bo, replyTo: 'm1', date: 'o1')
        ..rewrite(3, 'I can')
        ..post('Never mind', by: FakeEventChatServer.bo)
        ..remove(4)
        ..post('Old account', by: null);
      return chat;
    }

    late ChatHarness chat;

    void audit(
      String state,
      ChatHarness Function() of, {
      Map<String, Object?>? topic,
      Future<void> Function(WidgetTester tester)? arrange,
    }) => auditScreen(
      state,
      pump: (tester, theme) async {
        chat = of();
        addTearDown(() => chat.close(tester));
        await chat.open(tester, theme: theme, state: topic);
      },
      arrange: arrange,
    );

    audit('messages', full);
    audit('no messages', ChatHarness.new);
    audit(
      'a read that failed',
      () =>
          ChatHarness()
            ..server.readsRefused = const EventChatTransientException('x'),
    );
    audit(
      'turned off',
      full,
      arrange: (tester) => chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      ),
    );
    audit(
      'muted, on one date',
      full,
      topic: chatTopicJson(
        postRefusal: EventChatRefusedException.muted,
        mutedUntil: DateTime(2026, 12, 22, 19),
      ),
      arrange: (tester) async {
        await tester.tap(find.byKey(ChatDateChoice.buttonKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ChatDateChoice.itemKey('o1')));
        await tester.pumpAndSettle();
      },
    );
    audit(
      'a failed send, and a reply',
      full,
      arrange: (tester) async {
        chat.server.sendErrors.add(const EventChatTransientException('x'));
        await write(tester, 'mine');
        await reply(tester, 'm5');
      },
    );
  });
}
