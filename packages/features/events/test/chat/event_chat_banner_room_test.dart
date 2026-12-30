import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_mute_dialog.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

/// The chat's field is under its banners, in a footer that takes at most half
/// the body. With a keyboard up on a phone, a banner whose button goes under
/// its message leaves the field and Send outside that half (#646).
void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  final send = find.byKey(ChatComposer.sendKey);

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<ChatHarness> open(
    WidgetTester tester, {
    bool moderates = false,
  }) async {
    // A phone still, with room beside a button in the test font, whose
    // letters are wider than a real one's.
    useViewSize(tester, const Size(560, 915));
    addTearDown(tester.view.resetViewInsets);
    final chat = ChatHarness()
      ..event = chatEvent(
        role: moderates ? EventRole.moderator : EventRole.participant,
      )
      ..server.post('mine', by: FakeEventChatServer.me)
      ..server.post('his', by: FakeEventChatServer.bo);
    await chat.open(tester, state: chatTopicJson(moderates: moderates));
    return chat;
  }

  Future<void> showKeyboard(WidgetTester tester) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
  }

  void expectRoom(WidgetTester tester, {required Key banner}) {
    final shown = find.byKey(banner);
    final message = find.descendant(of: shown, matching: find.byType(Text));
    final button = find.descendant(
      of: shown,
      matching: find.bySubtype<TextButton>(),
    );
    expect(
      tester.getRect(button).left,
      greaterThanOrEqualTo(tester.getRect(message.first).right),
      reason: 'the button is beside the message',
    );
    expect(field.hitTestable(), findsOneWidget);
    expect(send.hitTestable(), findsOneWidget);
  }

  testWidgets('a failed edit leaves the field and Send in reach', (
    tester,
  ) async {
    final chat = await open(tester);
    await tap(tester, ChatMessageRow.menuKey('m1'));
    await tap(tester, ChatMessageRow.editKey('m1'));
    await showKeyboard(tester);
    chat.server.changeErrors.add(const EventChatTransientException('x'));
    await tester.enterText(field, 'other');
    await tester.pump();
    await tap(tester, ChatComposer.sendKey);

    expectRoom(tester, banner: EventChatScreen.writeFailedKey);
    await chat.close(tester);
  });

  testWidgets('so does a mute', (tester) async {
    final chat = await open(tester, moderates: true);
    await tap(tester, ChatMessageRow.menuKey('m2'));
    await tap(tester, ChatMessageRow.muteKey('m2'));
    await tap(tester, ChatMuteDialog.confirmKey);
    await showKeyboard(tester);

    expectRoom(tester, banner: EventChatScreen.mutedKey);
    await chat.close(tester);
  });

  testWidgets('so does a failed read', (tester) async {
    final chat = await open(tester);
    chat.server.readsRefused = const EventChatTransientException('x');
    await tap(tester, EventChatScreen.refreshKey);
    await showKeyboard(tester);

    expectRoom(tester, banner: EventChatScreen.staleKey);
    await chat.close(tester);
  });
}
