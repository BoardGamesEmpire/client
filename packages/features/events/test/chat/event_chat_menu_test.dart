import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:events/src/chat/chat_emoji_popup.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_status_line.dart';
import 'package:events/src/screens/event_chat_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

import '../support/chat_harness.dart';
import '../support/fake_event_chat_server.dart';

final String _heart = ChatEmoji.redHeart.character;
final String _thumbsUp = ChatEmoji.thumbsUp.character;
final String _dice = ChatEmoji.dice.character;

void main() {
  final field = find.byKey(ChatComposer.fieldKey);
  final popup = find.byType(ChatEmojiList);

  Finder menu(String id) => find.byKey(ChatMessageRow.menuKey(id));
  Finder reply(String id) => find.byKey(ChatMessageRow.replyKey(id));
  Finder more(String id) => find.byKey(ChatMessageRow.moreEmojiKey(id));
  Finder emoji(String id, String character) =>
      find.byKey(ChatMessageRow.emojiKey(id, character));
  Finder choice(String character) =>
      find.byKey(ChatEmojiList.emojiKey(character));
  Finder said(String text) => find.textContaining(text, findRichText: true);

  /// Whether the button takes a press.
  bool presses(WidgetTester tester, Finder button) =>
      tester.widget<IconButton>(button).onPressed != null;

  Future<void> openMenu(WidgetTester tester, String id) async {
    await tester.ensureVisible(menu(id));
    await tester.pumpAndSettle();
    await tester.tap(menu(id));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> hold(
    WidgetTester tester,
    Offset at, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final pointer = await tester.startGesture(at, kind: kind);
    await tester.pump(const Duration(milliseconds: 700));
    await pointer.up();
    await tester.pumpAndSettle();
  }

  /// A chat with a message of Ada's, `m1`, and one of the viewer's, `m2`.
  ChatHarness two() => ChatHarness()
    ..server.post('hers')
    ..server.post('mine', by: FakeEventChatServer.me);

  group('holding a message', () {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
        testWidgets('by ${kind.name} opens its menu where it is held, and a '
            'tap does not, on ${platform.name}', (tester) async {
          final chat = two();
          await chat.open(
            tester,
            theme: pointerPlatformTheme(platform: platform),
          );
          final text = tester.getCenter(said('hers'));

          await tester.tapAt(text, kind: kind);
          await tester.pumpAndSettle();
          expect(reply('m1'), findsNothing);

          // Not as the second of a double tap, which selects a word.
          await tester.pump(kDoubleTapTimeout);
          await hold(tester, text, kind: kind);
          expect(reply('m1'), findsOneWidget);
          expect(
            tester.getRect(emoji('m1', _heart)).left,
            moreOrLessEquals(text.dx, epsilon: 12),
          );
          await chat.close(tester);
        });
      }
    }

    testWidgets('on a link, or on who wrote it, opens the menu and not what '
        'a tap does', (tester) async {
      final chat = ChatHarness();
      chat.server.post('[the list](https://example.com/list)');
      await chat.open(tester);
      final author = tester.getCenter(
        find.byKey(ChatMessageRow.authorKey('m1')),
      );
      final link = tester.getCenter(said('the list'));

      for (final at in [author, link]) {
        await hold(tester, at);
        expect(reply('m1'), findsOneWidget);
        await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
        expect(reply('m1'), findsNothing);
      }
      expect(chat.people, isEmpty);
      expect(chat.opened, isEmpty);

      await tester.tapAt(author);
      await tester.tapAt(link);
      expect(chat.people, hasLength(1));
      expect(chat.opened, hasLength(1));
      await chat.close(tester);
    });

    testWidgets("a mouse's drag still selects text", (tester) async {
      final copies = captureClipboardCopies();
      final chat = ChatHarness();
      chat.server.post('Who is bringing the expansion');
      await chat.open(tester, theme: pointerPlatformTheme());
      final text = tester.getRect(said('expansion'));

      await mouseDrag(
        tester,
        text.centerLeft + const Offset(1, 0),
        text.centerRight - const Offset(1, 0),
      );
      await sendCopyShortcut(tester);

      expect(copies.single, contains('bringing the'));
      expect(reply('m1'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a drag down the page scrolls it', (tester) async {
      final chat = ChatHarness();
      for (var i = 1; i <= 30; i++) {
        chat.server.post('message $i');
      }
      await chat.open(tester);
      final before = tester.getTopLeft(said('message 29'));
      await tester.drag(said('message 29'), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(said('message 29')).dy, greaterThan(before.dy));
      expect(reply('m29'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('does nothing to one deleted, or being changed', (
      tester,
    ) async {
      final chat = two();
      final answer = Completer<void>();
      await chat.open(tester);
      chat.server.remove(1);
      await tester.pumpAndSettle();
      await hold(tester, tester.getCenter(said('Message deleted')));
      expect(find.byType(MenuItemButton), findsNothing);

      await openMenu(tester, 'm2');
      await press(tester, find.byKey(ChatMessageRow.deleteKey('m2')));
      chat.server
        ..hold = (() => answer.future)
        // Its frame would be the answer.
        ..onFrame = null;
      await tester.tap(find.byKey(EventChatScreen.deleteConfirmKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final pointer = await tester.startGesture(
        tester.getCenter(said('mine')),
      );
      await tester.pump(const Duration(milliseconds: 700));
      await pointer.up();
      await tester.pump();
      expect(find.byType(MenuItemButton), findsNothing);
      answer.complete();
      await chat.close(tester);
    });
  });

  group('reacting from the menu', () {
    testWidgets('a press adds the emoji and closes the menu, and one on the '
        "viewer's own takes it back", (tester) async {
      final handle = tester.ensureSemantics();
      final chat = two();
      await chat.open(tester);

      await openMenu(tester, 'm1');
      expect(
        tester.getSemantics(emoji('m1', _thumbsUp)),
        isSemantics(
          label: 'thumbs up',
          isButton: true,
          isEnabled: true,
          hasCheckedState: true,
          isChecked: false,
          hasTapAction: true,
        ),
      );
      await press(tester, emoji('m1', _thumbsUp));
      expect(chat.server.reacted, [(id: 'm1', emoji: _thumbsUp, on: true)]);
      expect(reply('m1'), findsNothing);
      expect(focusIsWithin(menu('m1')), isTrue);

      await openMenu(tester, 'm1');
      expect(
        tester.getSemantics(emoji('m1', _thumbsUp)),
        isSemantics(label: 'thumbs up', isChecked: true),
      );
      expect(
        tester.getSemantics(emoji('m1', _heart)),
        isSemantics(label: 'red heart', isChecked: false),
      );
      await press(tester, emoji('m1', _thumbsUp));
      expect(chat.server.reacted.last, (id: 'm1', emoji: _thumbsUp, on: false));
      expect(chat.server.rows.first.reactions, isEmpty);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets("someone else's is not the viewer's", (tester) async {
      final chat = two();
      chat.server.reactAs(1, 'bo', _heart);
      await chat.open(tester);
      await openMenu(tester, 'm1');
      await press(tester, emoji('m1', _heart));
      expect(chat.server.reacted.single.on, isTrue);
      await chat.close(tester);
    });

    testWidgets('one that fails says so', (tester) async {
      final chat = two();
      await chat.open(tester);
      chat.server.reactionErrors.add(
        const EventChatRefusedException(
          'x',
          statusCode: 409,
          code: EventChatRefusedException.tooManyReactions,
          max: 20,
        ),
      );
      await openMenu(tester, 'm1');
      await press(tester, emoji('m1', _heart));
      expect(
        said(
          "Your reaction wasn't added. A message can have 20 different emoji.",
        ),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets("by keyboard the menu's button opens it on the first emoji, "
        'and the arrows move along the row and into the options', (
      tester,
    ) async {
      final chat = two();
      await chat.open(tester);
      await tabUntilFocusWithin(tester, menu('m1'));
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      expect(focusIsWithin(emoji('m1', _heart)), isTrue);

      await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowRight);
      expect(focusIsWithin(emoji('m1', _thumbsUp)), isTrue);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIsWithin(reply('m1')), isTrue);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowUp);
      expect(
        ChatEmoji.quick.any(
          (each) => focusIsWithin(emoji('m1', each.character)),
        ),
        isTrue,
      );

      await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
      expect(reply('m1'), findsNothing);
      expect(focusIsWithin(menu('m1')), isTrue);
      await chat.close(tester);
    });

    for (final (name, key) in [
      ('Enter', LogicalKeyboardKey.enter),
      ('Space', LogicalKeyboardKey.space),
    ]) {
      for (final offline in [false, true]) {
        testWidgets("$name held on the menu's button only opens it"
            '${offline ? ', offline too' : ''}', (tester) async {
          final chat = two();
          await chat.open(tester, offline: offline);
          await tabUntilFocusWithin(tester, menu('m1'));
          await tester.sendKeyDownEvent(key);
          await tester.pumpAndSettle();
          final first = offline ? reply('m1') : emoji('m1', _heart);
          expect(focusIsWithin(first), isTrue);
          for (var i = 0; i < 3; i++) {
            await tester.sendKeyRepeatEvent(key);
            await tester.pumpAndSettle();
          }
          await tester.sendKeyUpEvent(key);

          expect(focusIsWithin(first), isTrue);
          expect(chat.server.reacted, isEmpty);
          await chat.close(tester);
        });
      }
    }

    testWidgets('someone who may not post can only take their own back, and '
        'is told why', (tester) async {
      final chat = two();
      chat.server
        ..reactAs(1, 'me', _thumbsUp)
        ..reactAs(1, 'bo', _heart);
      await chat.open(
        tester,
        state: chatTopicJson(postRefusal: EventChatRefusedException.muted),
      );
      await openMenu(tester, 'm1');

      expect(presses(tester, emoji('m1', _heart)), isFalse);
      expect(presses(tester, emoji('m1', _thumbsUp)), isTrue);
      expect(focusIsWithin(emoji('m1', _thumbsUp)), isTrue);
      expect(
        find.descendant(
          of: find.byKey(ChatMessageRow.emojiRowKey('m1')),
          matching: find.text('A host has muted you in this chat.'),
        ),
        findsOneWidget,
      );
      await press(tester, emoji('m1', _thumbsUp));
      expect(chat.server.reacted, [(id: 'm1', emoji: _thumbsUp, on: false)]);
      await chat.close(tester);
    });

    testWidgets('offline nothing can be added or taken back, and it says why', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = two();
      chat.server.reactAs(1, 'me', _thumbsUp);
      await chat.open(tester, offline: true);
      await openMenu(tester, 'm1');

      for (final each in ChatEmoji.quick) {
        expect(presses(tester, emoji('m1', each.character)), isFalse);
      }
      expect(presses(tester, more('m1')), isFalse);
      expect(
        find.descendant(
          of: find.byKey(ChatMessageRow.emojiRowKey('m1')),
          matching: find.text('Needs a connection'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(emoji('m1', _heart)),
        isSemantics(
          label: 'red heart',
          hint: 'Needs a connection',
          isEnabled: false,
        ),
      );
      expect(focusIsWithin(reply('m1')), isTrue);
      handle.dispose();
      await chat.close(tester);
    });

    for (final (name, of) in [
      (
        'a server without reactions',
        () => two()..server.servesReactions = false,
      ),
      (
        'a session that cannot say whose it is',
        () => ChatHarness(viewer: null)..server.post('hers'),
      ),
    ]) {
      testWidgets('$name offers none, and the options as before', (
        tester,
      ) async {
        final chat = of();
        if (!chat.server.servesReactions) {
          chat.server.rows.setAll(0, [
            for (final row in chat.server.rows) row.copyWith(reactions: null),
          ]);
        }
        await chat.open(tester);
        await openMenu(tester, 'm1');
        expect(find.byKey(ChatMessageRow.emojiRowKey('m1')), findsNothing);
        expect(reply('m1'), findsOneWidget);
        expect(focusIsWithin(reply('m1')), isTrue);
        await chat.close(tester);
      });
    }

    testWidgets('fits 320dp at 2.0 text, each emoji a full target', (
      tester,
    ) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final chat = two()..server.moderates = true;
      await chat.open(tester, state: chatTopicJson(moderates: true));

      Future<void> expectFits(Iterable<Finder> buttons) async {
        expect(tester.takeException(), isNull);
        for (final button in buttons) {
          expect(button.hitTestable(), findsOneWidget);
          final box = tester.getRect(button);
          expect(box.width, greaterThanOrEqualTo(48));
          expect(box.height, greaterThanOrEqualTo(48));
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(320));
        }
      }

      await openMenu(tester, 'm2');
      await expectFits([
        for (final each in ChatEmoji.quick) emoji('m2', each.character),
        more('m2'),
      ]);
      await press(tester, more('m2'));
      for (final each in ChatEmoji.values) {
        await tester.ensureVisible(choice(each.character));
        await tester.pumpAndSettle();
        await expectFits([choice(each.character)]);
      }
      await chat.close(tester);
    });

    testWidgets('the row is one line on a phone 360dp wide', (tester) async {
      useViewSize(tester, const Size(360, 760));
      final chat = two();
      await chat.open(tester);
      await openMenu(tester, 'm1');
      expect(
        tester.getCenter(more('m1')).dy,
        tester.getCenter(emoji('m1', _heart)).dy,
      );
      await chat.close(tester);
    });
  });

  group('the rest of the emoji', () {
    Future<ChatHarness> opened(
      WidgetTester tester, {
      Map<String, Object?>? state,
      void Function(FakeEventChatServer server)? arrange,
    }) async {
      final chat = two();
      arrange?.call(chat.server);
      await chat.open(tester, state: state);
      await openMenu(tester, 'm1');
      await press(tester, more('m1'));
      return chat;
    }

    testWidgets('are in a pop-up, where a pick reacts, closes it, and gives '
        "focus back to the message's menu", (tester) async {
      final chat = await opened(tester);
      expect(find.text('Add a reaction'), findsOneWidget);
      for (final each in ChatEmoji.values) {
        expect(choice(each.character), findsOneWidget);
      }

      await tester.ensureVisible(choice(_dice));
      await press(tester, choice(_dice));
      expect(popup, findsNothing);
      expect(chat.server.reacted, [(id: 'm1', emoji: _dice, on: true)]);
      expect(focusIsWithin(menu('m1')), isTrue);
      await chat.close(tester);
    });

    for (final (name, key) in [
      ('Enter', LogicalKeyboardKey.enter),
      ('Space', LogicalKeyboardKey.space),
    ]) {
      testWidgets('$name held on one picks it once', (tester) async {
        final chat = await opened(tester);
        await tabUntilFocusWithin(tester, choice(_heart));
        await tester.sendKeyDownEvent(key);
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyRepeatEvent(key);
        }
        await tester.pumpAndSettle();
        await tester.sendKeyUpEvent(key);

        expect(find.byType(EventChatScreen), findsOneWidget);
        expect(chat.server.reacted, hasLength(1));
        expect(focusIsWithin(menu('m1')), isTrue);
        await chat.close(tester);
      });
    }

    testWidgets('the key held to open them picks none', (tester) async {
      final chat = two();
      await chat.open(tester);
      await openMenu(tester, 'm1');
      for (final _ in ChatEmoji.quick) {
        await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(focusIsWithin(more('m1')), isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(popup, findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(popup, findsOneWidget);
      expect(chat.server.reacted, isEmpty);
      await chat.close(tester);
    });

    testWidgets('closing it without a pick gives focus back too', (
      tester,
    ) async {
      final chat = await opened(tester);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
      expect(popup, findsNothing);
      expect(chat.server.reacted, isEmpty);
      expect(focusIsWithin(menu('m1')), isTrue);
      await chat.close(tester);
    });

    testWidgets('someone who may not post can only take theirs back there', (
      tester,
    ) async {
      final chat = await opened(
        tester,
        state: chatTopicJson(postRefusal: EventChatRefusedException.muted),
        arrange: (server) => server.reactAs(1, 'me', _dice),
      );
      expect(presses(tester, choice(_heart)), isFalse);
      expect(presses(tester, choice(_dice)), isTrue);
      expect(
        find.descendant(
          of: popup,
          matching: find.text('A host has muted you in this chat.'),
        ),
        findsOneWidget,
      );
      await chat.close(tester);
    });

    testWidgets('it follows the chat while it is open', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = await opened(tester);
      chat.server.reactAs(1, 'me', _heart);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(choice(_heart)),
        isSemantics(label: 'red heart', isChecked: true),
      );
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('it goes when the message is deleted, and focus goes to the '
        'next', (tester) async {
      final chat = await opened(tester);
      chat.server.remove(1);
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(focusIsWithin(menu('m2')), isTrue);
      await chat.close(tester);
    });

    testWidgets('it goes when the chat closes', (tester) async {
      final chat = await opened(tester);
      await chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      );
      expect(popup, findsNothing);
      expect(find.byKey(EventChatScreen.closedKey), findsOneWidget);
      await chat.close(tester);
    });
  });

  group('with the menu open', () {
    testWidgets('the message being deleted closes it, and focus goes to the '
        "next message's", (tester) async {
      final chat = two();
      await chat.open(tester);
      await hold(tester, tester.getCenter(said('hers')));
      expect(emoji('m1', _heart), findsOneWidget);
      chat.server.remove(1);
      await tester.pumpAndSettle();
      expect(emoji('m1', _heart), findsNothing);
      expect(focusIsWithin(menu('m2')), isTrue);
      await chat.close(tester);
    });

    testWidgets('the chat closing takes it and the message', (tester) async {
      final chat = two();
      await chat.open(tester);
      await hold(tester, tester.getCenter(said('hers')));
      await chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      );
      expect(emoji('m1', _heart), findsNothing);
      expect(reply('m1'), findsNothing);
      expect(said('hers'), findsNothing);
      await chat.close(tester);
    });

    testWidgets('a mute reaches it', (tester) async {
      final chat = two();
      await chat.open(tester);
      await openMenu(tester, 'm1');
      await chat.join(
        tester,
        state: chatTopicJson(postRefusal: EventChatRefusedException.muted),
      );
      expect(presses(tester, emoji('m1', _heart)), isFalse);
      await chat.close(tester);
    });
  });

  group('a screen reader is told', () {
    Finder told(String words) => find.descendant(
      of: find.byType(ChatAnnouncer),
      matching: find.bySemanticsLabel(words),
    );

    testWidgets('of a reaction the viewer adds or takes back, once', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = two();
      await chat.open(tester);
      await openMenu(tester, 'm1');
      await tester.tap(emoji('m1', _thumbsUp));
      await tester.pump();
      await tester.pump();
      expect(told('Added thumbs up'), findsOneWidget);
      await tester.pump(ChatAnnouncer.stay);
      await tester.pump();
      expect(told('Added thumbs up'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(told('Added thumbs up'), findsNothing);

      await openMenu(tester, 'm1');
      await tester.tap(emoji('m1', _thumbsUp));
      await tester.pump();
      await tester.pump();
      expect(told('Removed thumbs up'), findsOneWidget);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('of the same one on another message at once, as news of its '
        'own', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = two();
      await chat.open(tester);
      Future<SemanticsNode> add(String id) async {
        await tester.tap(menu(id));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(emoji(id, _thumbsUp));
        await tester.pump();
        await tester.pump();
        return tester.getSemantics(told('Added thumbs up'));
      }

      final first = await add('m1');
      expect((await add('m2')).id, isNot(first.id));
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets("nothing of anyone else's", (tester) async {
      final handle = tester.ensureSemantics();
      final chat = two();
      await chat.open(tester);
      chat.server.reactAs(1, 'bo', _thumbsUp);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.descendant(
            of: find.byType(ChatAnnouncer),
            matching: find.bySemanticsLabel(RegExp('.+')),
          ),
          findsNothing,
        );
      }
      handle.dispose();
      await chat.close(tester);
    });
  });

  group('editing while a reaction is on its way', () {
    testWidgets('its failure leaves a save to end the edit', (tester) async {
      final chat = two();
      await chat.open(tester);
      final reaction = Completer<void>();
      chat.server
        ..holdReaction = (() => reaction.future)
        // Else the text alone would show that the edit was made.
        ..onStore = ((body) => body.toUpperCase())
        ..reactionErrors.add(const EventChatPermanentException('x'));
      await openMenu(tester, 'm2');
      await press(tester, emoji('m2', _heart));

      await openMenu(tester, 'm2');
      await press(tester, find.byKey(ChatMessageRow.editKey('m2')));
      await tester.enterText(field, 'changed');
      await tester.pump();
      final save = Completer<void>();
      chat.server.hold = () => save.future;
      await tester.tap(find.byKey(ChatComposer.sendKey));
      await tester.pump();
      // Of the save alone: the reaction's failure comes before its answer.
      chat.server.hold = null;
      reaction.complete();
      await tester.pump();
      expect(find.byKey(EventChatScreen.writeFailedKey), findsOneWidget);
      save.complete();
      await tester.pumpAndSettle();

      expect(find.text('Editing your message'), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await chat.close(tester);
    });

    testWidgets('leaving the edit leaves word that it failed', (tester) async {
      final chat = two();
      await chat.open(tester);
      chat.server.reactionErrors.add(const EventChatPermanentException('x'));
      await openMenu(tester, 'm2');
      await press(tester, emoji('m2', _heart));
      expect(find.byKey(EventChatScreen.writeFailedKey), findsOneWidget);

      await openMenu(tester, 'm2');
      await press(tester, find.byKey(ChatMessageRow.editKey('m2')));
      await press(tester, find.byKey(ChatComposer.cancelEditKey));
      expect(find.byKey(EventChatScreen.writeFailedKey), findsOneWidget);
      await chat.close(tester);
    });
  });

  group('accessibility audit', () {
    late ChatHarness chat;

    void audit(
      String state, {
      Map<String, Object?>? topic,
      bool offline = false,
      bool all = false,
    }) => auditScreen(
      state,
      pump: (tester, theme) async {
        chat = two();
        chat.server.reactAs(1, 'me', _thumbsUp);
        addTearDown(() => chat.close(tester));
        await chat.open(tester, theme: theme, offline: offline, state: topic);
      },
      arrange: (tester) async {
        await openMenu(tester, 'm1');
        if (all) await press(tester, more('m1'));
      },
    );

    final muted = chatTopicJson(postRefusal: EventChatRefusedException.muted);
    audit('EventChatScreen: the emoji in a menu');
    audit('EventChatScreen: the emoji in a menu, muted', topic: muted);
    audit('EventChatScreen: the emoji in a menu, offline', offline: true);
    audit('EventChatScreen: every emoji', all: true);
  });
}
