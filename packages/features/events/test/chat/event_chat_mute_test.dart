import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/src/bloc/chat_mutes_cubit.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_mute_dialog.dart';
import 'package:events/src/chat/chat_mutes_popup.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

/// The host mute, on an event's chat page (#1128).
void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  final more = find.byKey(EventChatScreen.moreActionsKey);
  final refresh = find.byKey(EventChatScreen.refreshKey);
  final people = find.byKey(EventChatScreen.mutedPeopleKey);
  final confirm = find.byKey(ChatMuteDialog.confirmKey);
  final cancel = find.byKey(ChatMuteDialog.cancelKey);
  final banner = find.byKey(EventChatScreen.mutedKey);

  Finder menu(String id) => find.byKey(ChatMessageRow.menuKey(id));
  Finder unmute(String id) => find.byKey(ChatMutesList.unmuteKey(id));

  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> openPeople(WidgetTester tester) async {
    await tap(tester, more);
    await tester.tap(people);
    await tester.pumpAndSettle();
  }

  Future<void> askToMute(WidgetTester tester, String id) async {
    // At large text the rows above may not be built, by how long the times are
    // in the zone the test runs in.
    await tester.scrollUntilVisible(
      menu(id),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, menu(id));
    await tester.tap(find.byKey(ChatMessageRow.muteKey(id)));
    await tester.pumpAndSettle();
  }

  /// A chat with a message of the viewer's, `m1`, one of Bo's, `m2`, one of
  /// Ada's, who is the host, `m3`, and one of someone no longer there, `m4`.
  ChatHarness chat() => ChatHarness()
    ..event = chatEvent(role: EventRole.moderator)
    ..server.post('mine', by: FakeEventChatServer.me)
    ..server.post('his', by: FakeEventChatServer.bo)
    ..server.post('hers')
    ..server.post(
      'left',
      by: const ChatAuthor(id: 'dee', username: 'dee'),
    );

  final moderating = chatTopicJson(moderates: true);

  EventChatRefusedException refusal(String code) =>
      EventChatRefusedException('x', statusCode: 403, code: code);

  testWidgets('Mute shows where you moderate, for an author on the roster', (
    tester,
  ) async {
    final page = chat();
    await page.open(tester, state: moderating);

    Future<List<String>> offered() async {
      final ids = <String>[];
      for (final id in ['m1', 'm2', 'm3', 'm4']) {
        await tap(tester, menu(id));
        if (find.byKey(ChatMessageRow.muteKey(id)).evaluate().isNotEmpty) {
          ids.add(id);
        }
        await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
      }
      return ids;
    }

    expect(await offered(), ['m2']);
    expect(more, findsOneWidget);

    page.cache(chatEvent(role: EventRole.moderator, roster: false));
    await tester.pumpAndSettle();
    expect(await offered(), isEmpty);

    page.cache(chatEvent());
    await page.hear(tester, LiveTopicStateChanged(state: chatTopicJson()));
    expect(await offered(), isEmpty);
    expect(more, findsNothing);
    expect(refresh, findsOneWidget);
    await page.close(tester);
  });

  testWidgets("where you moderate, the title has the room everyone's has", (
    tester,
  ) async {
    useViewSize(tester, const Size(320, 640));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final scale in [1.0, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      Future<double> room({required bool moderates}) async {
        final page = chat()
          ..event = chatEvent(
            role: moderates ? EventRole.moderator : EventRole.participant,
            dates: [chatDate('o1'), chatDate('o2', day: 16)],
          );
        await page.open(tester, state: chatTopicJson(moderates: moderates));
        final title = tester.renderObject<RenderBox>(
          find.text('Chat: Catan night'),
        );
        final room = title.constraints.maxWidth;
        await page.close(tester);
        return room;
      }

      expect(await room(moderates: true), await room(moderates: false));
    }
  });

  testWidgets('the menu refreshes, and says so while it does', (tester) async {
    final semantics = tester.ensureSemantics();
    final page = chat();
    await page.open(tester, state: moderating);
    await tabUntilFocusWithin(tester, more);
    await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
    expect(focusIsWithin(refresh), isTrue);
    expect(find.text('Muted people'), findsOneWidget);

    final reads = page.server.reads.length;
    final held = Completer<void>();
    page.server.hold = () => held.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(page.server.reads, hasLength(reads + 1));
    expect(focusIsWithin(more), isTrue);
    expect(tester.getSemantics(more), isSemantics(value: 'Refreshing…'));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<MenuItemButton>(refresh).onPressed, isNull);
    expect(
      find.descendant(of: refresh, matching: find.text('Refreshing…')),
      findsOneWidget,
    );
    expect(focusIsWithin(people), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    held.complete();
    await tester.pumpAndSettle();
    expect(tester.getSemantics(more), isSemantics(value: ''));
    await page.close(tester);
    semantics.dispose();
  });

  testWidgets('focus stays in its place as the role comes and goes', (
    tester,
  ) async {
    final page = chat()..event = chatEvent();
    await page.open(tester);
    await tabUntilFocusWithin(tester, refresh);
    await page.hear(tester, LiveTopicStateChanged(state: moderating));
    expect(focusIsWithin(more), isTrue);

    for (final open in [false, true]) {
      if (open) await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      await page.hear(tester, LiveTopicStateChanged(state: chatTopicJson()));
      expect(people, findsNothing);
      expect(focusIsWithin(refresh), isTrue, reason: 'open: $open');
      await page.hear(tester, LiveTopicStateChanged(state: moderating));
      expect(focusIsWithin(more), isTrue);
    }
    await page.close(tester);
  });

  testWidgets('who is muted is said once, and goes with the role', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final page = chat();
    await page.open(tester, state: moderating);
    final said = find.bySemanticsLabel(RegExp('bo is muted until'));
    Matcher speaks({required bool live}) => isSemantics(isLiveRegion: live);

    await askToMute(tester, 'm2');
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getSemantics(said), speaks(live: true));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.getSemantics(said), speaks(live: false));

    await tap(tester, menu('m1'));
    await tester.tap(find.byKey(ChatMessageRow.deleteKey('m1')));
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(EventChatScreen.deleteKeepKey));
    expect(tester.getSemantics(said), speaks(live: false));

    // Another is news again.
    await askToMute(tester, 'm2');
    await tap(tester, find.byKey(ChatMuteDialog.lengthKey(ChatMuteLength.day)));
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getSemantics(said), speaks(live: true));

    await page.hear(tester, LiveTopicStateChanged(state: chatTopicJson()));
    expect(banner, findsNothing);
    await page.hear(tester, LiveTopicStateChanged(state: moderating));
    expect(banner, findsNothing);
    await page.close(tester);
    semantics.dispose();
  });

  testWidgets("the attendee's id is sent, not the user's, and the end goes "
      'as UTC', (tester) async {
    final page = chat();
    await page.open(tester, state: moderating);
    final now = ChatHarness.today.toUtc();

    for (final (length, until, said) in [
      (
        ChatMuteLength.hour,
        now.add(const Duration(hours: 1)),
        'bo is muted until 1:00 PM.',
      ),
      (
        ChatMuteLength.day,
        now.add(const Duration(days: 1)),
        'bo is muted until ',
      ),
      (
        ChatMuteLength.untilLifted,
        null,
        'bo is muted until a host unmutes them.',
      ),
    ]) {
      await askToMute(tester, 'm2');
      expect(find.text('Mute bo?'), findsOneWidget);
      // One about the last time would be out of date.
      expect(banner, findsNothing);
      await tap(tester, find.byKey(ChatMuteDialog.lengthKey(length)));
      await tap(tester, confirm);

      final asked = page.server.muted.last;
      expect(asked.attendeeId, 'att-bo');
      expect(asked.until, until);
      expect(asked.until?.isUtc, until == null ? null : isTrue);
      expect(confirm, findsNothing);
      expect(
        find.descendant(of: banner, matching: find.textContaining(said)),
        findsOneWidget,
      );
      expect(focusIsWithin(menu('m2')), isTrue);
    }

    await tap(tester, find.byKey(EventChatScreen.mutedDismissKey));
    expect(banner, findsNothing);
    await page.close(tester);
  });

  testWidgets('an hour is what it offers, and Cancel mutes nobody', (
    tester,
  ) async {
    final page = chat();
    await page.open(tester, state: moderating);
    await askToMute(tester, 'm2');
    await tap(tester, cancel);
    expect(page.server.muted, isEmpty);
    expect(focusIsWithin(menu('m2')), isTrue);

    await askToMute(tester, 'm2');
    await tap(tester, confirm);
    expect(
      page.server.muted.single.until,
      ChatHarness.today.toUtc().add(const Duration(hours: 1)),
    );
    await page.close(tester);
  });

  testWidgets('while the server is asked, the dialog stays and takes no '
      'other press', (tester) async {
    final page = chat();
    await page.open(tester, state: moderating);
    await askToMute(tester, 'm2');
    final held = Completer<void>();
    page.server.hold = () => held.future;
    await tester.tap(confirm);
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Muting…'), findsOneWidget);
    await tester.tap(confirm);
    await tester.tap(cancel);
    await tester.tapAt(Offset.zero);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tap(
      find.byKey(ChatMuteDialog.lengthKey(ChatMuteLength.day)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(page.server.muted, hasLength(1));
    expect(confirm, findsOneWidget);

    held.complete();
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(find.text('bo is muted until 1:00 PM.'), findsOneWidget);
    await page.close(tester);
  });

  testWidgets('each refusal has its own words, in the dialog, until another '
      'length is chosen', (tester) async {
    final page = chat();
    await page.open(tester, state: moderating);
    await askToMute(tester, 'm2');

    for (final (code, words) in [
      (EventChatRefusedException.muteNotAllowed, "You can't mute"),
      (EventChatRefusedException.attendeeNotFound, 'no longer on this event'),
      (EventChatRefusedException.attendeeNotMutable, 'help run this event'),
      (EventChatRefusedException.muteEndPast, "Check this device's clock"),
    ]) {
      page.server.muteErrors.add(refusal(code));
      await tap(tester, confirm);
      expect(find.textContaining("bo wasn't muted."), findsOneWidget);
      expect(find.textContaining(words), findsOneWidget, reason: code);
    }

    await tap(
      tester,
      find.byKey(ChatMuteDialog.lengthKey(ChatMuteLength.day)),
    );
    expect(find.byKey(ChatMuteDialog.failedKey), findsNothing);
    await tap(tester, cancel);
    expect(banner, findsNothing);
    await page.close(tester);
  });

  testWidgets('Muted people reads the list each time it opens, and Unmute '
      'takes the row out', (tester) async {
    final page = chat();
    page.server
      ..muteOf('att-bo')
      ..muteOf(
        'att-cy',
        until: ChatHarness.today.add(const Duration(hours: 2)),
      );
    await page.open(tester, state: moderating);
    expect(page.server.muteReads, 0);

    await tabUntilFocusWithin(tester, more);
    await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
    await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowDown);
    expect(focusIsWithin(people), isTrue);
    await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
    expect(find.text('Muted people'), findsOneWidget);
    expect(find.text('Until 2:00 PM'), findsOneWidget);
    expect(find.text('Until a host unmutes them'), findsOneWidget);

    await tabUntilFocusWithin(tester, unmute('att-cy'));
    await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
    expect(page.server.unmuted, ['att-cy']);
    expect(unmute('att-cy'), findsNothing);
    expect(find.text('cy is no longer muted.'), findsOneWidget);
    expect(focusIsWithin(unmute('att-bo')), isTrue);

    await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(ChatMutesList.emptyKey), findsOneWidget);
    expect(find.text('bo is no longer muted.'), findsOneWidget);

    await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
    expect(find.text('Muted people'), findsNothing);
    expect(focusIsWithin(more), isTrue);

    page.server.muteOf('att-bo');
    await openPeople(tester);
    expect(page.server.muteReads, 2);
    expect(unmute('att-bo'), findsOneWidget);
    expect(find.textContaining('no longer muted'), findsNothing);
    await page.close(tester);
  });

  testWidgets('a read that failed can be tried again, and an unmute that '
      'failed says why on its row', (tester) async {
    final page = chat();
    page.server
      ..muteOf('att-bo')
      ..muteErrors.add(const EventChatTransientException('x'));
    await page.open(tester, state: moderating);
    await openPeople(tester);
    expect(find.text("Couldn't load the muted people"), findsOneWidget);

    await tap(tester, find.byKey(ChatMutesList.retryKey));
    page.server.muteErrors.add(
      refusal(EventChatRefusedException.attendeeNotMutable),
    );
    await tap(tester, unmute('att-bo'));
    expect(
      find.text(
        "Unmuting didn't work. They help run this event, so they can't be "
        'muted or unmuted.',
      ),
      findsOneWidget,
    );
    expect(unmute('att-bo'), findsOneWidget);
    await page.close(tester);
  });

  testWidgets('a mute or an unmute whose answer was lost says it may not have '
      'been made', (tester) async {
    final page = chat();
    await page.open(tester, state: moderating);
    await askToMute(tester, 'm2');
    page.server.muteErrors.add(const EventChatTransientException('x'));
    await tap(tester, confirm);
    expect(
      find.text(
        "bo may not have been muted. The server couldn't be reached.",
      ),
      findsOneWidget,
    );
    await tap(tester, cancel);

    page.server.muteOf('att-bo');
    await openPeople(tester);
    page.server.muteErrors.add(const EventChatTransientException('x'));
    await tap(tester, unmute('att-bo'));
    expect(
      find.text(
        "Unmuting may not have worked. The server couldn't be reached.",
      ),
      findsOneWidget,
    );
    await page.close(tester);
  });

  testWidgets('Mute and Unmute wait for a connection', (tester) async {
    final page = chat()..server.muteOf('att-bo');
    await page.open(tester, state: moderating, offline: true);
    await tap(tester, menu('m2'));
    expect(
      tester
          .widget<MenuItemButton>(find.byKey(ChatMessageRow.muteKey('m2')))
          .onPressed,
      isNull,
    );
    await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);

    await openPeople(tester);
    expect(tester.widget<TextButton>(unmute('att-bo')).onPressed, isNull);
    expect(
      find.descendant(
        of: find.byType(ChatMutesList),
        matching: find.text('Needs a connection'),
      ),
      findsOneWidget,
    );
    await page.close(tester);
  });

  testWidgets('losing the chat, or the role, closes both', (tester) async {
    for (final lost in <LiveTopicEvent>[
      const LiveTopicLost(code: EventChatRefusedException.off),
      LiveTopicStateChanged(state: chatTopicJson()),
    ]) {
      for (final open in <Future<void> Function()>[
        () => askToMute(tester, 'm2'),
        () => openPeople(tester),
      ]) {
        final page = chat()..server.muteOf('att-bo');
        await page.open(tester, state: moderating);
        await open();
        expect(find.textContaining('bo'), findsWidgets);

        await page.hear(tester, lost);
        expect(confirm, findsNothing);
        expect(unmute('att-bo'), findsNothing);
        expect(more, findsNothing);
        expect(tester.takeException(), isNull);
        await page.close(tester);
      }
    }
  });

  testWidgets('focus goes to the field from the pop-up of someone who no '
      'longer moderates', (tester) async {
    final page = chat()..server.muteOf('att-bo');
    await page.open(tester, state: moderating);
    await openPeople(tester);
    await page.hear(tester, LiveTopicStateChanged(state: chatTopicJson()));
    expect(focusIsWithin(field), isTrue);
    await page.close(tester);
  });

  testWidgets('a refusal that the chat is off closes the page', (tester) async {
    final page = chat();
    await page.open(tester, state: moderating);
    await askToMute(tester, 'm2');
    final off = refusal(EventChatRefusedException.off);
    page.server
      ..muteErrors.add(off)
      ..readsRefused = off;
    await tap(tester, confirm);

    expect(confirm, findsNothing);
    expect(find.byKey(EventChatScreen.closedKey), findsOneWidget);
    await page.close(tester);
  });

  testWidgets('fits 320dp at 2.0 text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final page = ChatHarness()
      ..event = chatEvent(role: EventRole.moderator)
      ..server.post('his', by: FakeEventChatServer.bo);
    page.server.muteOf(
      'att-bartholomew-the-considerably-long-named',
      until: ChatHarness.today.add(const Duration(days: 40)),
    );
    await page.open(tester, state: moderating);
    await askToMute(tester, 'm1');
    page.server.muteErrors.add(
      refusal(EventChatRefusedException.muteEndPast),
    );
    await tap(tester, confirm);
    expect(find.byKey(ChatMuteDialog.failedKey), findsOneWidget);
    await tap(tester, cancel);

    await openPeople(tester);
    page.server.muteErrors.add(
      refusal(EventChatRefusedException.muteNotAllowed),
    );
    await tap(
      tester,
      unmute('att-bartholomew-the-considerably-long-named'),
    );
    expect(find.textContaining("Unmuting didn't work"), findsOneWidget);
    expect(tester.takeException(), isNull);
    await page.close(tester);
  });

  test('nothing here prints a name', () {
    const who = ChatAuthor(id: 'bo', username: 'SECRET', displayName: 'SECRET');
    final mute = ChatMute(
      attendeeId: 'att-bo',
      mutedAt: ChatHarness.today,
      user: who,
    );
    final state = ChatMutesState(
      mutes: [mute],
      writing: const {'att-bo'},
      lifted: who,
    );
    for (final printed in ['$mute', '$state']) {
      expect(printed, isNot(contains('SECRET')));
      expect(printed, contains('att-bo'));
    }
  });

  group('accessibility audit', () {
    late ChatHarness page;

    void audit(
      String state,
      Future<void> Function(WidgetTester tester) arrange, {
      bool someone = true,
    }) => auditScreen(
      state,
      pump: (tester, theme) async {
        page = chat();
        if (someone) page.server.muteOf('att-bo');
        addTearDown(() => page.close(tester));
        await page.open(tester, theme: theme, state: moderating);
      },
      arrange: arrange,
    );

    audit('muted', (tester) async {
      await askToMute(tester, 'm2');
      await tap(tester, confirm);
    });
    audit('the menu open', (tester) => tap(tester, more));
    audit('asking to mute, refused', (tester) async {
      await askToMute(tester, 'm2');
      page.server.muteErrors.add(
        refusal(EventChatRefusedException.muteEndPast),
      );
      await tap(tester, confirm);
    });
    audit('muted people, one not unmuted', (tester) async {
      await openPeople(tester);
      page.server.muteErrors.add(const EventChatTransientException('x'));
      await tap(tester, unmute('att-bo'));
    });
    audit('nobody muted', openPeople, someone: false);
  });
}
