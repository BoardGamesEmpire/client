import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

const ChatAuthor _me = FakeEventChatServer.me;

void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  final send = find.byKey(ChatComposer.sendKey);
  final cancelEdit = find.byKey(ChatComposer.cancelEditKey);
  final failed = find.byKey(EventChatScreen.writeFailedKey);
  final confirm = find.byKey(EventChatScreen.deleteConfirmKey);

  Finder menu(String id) => find.byKey(ChatMessageRow.menuKey(id));
  Finder said(String text) => find.textContaining(text, findRichText: true);

  String typed(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  Future<void> openMenu(WidgetTester tester, String id) async {
    await tester.ensureVisible(menu(id));
    await tester.pumpAndSettle();
    await tester.tap(menu(id));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String id, Key item) async {
    await openMenu(tester, id);
    await tester.tap(find.byKey(item));
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester, String id) =>
      pick(tester, id, ChatMessageRow.editKey(id));

  Future<void> delete(WidgetTester tester, String id) =>
      pick(tester, id, ChatMessageRow.deleteKey(id));

  Future<void> save(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
  }

  /// Whether each of Edit and Delete is offered on the message [id].
  Future<(bool, bool)> offered(WidgetTester tester, String id) async {
    await openMenu(tester, id);
    final both = (
      find.byKey(ChatMessageRow.editKey(id)).evaluate().isNotEmpty,
      find.byKey(ChatMessageRow.deleteKey(id)).evaluate().isNotEmpty,
    );
    await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
    return both;
  }

  /// A chat with a message of the viewer's, `m1`, and one of Ada's, `m2`.
  ChatHarness two() => ChatHarness()
    ..server.post('mine', by: _me)
    ..server.post('hers');

  group('what is offered', () {
    testWidgets('Edit shows on your own message while editing is allowed', (
      tester,
    ) async {
      final chat = two();
      await chat.open(tester);
      expect(await offered(tester, 'm1'), (true, true));
      expect(await offered(tester, 'm2'), (false, false));

      for (final code in [
        EventChatRefusedException.muted,
        EventChatRefusedException.editNotAllowed,
      ]) {
        await chat.hear(
          tester,
          LiveTopicStateChanged(state: chatTopicJson(editRefusal: code)),
        );
        expect(await offered(tester, 'm1'), (false, true), reason: code);
      }
      await chat.close(tester);
    });

    testWidgets('with no topic state, on your own', (tester) async {
      final chat = two();
      await chat.open(tester);
      await chat.hear(tester, const LiveTopicLost(code: 'LIVE_ELSEWHERE'));

      expect(await offered(tester, 'm1'), (true, true));
      expect(await offered(tester, 'm2'), (false, false));
      await chat.close(tester);
    });

    testWidgets("Delete shows on your own, and on anyone's where you "
        'moderate, muted or read-only too', (tester) async {
      final chat = two();
      await chat.open(
        tester,
        state: chatTopicJson(
          postRefusal: EventChatRefusedException.readOnly,
          editRefusal: EventChatRefusedException.readOnly,
          moderates: true,
        ),
      );
      expect(await offered(tester, 'm1'), (false, true));
      expect(await offered(tester, 'm2'), (false, true));

      await chat.hear(
        tester,
        LiveTopicStateChanged(state: chatTopicJson(mayDeleteOwn: false)),
      );
      expect(await offered(tester, 'm1'), (true, false));
      expect(await offered(tester, 'm2'), (false, false));
      await chat.close(tester);
    });

    testWidgets('Delete waits for a connection, and Edit does not', (
      tester,
    ) async {
      final chat = two();
      await chat.open(tester, offline: true);
      await openMenu(tester, 'm1');

      MenuItemButton item(Key key) =>
          tester.widget<MenuItemButton>(find.byKey(key));
      expect(item(ChatMessageRow.editKey('m1')).onPressed, isNotNull);
      expect(item(ChatMessageRow.deleteKey('m1')).onPressed, isNull);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
      await chat.close(tester);
    });
  });

  group('editing', () {
    testWidgets("puts the message's text in the field, and saves what it "
        'becomes', (tester) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      expect(find.text('Editing your message'), findsOneWidget);
      expect(typed(tester), 'mine');
      expect(focusIsWithin(field), isTrue);

      await save(tester, ' mine, changed ');
      expect(chat.server.changes, [(id: 'm1', body: 'mine, changed')]);
      expect(chat.server.sends, isEmpty);
      expect(find.text('Editing your message'), findsNothing);
      expect(typed(tester), isEmpty);
      expect(said('mine, changed'), findsOneWidget);
      expect(focusIsWithin(field), isTrue);
      await chat.close(tester);
    });

    testWidgets('says it is saving, and takes no other change meanwhile', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = two();
      await chat.open(tester);
      final held = Completer<void>();
      chat.server
        ..onFrame = null
        ..hold = () => held.future;
      await edit(tester, 'm1');
      await tester.enterText(field, 'other');
      await tester.pump();
      await tester.tap(send);
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Saving…'), findsOneWidget);
      expect(typed(tester), 'other');
      expect(tester.widget<TextField>(field).readOnly, isTrue);
      await tester.tap(send);
      await tester.tap(cancelEdit);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tap(menu('m1'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Editing your message'), findsOneWidget);
      expect(find.byKey(ChatMessageRow.replyKey('m1')), findsNothing);
      expect(find.byTooltip('Updating this message'), findsOneWidget);
      expect(chat.server.changes, hasLength(1));

      held.complete();
      await tester.pumpAndSettle();
      expect(find.text('Editing your message'), findsNothing);
      expect(find.byTooltip('Updating this message'), findsNothing);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('unchanged text is not sent', (tester) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      await tester.tap(send);
      await tester.pumpAndSettle();

      expect(chat.server.changes, isEmpty);
      expect(find.text('Editing your message'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a message half written, and what it answers, come back '
        'however the edit ends', (tester) async {
      final chat = two()..server.post('mine too', by: _me);
      await chat.open(tester);
      await pick(tester, 'm2', ChatMessageRow.replyKey('m2'));
      await tester.enterText(field, 'half a thought');
      await tester.pump();

      void isBack() {
        expect(typed(tester), 'half a thought');
        expect(find.text('Replying to Ada'), findsOneWidget);
      }

      await edit(tester, 'm1');
      expect(find.text('Replying to Ada'), findsNothing);
      await save(tester, 'one');
      isBack();

      await edit(tester, 'm1');
      await tester.tap(cancelEdit);
      await tester.pumpAndSettle();
      isBack();

      // From one edit straight to another.
      await edit(tester, 'm1');
      await edit(tester, 'm3');
      expect(typed(tester), 'mine too');
      await tester.tap(cancelEdit);
      await tester.pumpAndSettle();
      isBack();
      await chat.close(tester);
    });

    testWidgets("Escape leaves the edit, and focus goes back to the message's "
        'menu', (tester) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      await tester.enterText(field, 'never mind');
      await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);

      expect(find.text('Editing your message'), findsNothing);
      expect(typed(tester), isEmpty);
      expect(focusIsWithin(menu('m1')), isTrue);
      expect(chat.server.changes, isEmpty);
      await chat.close(tester);
    });

    testWidgets('one that fails keeps the text, and says why until it is '
        'dismissed', (tester) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      chat.server.changeErrors.add(const EventChatTransientException('x'));
      await save(tester, 'other');

      expect(
        find.text(
          "Your change may not have been saved. The server couldn't be "
          'reached.',
        ),
        findsOneWidget,
      );
      expect(typed(tester), 'other');
      expect(tester.widget<TextField>(field).readOnly, isFalse);

      await tabUntilFocusWithin(
        tester,
        find.byKey(EventChatScreen.writeFailedDismissKey),
      );
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      expect(failed, findsNothing);
      expect(focusIsWithin(field), isTrue);

      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(said('other'), findsOneWidget);
      expect(find.text('Editing your message'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('one whose answer was lost can be saved again', (tester) async {
      final chat = two()..server.onFrame = null;
      await chat.open(tester);
      await edit(tester, 'm1');
      chat.server.lostAnswers = 1;
      await save(tester, 'other');
      expect(failed, findsOneWidget);

      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(failed, findsNothing);
      expect(find.text('Editing your message'), findsNothing);
      expect(chat.server.rows.first.revision, 2);
      await chat.close(tester);
    });

    testWidgets('one whose answer was lost can be put back as it was', (
      tester,
    ) async {
      final chat = two()..server.onFrame = null;
      await chat.open(tester);
      await edit(tester, 'm1');
      chat.server.lostAnswers = 1;
      await save(tester, 'oops SECRET');
      expect(chat.server.rows.first.body, 'oops SECRET');

      await save(tester, 'mine');
      expect(chat.server.rows.first.body, 'mine');
      expect(find.text('Editing your message'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('one whose answer was lost is over once the chat shows it', (
      tester,
    ) async {
      for (final typesOn in [false, true]) {
        final chat = two();
        await chat.open(tester);
        final follow = chat.server.onFrame;
        chat.server
          ..onFrame = null
          ..lostAnswers = 1;
        await edit(tester, 'm1');
        await save(tester, 'other');
        expect(failed, findsOneWidget);
        if (typesOn) await tester.enterText(field, 'other still');
        await tester.pump();

        follow!(chatFrame('chat:message_edited', chat.server.rows.first));
        await tester.pumpAndSettle();
        expect(failed, findsNothing);
        expect(typed(tester), typesOn ? 'other still' : '');
        expect(
          find.text('Editing your message'),
          typesOn ? findsOneWidget : findsNothing,
        );
        await chat.close(tester);
      }
    });

    testWidgets('undo stays within what the field is for', (tester) async {
      Future<void> undo() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(seconds: 1));
      }

      for (final wait in [Duration.zero, const Duration(seconds: 1)]) {
        final chat = two();
        await chat.open(tester);
        await tester.enterText(field, 'half a thought');
        await tester.pump(wait);
        await edit(tester, 'm1');
        await tester.pump(wait);
        await undo();
        expect(typed(tester), 'mine', reason: '$wait');

        await tester.enterText(field, 'mine, changed');
        await tester.pump(const Duration(seconds: 1));
        await undo();
        expect(typed(tester), 'mine', reason: '$wait');
        await undo();
        expect(typed(tester), 'mine', reason: '$wait');

        await tester.enterText(field, 'SECRET');
        await tester.pump(wait);
        await tester.tap(cancelEdit);
        await tester.pumpAndSettle();
        await tester.tap(field);
        await tester.pump(wait);
        await undo();
        expect(typed(tester), 'half a thought', reason: '$wait');
        await tester.enterText(field, 'half a thought more');
        await tester.pump(const Duration(seconds: 1));
        await undo();
        expect(typed(tester), 'half a thought', reason: '$wait');
        await chat.close(tester);
      }
    });

    testWidgets('the keyboard stays up as an edit ends', (tester) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.enterText(field, 'other');
      await tester.pump();
      tester.testTextInput.log.clear();
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);

      expect(find.text('Editing your message'), findsNothing);
      expect(focusIsWithin(field), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        [for (final call in tester.testTextInput.log) call.method],
        isNot(anyElement(anyOf('TextInput.hide', 'TextInput.clearClient'))),
      );
      expect(tester.testTextInput.editingState!['text'], isEmpty);
      await chat.close(tester);
    });

    testWidgets('while it saves, nothing else can take the field', (
      tester,
    ) async {
      final chat = two()..server.post('mine too', by: _me);
      await chat.open(tester);
      await tester.enterText(field, '<!-- x -->');
      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.messageEmpty,
        ),
      );
      await tester.pump();
      await tester.tap(send);
      await tester.pumpAndSettle();
      // At the foot, below what of the list is on screen.
      final takeBack = find.byKey(
        PendingMessageRow.editKey(chat.server.sends.single.key),
        skipOffstage: false,
      );

      await edit(tester, 'm1');
      final held = Completer<void>();
      chat.server
        ..hold = (() => held.future)
        ..changeErrors.add(const EventChatTransientException('x'));
      await tester.enterText(field, 'a long careful rewrite');
      await tester.pump();
      await tester.tap(send);
      await tester.pump(const Duration(milliseconds: 400));

      MenuItemButton item(Key key) =>
          tester.widget<MenuItemButton>(find.byKey(key));
      await tester.ensureVisible(menu('m3'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(menu('m3'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(item(ChatMessageRow.replyKey('m3')).onPressed, isNull);
      expect(item(ChatMessageRow.editKey('m3')).onPressed, isNull);
      expect(item(ChatMessageRow.deleteKey('m3')).onPressed, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<TextButton>(takeBack).onPressed, isNull);

      held.complete();
      await tester.pumpAndSettle();
      expect(failed, findsOneWidget);
      expect(typed(tester), 'a long careful rewrite');
      await tester.tap(find.byKey(EventChatScreen.newMessagesKey));
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(takeBack).onPressed, isNotNull);
      await openMenu(tester, 'm3');
      expect(item(ChatMessageRow.replyKey('m3')).onPressed, isNotNull);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
      await chat.close(tester);
    });

    testWidgets("its heading stays clear of the field's label", (tester) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');

      final heading = tester.getRect(find.text('Editing your message'));
      final label = tester.getRect(
        find.descendant(of: field, matching: find.text('Message')),
      );
      final space = BgeTokens.of(tester.element(field)).spaceSm;
      expect(label.top - heading.bottom, greaterThanOrEqualTo(space));
      await chat.close(tester);
    });

    testWidgets('an edit of a message deleted meanwhile says so and keeps the '
        'text typed', (tester) async {
      for (final heard in [false, true]) {
        final chat = two();
        await chat.open(tester);
        await edit(tester, 'm1');
        await tester.enterText(field, 'a long new text');
        await tester.pump();
        chat.server.remove(1, frame: heard);
        await tester.pumpAndSettle();
        if (!heard) {
          await tester.tap(send);
          await tester.pumpAndSettle();
        }

        expect(
          find.textContaining('This message was deleted'),
          findsOneWidget,
          reason: '$heard',
        );
        expect(failed, findsNothing);
        expect(typed(tester), 'a long new text');
        expect(tester.widget<TextField>(field).readOnly, isTrue);
        expect(tester.widget<IconButton>(send).onPressed, isNull);
        expect(find.text('Message deleted'), findsOneWidget);

        await tester.tap(cancelEdit);
        await tester.pumpAndSettle();
        expect(typed(tester), isEmpty);
        expect(failed, findsNothing);
        expect(focusIsWithin(field), isTrue);
        await chat.close(tester);
      }
    });

    testWidgets('a mute keeps the edit, and says why it has to wait', (
      tester,
    ) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      await tester.enterText(field, 'other');
      await chat.hear(
        tester,
        LiveTopicStateChanged(
          state: chatTopicJson(
            postRefusal: EventChatRefusedException.muted,
            editRefusal: EventChatRefusedException.muted,
          ),
        ),
      );
      expect(find.text('A host has muted you in this chat.'), findsOneWidget);
      expect(typed(tester), 'other');
      expect(tester.widget<TextField>(field).readOnly, isTrue);

      await chat.hear(tester, LiveTopicStateChanged(state: chatTopicJson()));
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(said('other'), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('another date leaves the edit as it is', (tester) async {
      final chat = ChatHarness()
        ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)])
        ..server.post('mine', by: _me, date: 'o1');
      await chat.open(tester);
      await edit(tester, 'm1');
      await tester.pumpWidget(chat.page(date: 'o2'));
      await tester.pumpAndSettle();
      expect(typed(tester), 'mine');
      expect(find.textContaining('Sending for'), findsNothing);

      await save(tester, 'other');
      expect(chat.server.rows.single.body, 'other');
      expect(find.text('Editing your message'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a reply it put aside goes with its date', (tester) async {
      final chat = ChatHarness()
        ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)])
        ..server.post('mine', by: _me, date: 'o1')
        ..server.post('hers', date: 'o1');
      await chat.open(tester);
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      await pick(tester, 'm2', ChatMessageRow.replyKey('m2'));
      expect(find.text('Replying to Ada'), findsOneWidget);
      await edit(tester, 'm1');

      for (final date in ['o2', 'o1']) {
        await tester.pumpWidget(chat.page(date: date));
        await tester.pumpAndSettle();
      }
      expect(said('hers'), findsOneWidget);
      expect(typed(tester), 'mine');
      await tester.tap(cancelEdit);
      await tester.pumpAndSettle();
      expect(find.text('Replying to Ada'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a reply, or a message taken back, ends it', (tester) async {
      final chat = two();
      await chat.open(tester);
      await edit(tester, 'm1');
      await pick(tester, 'm2', ChatMessageRow.replyKey('m2'));
      expect(find.text('Editing your message'), findsNothing);
      expect(find.text('Replying to Ada'), findsOneWidget);
      expect(typed(tester), isEmpty);

      chat.server.sendErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 400,
          code: EventChatRefusedException.messageEmpty,
        ),
      );
      await tester.enterText(field, '<!-- x -->');
      await tester.pump();
      await tester.tap(send);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'half a thought');
      await edit(tester, 'm1');
      final takeBack = find.byKey(
        PendingMessageRow.editKey(chat.server.sends.single.key),
      );
      await tester.ensureVisible(takeBack);
      await tester.tap(takeBack);
      await tester.pumpAndSettle();
      expect(find.text('Editing your message'), findsNothing);
      expect(typed(tester), '<!-- x -->\nhalf a thought');
      expect(focusIsWithin(field), isTrue);
      await chat.close(tester);
    });
  });

  group('deleting', () {
    testWidgets("Delete asks first; another person's names them", (
      tester,
    ) async {
      final chat = two()..server.moderates = true;
      chat.server.post('left', by: null);
      await chat.open(tester, state: chatTopicJson(moderates: true));

      await delete(tester, 'm1');
      expect(find.text('Delete your message?'), findsOneWidget);
      await tester.tap(find.byKey(EventChatScreen.deleteKeepKey));
      await tester.pumpAndSettle();
      expect(chat.server.changes, isEmpty);
      expect(focusIsWithin(menu('m1')), isTrue);

      await delete(tester, 'm3');
      expect(find.text('Delete this message?'), findsOneWidget);
      await tester.tap(find.byKey(EventChatScreen.deleteKeepKey));
      await tester.pumpAndSettle();

      await delete(tester, 'm2');
      expect(find.text("Delete Ada's message?"), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(chat.server.changes, [(id: 'm2', body: null)]);
      expect(said('hers'), findsNothing);
      expect(find.text('Message deleted'), findsOneWidget);
      expect(focusIsWithin(menu('m3')), isTrue);
      await chat.close(tester);
    });

    testWidgets('one that fails says so', (tester) async {
      final chat = two();
      await chat.open(tester);
      chat.server.changeErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 403,
          code: EventChatRefusedException.deleteNotAllowed,
        ),
      );
      await delete(tester, 'm1');
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(
        find.text("The message wasn't deleted. You can't delete it."),
        findsOneWidget,
      );
      expect(said('mine'), findsOneWidget);
      expect(focusIsWithin(menu('m1')), isTrue);
      await chat.close(tester);
    });

    testWidgets('one whose answer was lost says it may not have been', (
      tester,
    ) async {
      final chat = two()..server.onFrame = null;
      await chat.open(tester);
      chat.server.lostAnswers = 1;
      await delete(tester, 'm1');
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(
        find.text(
          "The message may not have been deleted. The server couldn't be "
          'reached.',
        ),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('of the message being edited, it ends the edit', (
      tester,
    ) async {
      final chat = two();
      await chat.open(tester);
      await tester.enterText(field, 'half a thought');
      await edit(tester, 'm1');
      await delete(tester, 'm1');
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(find.text('Editing your message'), findsNothing);
      expect(typed(tester), 'half a thought');
      await chat.close(tester);
    });

    testWidgets('losing the chat ends the edit and closes an open delete '
        'dialog', (tester) async {
      final chat = ChatHarness()
        ..server.post('SECRET', by: _me)
        ..server.moderates = true
        ..server.post('hers');
      await chat.open(tester, state: chatTopicJson(moderates: true));
      await tester.enterText(field, 'my own words');
      await edit(tester, 'm1');
      await tester.enterText(field, 'SECRET, changed');
      await delete(tester, 'm2');
      expect(confirm, findsOneWidget);
      await chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      );

      expect(confirm, findsNothing);
      expect(find.textContaining('Ada'), findsNothing);
      expect(said('SECRET'), findsNothing);
      expect(find.byKey(EventChatScreen.closedKey), findsOneWidget);

      await tester.tap(find.byKey(EventChatScreen.refreshKey));
      await tester.pumpAndSettle();
      expect(typed(tester), 'my own words');
      expect(find.text('Editing your message'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('deleted by someone else while it asks, the dialog goes, and '
        'focus goes to the next message', (tester) async {
      final chat = two();
      await chat.open(tester);
      await delete(tester, 'm1');
      chat.server.remove(1);
      await tester.pumpAndSettle();

      expect(confirm, findsNothing);
      expect(find.text('Message deleted'), findsOneWidget);
      expect(focusIsWithin(menu('m2')), isTrue);
      await chat.close(tester);
    });

    testWidgets('focus goes to the next message when the one it was on is '
        'deleted by someone else', (tester) async {
      final chat = two();
      await chat.open(tester);
      await tabUntilFocusWithin(tester, menu('m1'));
      chat.server.remove(1);
      await tester.pumpAndSettle();

      expect(focusIsWithin(menu('m2')), isTrue);
      await chat.close(tester);
    });

    testWidgets('focus goes to the field when the message it was on leaves '
        'the page', (tester) async {
      final chat = ChatHarness()
        ..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 16)])
        ..server.post('mine', by: _me);
      await chat.open(tester);
      await tabUntilFocusWithin(tester, menu('m1'));
      await tester.pumpWidget(chat.page(date: 'o2'));
      await tester.pumpAndSettle();

      expect(menu('m1'), findsNothing);
      expect(focusIsWithin(field), isTrue);
      await chat.close(tester);
    });
  });

  group('accessibility audit', () {
    late ChatHarness chat;

    void audit(
      String state,
      Future<void> Function(WidgetTester tester) arrange, {
      bool offline = false,
    }) => auditScreen(
      state,
      pump: (tester, theme) async {
        chat = ChatHarness()..server.moderates = true;
        chat.server
          ..post('Who is bringing the expansion?')
          ..post('I am', by: _me);
        addTearDown(() => chat.close(tester));
        await chat.open(
          tester,
          theme: theme,
          offline: offline,
          state: chatTopicJson(moderates: true),
        );
      },
      arrange: arrange,
    );

    audit('a menu open', (tester) => openMenu(tester, 'm2'));
    audit(
      'a menu open while offline',
      (tester) => openMenu(tester, 'm2'),
      offline: true,
    );
    audit('an edit', (tester) => edit(tester, 'm2'));
    audit('an edit that failed', (tester) async {
      await edit(tester, 'm2');
      chat.server.changeErrors.add(const EventChatTransientException('x'));
      await save(tester, 'I can');
    });
    audit('an edit of a deleted message', (tester) async {
      await edit(tester, 'm2');
      chat.server.remove(2);
    });
    audit('the delete dialog', (tester) => delete(tester, 'm1'));
  });
}
