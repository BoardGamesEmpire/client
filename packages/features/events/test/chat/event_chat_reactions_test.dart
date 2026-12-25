import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:events/src/chat/chat_message_row.dart';
import 'package:events/src/chat/chat_reactors_popup.dart';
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

final String _heart = ChatEmoji.redHeart.character;
final String _thumbsUp = ChatEmoji.thumbsUp.character;
final String _dice = ChatEmoji.dice.character;

/// One the app has no name for.
const String _sauropod = '\u{1F995}';

void main() {
  final popup = find.byType(ChatReactorsList);
  final heading = find.descendant(of: popup, matching: find.text('Reactions'));

  Finder menu(String id) => find.byKey(ChatMessageRow.menuKey(id));
  Finder chip(String id, String emoji) =>
      find.byKey(ChatMessageRow.reactionKey(id, emoji));
  Finder toggle(String emoji) => find.byKey(ChatReactorsList.toggleKey(emoji));

  /// Whether the button takes a press.
  bool presses(WidgetTester tester, Finder button) =>
      tester.widget<TextButton>(button).onPressed != null;

  /// Every text in the pop-up, in the order it is drawn.
  List<String> words(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: popup, matching: find.byType(Text)),
    ))
      text.data!,
  ];

  /// The emoji's sections, in the order they are drawn.
  List<String> sections(WidgetTester tester, List<String> emoji) =>
      [...emoji]..sort(
        (a, b) => tester
            .getTopLeft(toggle(a))
            .dy
            .compareTo(tester.getTopLeft(toggle(b)).dy),
      );

  /// What the page itself tells a screen reader, over which there is no pop-up.
  Finder byPage(String words) => find.descendant(
    of: find.byType(ChatAnnouncer),
    matching: find.bySemanticsLabel(words),
  );

  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// A message of Ada's, `m1`, with each of [reactions] by whom it names, and
  /// one after it.
  ChatHarness reacted(
    List<(String, List<String>)> reactions, {
    String? viewer = 'me',
  }) {
    final chat = ChatHarness(viewer: viewer);
    chat.server.post('hers');
    for (final (emoji, people) in reactions) {
      for (final person in people) {
        chat.server.reactAs(1, person, emoji);
      }
    }
    chat.server.post('mine', by: FakeEventChatServer.me);
    return chat;
  }

  group('under a message', () {
    testWidgets("is a button for each emoji, in the server's order, that says "
        'how many and whether the viewer is one', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = reacted([
        (_thumbsUp, ['bo', 'me']),
        (_sauropod, ['bo']),
        (_heart, ['cy']),
      ]);
      await chat.open(tester);

      expect(
        tester.getSemantics(chip('m1', _thumbsUp)),
        isSemantics(
          label: 'thumbs up, 2, including you',
          hint: 'Shows who reacted',
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(chip('m1', _heart)),
        isSemantics(label: 'red heart, 1', hint: 'Shows who reacted'),
      );
      expect(
        tester.getSemantics(chip('m1', _sauropod)),
        isSemantics(label: '$_sauropod, 1'),
      );
      expect(
        [
          for (final emoji in [_thumbsUp, _sauropod, _heart])
            tester.getTopLeft(chip('m1', emoji)).dx,
        ],
        orderedEquals(
          [
            for (final emoji in [_thumbsUp, _sauropod, _heart])
              tester.getTopLeft(chip('m1', emoji)).dx,
          ]..sort(),
        ),
      );
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('is nothing without any, or from a server without them', (
      tester,
    ) async {
      for (final serves in [true, false]) {
        final chat = ChatHarness()..server.servesReactions = serves;
        chat.server.post('hers');
        await chat.open(tester);
        expect(
          find.byKey(ChatMessageRow.reactionsKey('m1')),
          findsNothing,
        );
        await chat.close(tester);
      }
    });

    testWidgets("the viewer's own shows at once, and goes back if it fails", (
      tester,
    ) async {
      final chat = reacted([]);
      await chat.open(tester);
      chat.server.reactionErrors.add(const EventChatPermanentException('x'));
      await press(tester, menu('m1'));
      await tester.tap(find.byKey(ChatMessageRow.emojiKey('m1', _heart)));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(chip('m1', _heart), findsNothing);
      expect(find.byKey(EventChatScreen.writeFailedKey), findsOneWidget);
      await chat.close(tester);
    });

    testWidgets('a reader and Tab meet them between the text and the menu', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = ChatHarness();
      chat.server
        ..post('[first](https://example.com/a)')
        ..post('[second](https://example.com/b)');
      for (final sequence in [1, 2]) {
        chat.server
          ..reactAs(sequence, 'bo', _heart)
          ..reactAs(sequence, 'bo', _dice);
      }
      await chat.open(tester);

      final met = [
        for (final node in tester.semantics.simulatedAccessibilityTraversal())
          '${node.label}${node.getSemanticsData().tooltip}',
      ].where(RegExp('Ada|first|second|heart|dice').hasMatch).toList();
      expect(met, [
        startsWith('Ada'),
        contains('first'),
        'red heart, 1',
        'dice, 1',
        startsWith("Actions for Ada's"),
        // The second of a run says who wrote it ahead of its text.
        startsWith('Ada, '),
        contains('second'),
        'red heart, 1',
        'dice, 1',
        startsWith("Actions for Ada's"),
      ]);

      await tabUntilFocusWithin(
        tester,
        find.byKey(ChatMessageRow.authorKey('m1')),
      );
      for (final id in ['m1', 'm2']) {
        final buttons = [chip(id, _heart), chip(id, _dice), menu(id)];
        final row = find.ancestor(
          of: menu(id),
          matching: find.byType(ChatMessageRow),
        );
        // The link in the text, and then each button.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(focusIsWithin(row), isTrue);
        expect(buttons.any(focusIsWithin), isFalse);
        for (final button in buttons) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(focusIsWithin(button), isTrue);
        }
      }
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('a hold that begins on one opens the menu, and not who '
        'reacted', (tester) async {
      final chat = reacted([
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      final pointer = await tester.startGesture(
        tester.getCenter(chip('m1', _heart)),
      );
      await tester.pump(const Duration(milliseconds: 700));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(find.byKey(ChatMessageRow.replyKey('m1')), findsOneWidget);
      expect(popup, findsNothing);
      await chat.close(tester);
    });

    testWidgets('focus goes to the menu when the one it is on goes', (
      tester,
    ) async {
      final chat = reacted([
        (_heart, ['bo']),
        (_dice, ['bo']),
      ]);
      await chat.open(tester);
      await tabUntilFocusWithin(tester, chip('m1', _heart));
      chat.server.reactAs(1, 'bo', _dice, on: false);
      await tester.pumpAndSettle();
      expect(focusIsWithin(chip('m1', _heart)), isTrue);
      chat.server.reactAs(1, 'bo', _heart, on: false);
      await tester.pumpAndSettle();
      expect(focusIsWithin(menu('m1')), isTrue);
      await chat.close(tester);
    });

    testWidgets("or to the next message's, when its message is deleted", (
      tester,
    ) async {
      final chat = reacted([
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      await tabUntilFocusWithin(tester, chip('m1', _heart));
      chat.server.remove(1);
      await tester.pumpAndSettle();
      expect(chip('m1', _heart), findsNothing);
      expect(focusIsWithin(menu('m2')), isTrue);
      await chat.close(tester);
    });

    testWidgets('or to the field, when its message is not of the date chosen', (
      tester,
    ) async {
      final chat = reacted([
        (_heart, ['bo']),
      ])..event = chatEvent(dates: [chatDate('o1'), chatDate('o2', day: 10)]);
      await chat.open(tester);
      await tabUntilFocusWithin(tester, chip('m1', _heart));
      await tester.pumpWidget(chat.page(date: 'o1'));
      await tester.pumpAndSettle();
      expect(chip('m1', _heart), findsNothing);
      expect(focusIsWithin(find.byKey(ChatComposer.fieldKey)), isTrue);
      await chat.close(tester);
    });

    testWidgets('20 fit 320dp at 2.0 text', (tester) async {
      useViewSize(tester, const Size(320, 1600));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final emoji = [
        for (final each in ChatEmoji.values.take(20)) each.character,
      ];
      final chat = reacted([
        for (final each in emoji) (each, ['bo', 'me']),
      ]);
      await chat.open(tester);
      expect(tester.takeException(), isNull);
      for (final each in emoji) {
        await tester.ensureVisible(chip('m1', each));
        final box = tester.getRect(chip('m1', each));
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
        expect(box.height, greaterThanOrEqualTo(48));
        expect(box.width, greaterThanOrEqualTo(48));
      }
      await press(tester, chip('m1', emoji.last));
      expect(tester.takeException(), isNull);
      expect(toggle(emoji.last).hitTestable(), findsOneWidget);
      await chat.close(tester);
    });
  });

  group('who reacted', () {
    testWidgets('is listed by emoji: the one pressed, then the rest in order, '
        'with the viewer first, and those without a name counted', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = reacted([
        (_heart, ['gone']),
        (_thumbsUp, ['bo', 'gone', 'me', 'ada', 'gone2']),
        (_dice, ['cy']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _thumbsUp));

      expect(words(tester), [
        'Reactions',
        _thumbsUp,
        'thumbs up, 5',
        'Remove yours',
        'You',
        'Bo',
        'Ada',
        '2 other people',
        _heart,
        'red heart, 1',
        'Add yours',
        '1 other person',
        _dice,
        'dice, 1',
        'Add yours',
        'Cyrus',
      ]);
      expect(
        tester.getSemantics(find.text('thumbs up, 5')),
        isSemantics(label: 'thumbs up, 5', isHeader: true),
      );
      expect(
        tester.getSemantics(toggle(_heart)),
        isSemantics(label: 'Add yours, red heart', isButton: true),
      );
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets("the viewer's own come off and go on in place", (tester) async {
      final chat = reacted([
        (_thumbsUp, ['me', 'bo']),
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      await tabUntilFocusWithin(tester, chip('m1', _thumbsUp));
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      expect(popup, findsOneWidget);

      await press(tester, toggle(_heart));
      expect(chat.server.reacted, [(id: 'm1', emoji: _heart, on: true)]);
      expect(words(tester), contains('red heart, 2'));
      await press(tester, toggle(_thumbsUp));
      expect(chat.server.reacted.last, (id: 'm1', emoji: _thumbsUp, on: false));
      expect(words(tester).sublist(0, 5), [
        'Reactions',
        _thumbsUp,
        'thumbs up, 1',
        'Add yours',
        'Bo',
      ]);

      await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
      expect(focusIsWithin(chip('m1', _thumbsUp)), isTrue);
      await chat.close(tester);
    });

    testWidgets('a press there is told to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = reacted([
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      await tester.tap(toggle(_heart));
      await tester.pump();
      expect(
        find.descendant(
          of: popup,
          matching: find.bySemanticsLabel('Added red heart'),
        ),
        findsOneWidget,
      );
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('and not again by the page, if it closes at once', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = reacted([
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      await tester.tap(toggle(_heart));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(byPage('Added red heart'), findsNothing);
      }
      expect(popup, findsNothing);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('but by the page alone, if it takes the last of all', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final chat = reacted([
        (_heart, ['me']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      await tester.tap(toggle(_heart));
      await tester.pump();
      expect(
        find.descendant(
          of: popup,
          matching: find.bySemanticsLabel('Removed red heart'),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(popup, findsNothing);
      expect(byPage('Removed red heart'), findsOneWidget);
      handle.dispose();
      await chat.close(tester);
    });

    for (final (name, key) in [
      ('Enter', LogicalKeyboardKey.enter),
      ('Space', LogicalKeyboardKey.space),
    ]) {
      testWidgets('$name held on the button there presses it once', (
        tester,
      ) async {
        final chat = reacted([
          (_heart, ['bo']),
        ]);
        await chat.open(tester);
        await press(tester, chip('m1', _heart));
        await tabUntilFocusWithin(tester, toggle(_heart));
        await tester.sendKeyDownEvent(key);
        await tester.pumpAndSettle();
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyRepeatEvent(key);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyUpEvent(key);
        expect(chat.server.reacted, [(id: 'm1', emoji: _heart, on: true)]);
        await chat.close(tester);
      });
    }

    group('one that fails', () {
      const failed = EventChatPermanentException('x');
      final notAdded = find.textContaining("Your reaction wasn't added.");
      final inPopup = find.descendant(of: popup, matching: notAdded);

      /// Whether a screen reader is told of the banner with [text] as it comes.
      bool isRead(WidgetTester tester, Finder text) {
        final icon = find.descendant(
          of: find.ancestor(of: text, matching: find.byType(BgeInlineBanner)),
          matching: find.byType(Icon),
        );
        return tester.getSemantics(icon).flagsCollection.isLiveRegion;
      }

      testWidgets('there says why there, and is not read again by the page', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final chat = reacted([
          (_heart, ['bo']),
        ]);
        await chat.open(tester);
        await press(tester, chip('m1', _heart));
        chat.server.reactionErrors.add(failed);
        await press(tester, toggle(_heart));
        expect(inPopup.hitTestable(), findsOneWidget);
        expect(isRead(tester, inPopup), isTrue);

        await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
        expect(popup, findsNothing);
        expect(notAdded, findsOneWidget);
        expect(isRead(tester, notAdded), isFalse);

        // The next to fail is news.
        chat.server.reactionErrors.add(failed);
        await press(tester, menu('m1'));
        await press(tester, find.byKey(ChatMessageRow.emojiKey('m1', _heart)));
        expect(isRead(tester, notAdded), isTrue);
        handle.dispose();
        await chat.close(tester);
      });

      testWidgets('there goes with the next press', (tester) async {
        final chat = reacted([
          (_heart, ['bo']),
        ]);
        await chat.open(tester);
        await press(tester, chip('m1', _heart));
        chat.server.reactionErrors.add(failed);
        await press(tester, toggle(_heart));
        expect(inPopup, findsOneWidget);
        await press(tester, toggle(_heart));
        expect(inPopup, findsNothing);
        expect(words(tester), contains('red heart, 2'));
        await chat.close(tester);
      });

      testWidgets(
        'after taking the last of all closed it is read by the page',
        (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          final chat = reacted([
            (_heart, ['me']),
          ]);
          await chat.open(tester);
          await press(tester, chip('m1', _heart));
          final gate = Completer<void>();
          chat.server
            ..reactionErrors.add(failed)
            ..holdReaction = () => gate.future;
          await press(tester, toggle(_heart));
          expect(popup, findsNothing);
          gate.complete();
          await tester.pumpAndSettle();
          final notRemoved = find.textContaining(
            "Your reaction wasn't removed.",
          );
          expect(isRead(tester, notRemoved), isTrue);
          handle.dispose();
          await chat.close(tester);
        },
      );

      testWidgets('before it opened is there to read, and not read again', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final chat = reacted([
          (_heart, ['bo']),
        ]);
        await chat.open(tester);
        chat.server.reactionErrors.add(failed);
        await press(tester, menu('m1'));
        await press(tester, find.byKey(ChatMessageRow.emojiKey('m1', _heart)));
        expect(isRead(tester, notAdded), isTrue);

        await press(tester, chip('m1', _heart));
        expect(inPopup, findsOneWidget);
        expect(isRead(tester, inPopup), isFalse);
        await pressKeyAndSettle(tester, LogicalKeyboardKey.escape);
        expect(isRead(tester, notAdded), isFalse);
        handle.dispose();
        await chat.close(tester);
      });

      testWidgets('on another message says nothing there', (tester) async {
        final chat = reacted([
          (_heart, ['bo']),
        ]);
        await chat.open(tester);
        chat.server.reactionErrors.add(failed);
        await press(tester, menu('m2'));
        await press(tester, find.byKey(ChatMessageRow.emojiKey('m2', _heart)));
        await press(tester, chip('m1', _heart));
        expect(notAdded, findsOneWidget);
        expect(inPopup, findsNothing);
        await chat.close(tester);
      });
    });

    testWidgets('taking back the last of one emoji moves focus to the '
        'heading, and the last of all closes it', (tester) async {
      final chat = reacted([
        (_thumbsUp, ['me']),
        (_heart, ['me']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _thumbsUp));
      await tabUntilFocusWithin(tester, toggle(_thumbsUp));
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      expect(toggle(_thumbsUp), findsNothing);
      expect(Focus.of(tester.element(heading)).hasPrimaryFocus, isTrue);

      await press(tester, toggle(_heart));
      expect(popup, findsNothing);
      expect(chat.server.rows.first.reactions, isEmpty);
      expect(focusIsWithin(menu('m1')), isTrue);
      await chat.close(tester);
    });

    testWidgets('someone who may not post can only take theirs back, and is '
        'told why', (tester) async {
      final handle = tester.ensureSemantics();
      final chat = reacted([
        (_thumbsUp, ['me', 'bo']),
        (_heart, ['bo']),
      ]);
      await chat.open(
        tester,
        state: chatTopicJson(postRefusal: EventChatRefusedException.muted),
      );
      await press(tester, chip('m1', _heart));
      const why = 'A host has muted you in this chat.';
      expect(words(tester), contains(why));
      expect(
        tester.getSemantics(toggle(_heart)),
        isSemantics(
          label: 'Add yours, red heart',
          hint: why,
          isEnabled: false,
        ),
      );
      expect(presses(tester, toggle(_heart)), isFalse);
      expect(presses(tester, toggle(_thumbsUp)), isTrue);
      await press(tester, toggle(_thumbsUp));
      expect(presses(tester, toggle(_thumbsUp)), isFalse);
      handle.dispose();
      await chat.close(tester);
    });

    testWidgets('offline neither works, and it says why', (tester) async {
      final chat = reacted([
        (_thumbsUp, ['me', 'bo']),
        (_heart, ['bo']),
      ]);
      await chat.open(tester, offline: true);
      await press(tester, chip('m1', _heart));
      expect(words(tester), contains('Needs a connection'));
      expect(presses(tester, toggle(_heart)), isFalse);
      expect(presses(tester, toggle(_thumbsUp)), isFalse);
      await chat.close(tester);
    });

    testWidgets('it is there to read for a session that cannot say whose it '
        'is', (tester) async {
      final chat = reacted([
        (_heart, ['bo']),
      ], viewer: null);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      expect(words(tester), ['Reactions', _heart, 'red heart, 1', 'Bo']);
      await chat.close(tester);
    });

    testWidgets('one that arrives goes last and moves no other', (
      tester,
    ) async {
      final chat = reacted([
        (_thumbsUp, ['bo']),
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      expect(sections(tester, [_thumbsUp, _heart]), [_heart, _thumbsUp]);
      chat.server
        ..reactAs(1, 'cy', _dice)
        ..reactAs(1, 'cy', _thumbsUp);
      await tester.pumpAndSettle();
      expect(sections(tester, [_dice, _thumbsUp, _heart]), [
        _heart,
        _thumbsUp,
        _dice,
      ]);
      expect(words(tester), contains('thumbs up, 2'));
      await chat.close(tester);
    });

    testWidgets('someone without a name has one once they write', (
      tester,
    ) async {
      final chat = reacted([
        (_heart, ['zed']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      expect(words(tester), contains('1 other person'));
      chat.server.post(
        'hello',
        by: const ChatAuthor(id: 'zed', username: 'zed'),
      );
      await tester.pumpAndSettle();
      expect(words(tester), contains('zed'));
      expect(words(tester), isNot(contains('1 other person')));
      await chat.close(tester);
    });

    testWidgets('or once the roster arrives', (tester) async {
      final chat = reacted([
        (_heart, ['cy']),
      ])..event = chatEvent(roster: false);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      expect(words(tester), contains('1 other person'));
      chat.cache(chatEvent());
      await tester.pumpAndSettle();
      expect(words(tester), contains('Cyrus'));
      expect(words(tester), isNot(contains('1 other person')));
      await chat.close(tester);
    });

    testWidgets('it goes when the message is deleted, and focus goes on', (
      tester,
    ) async {
      final chat = reacted([
        (_heart, ['bo']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      chat.server.remove(1);
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(focusIsWithin(menu('m2')), isTrue);
      await chat.close(tester);
    });

    testWidgets('it goes when the chat closes, and leaves no name', (
      tester,
    ) async {
      final chat = reacted([
        (_heart, ['cy']),
      ]);
      await chat.open(tester);
      await press(tester, chip('m1', _heart));
      expect(find.text('Cyrus'), findsOneWidget);
      await chat.hear(
        tester,
        const LiveTopicLost(code: EventChatRefusedException.off),
      );
      expect(popup, findsNothing);
      expect(find.text('Cyrus'), findsNothing);
      await chat.close(tester);
    });
  });

  group('accessibility audit', () {
    late ChatHarness chat;

    void audit(
      String state, {
      Map<String, Object?>? topic,
      bool offline = false,
      bool open = true,
      bool fails = false,
    }) => auditScreen(
      state,
      pump: (tester, theme) async {
        chat = reacted([
          (_thumbsUp, ['me', 'bo', 'gone']),
          (_heart, ['bo']),
          (_sauropod, ['cy']),
        ]);
        addTearDown(() => chat.close(tester));
        await chat.open(tester, theme: theme, offline: offline, state: topic);
      },
      arrange: (tester) async {
        if (open) await press(tester, chip('m1', _heart));
        if (!fails) return;
        chat.server.reactionErrors.add(const EventChatPermanentException('x'));
        await press(tester, toggle(_heart));
      },
    );

    final muted = chatTopicJson(postRefusal: EventChatRefusedException.muted);
    audit('EventChatScreen: reactions', open: false);
    audit('EventChatScreen: who reacted');
    audit('EventChatScreen: who reacted, one that failed', fails: true);
    audit('EventChatScreen: who reacted, muted', topic: muted);
    audit('EventChatScreen: who reacted, offline', offline: true);
  });
}
