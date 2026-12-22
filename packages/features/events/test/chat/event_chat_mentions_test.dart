import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_mention_suggestions.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  final send = find.byKey(ChatComposer.sendKey);
  final list = find.byKey(ChatMentionSuggestions.listKey);
  final roster = chatEvent().snapshot.attendees!;

  Finder person(String id) => find.byKey(ChatMentionSuggestions.personKey(id));
  Finder said(String text) => find.textContaining(text, findRichText: true);

  String typed(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester) =>
      pressKeyAndSettle(tester, LogicalKeyboardKey.enter);

  Future<void> pick(WidgetTester tester, String id, Key item) async {
    final menu = find.byKey(ChatMessageRow.menuKey(id));
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(item));
    await tester.pumpAndSettle();
  }

  group('mentionablePeople', () {
    List<String> ids(List<EventAttendee> roster) => [
      for (final person in mentionablePeople(roster, viewerUserId: 'me'))
        person.userId,
    ];

    test('are those with an account, and not the viewer', () {
      expect(ids(roster), ['ada', 'bo', 'cy']);
      expect(
        ids([
          roster[1].copyWith(userId: null, guestName: 'Guest'),
          roster[1].copyWith(userId: 'has-dash'),
          roster[1].copyWith(userId: 'a' * 65),
          roster[1].copyWith(displayName: null),
          roster[1].copyWith(userId: 'a' * 64),
        ]),
        ['a' * 64],
      );
    });
  });

  testWidgets('people on the roster but the viewer are suggested, and a '
      'mention is sent with its id', (tester) async {
    final chat = ChatHarness();
    await chat.open(tester);
    await type(tester, 'hi @');
    expect(person('ada'), findsOneWidget);
    expect(person('cy'), findsOneWidget);
    expect(person('me'), findsNothing);

    await type(tester, 'hi @cyr');
    await enter(tester);
    expect(chat.server.sends, isEmpty);
    await enter(tester);
    expect(chat.server.sends.single.body, r'hi <@cy\|Cyrus>');
    await chat.close(tester);
  });

  testWidgets('no roster, no suggestions', (tester) async {
    final chat = ChatHarness()..event = chatEvent(roster: false);
    await chat.open(tester);
    await type(tester, 'hi @');
    expect(list, findsNothing);
    await enter(tester);
    expect(chat.server.sends.single.body, 'hi @');
    await chat.close(tester);
  });

  testWidgets('a message that failed shows the name, and takes the mention '
      'back to the field', (tester) async {
    final chat = ChatHarness();
    await chat.open(tester);
    chat.server.sendErrors.add(
      const EventChatRefusedException(
        'x',
        statusCode: 400,
        code: EventChatRefusedException.tooManyMentions,
        max: 20,
      ),
    );
    await type(tester, '@cyr');
    await enter(tester);
    await enter(tester);
    expect(find.text('@Cyrus'), findsOneWidget);
    expect(said('<@'), findsNothing);

    await type(tester, '@ad');
    await enter(tester);
    final key = chat.server.sends.single.key;
    await tester.tap(find.byKey(PendingMessageRow.editKey(key)));
    await tester.pumpAndSettle();
    expect(typed(tester), '@Cyrus\n@Ada ');

    await enter(tester);
    expect(chat.server.sends.last.body, '<@cy\\|Cyrus>\n<@ada\\|Ada>');
    await chat.close(tester);
  });

  testWidgets('an edit shows names, and what it put aside keeps its own', (
    tester,
  ) async {
    final chat = ChatHarness()
      ..server.post('ask <@cy>, or `<@bo>`', by: FakeEventChatServer.me);
    await chat.open(tester);
    await type(tester, 'hi @ad');
    await enter(tester);
    await pick(tester, 'm1', ChatMessageRow.editKey('m1'));
    expect(typed(tester), 'ask @Cyrus, or `<@bo>`');

    // Unchanged.
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(chat.server.changes, isEmpty);
    expect(typed(tester), 'hi @Ada ');

    await pick(tester, 'm1', ChatMessageRow.editKey('m1'));
    await type(tester, 'please ask @Cyrus, or `<@bo>`');
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(
      chat.server.changes.single.body,
      r'please ask <@cy\|Cyrus>, or `<@bo>`',
    );

    await enter(tester);
    expect(chat.server.sends.single.body, r'hi <@ada\|Ada>');
    await chat.close(tester);
  });

  testWidgets('losing the chat closes the list', (tester) async {
    final chat = ChatHarness();
    await chat.open(tester);
    await type(tester, 'hi @');
    expect(list, findsOneWidget);
    await chat.hear(
      tester,
      const LiveTopicLost(code: EventChatRefusedException.off),
    );
    expect(list, findsNothing);
    expect(find.text('Cyrus'), findsNothing);

    await tester.tap(find.byKey(EventChatScreen.refreshKey));
    await tester.pumpAndSettle();
    expect(typed(tester), 'hi @');
    expect(list, findsNothing);
    await chat.close(tester);
  });

  group('accessibility audit', () {
    late ChatHarness chat;
    auditScreen(
      'suggestions',
      pump: (tester, theme) async {
        chat = ChatHarness()..server.post('hello');
        addTearDown(() => chat.close(tester));
        await chat.open(tester, theme: theme);
      },
      arrange: (tester) async {
        await type(tester, 'hi @');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      },
    );
  });
}
