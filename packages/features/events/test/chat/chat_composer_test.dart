import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:events/src/chat/chat_draft_controller.dart';
import 'package:events/src/chat/chat_mention_suggestions.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_topic.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/chat_harness.dart';

void main() {
  late ChatDraftController text;
  late FocusNode field;
  late List<String> sent;
  late int cancelled;
  late int typed;

  setUp(() {
    text = ChatDraftController();
    field = FocusNode();
    sent = [];
    cancelled = 0;
    typed = 0;
  });
  tearDown(() {
    text.dispose();
    field.dispose();
  });

  Future<void> show(
    WidgetTester tester, {
    ChatPermission permission = const ChatPermission(allowed: true),
    ComposerEdit? edit,
    List<MentionablePerson> people = const [],
    ChatQuote? replyTo,
    String? occurrenceId,
    bool offline = false,
    bool Function()? inputMethodComposing,
    bool inBrowser = false,
    ThemeData? theme,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: theme ?? BgeTheme.light(),
      themeAnimationDuration: Duration.zero,
      locale: const Locale('en', 'US'),
      localizationsDelegates: EventsLocalizations.localizationsDelegates,
      supportedLocales: EventsLocalizations.supportedLocales,
      home: BgeConnectivityScope(
        offline: offline,
        noticeShowing: offline,
        onlineOnlyReason: 'Needs a connection',
        child: Scaffold(
          // At the foot, as on the page.
          body: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ChatComposer(
                controller: text,
                focusNode: field,
                permission: permission,
                edit: edit,
                names: ChatNames(
                  timeline: const ChatTimeline.empty(),
                  roster: const [],
                  dates: [chatDate('o1', label: 'Finals')],
                  now: ChatHarness.today,
                ),
                replyTo: replyTo,
                occurrenceId: occurrenceId,
                onSend: (draft) => sent.add(draft.toBody()),
                people: people,
                onCancelReply: () => cancelled++,
                onCancelEdit: () => cancelled++,
                onTyping: () => typed++,
                inputMethodComposing: inputMethodComposing,
                inBrowser: inBrowser,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  final fieldFinder = find.byKey(ChatComposer.fieldKey);
  final sendFinder = find.byKey(ChatComposer.sendKey);

  bool sendWorks(WidgetTester tester) =>
      tester.widget<IconButton>(sendFinder).onPressed != null;

  group('typing', () {
    testWidgets('is told of as the viewer writes a new message', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(fieldFinder, 'h');
      await tester.enterText(fieldFinder, 'hi');

      expect(typed, 2);
    });

    testWidgets('is not told of for blank text', (tester) async {
      await show(tester);
      await tester.enterText(fieldFinder, 'hi');
      typed = 0;

      await tester.enterText(fieldFinder, '  \n ');
      await tester.enterText(fieldFinder, '');

      expect(typed, 0);
    });

    testWidgets('is not told of for an edit', (tester) async {
      await show(tester, edit: (saving: false, deleted: false));
      await tester.enterText(fieldFinder, 'changed');

      expect(typed, 0);
    });

    testWidgets('is not told of for what the app writes, or sends', (
      tester,
    ) async {
      await show(tester);
      text.write(const ChatDraft('put back'));
      await tester.pump();
      expect(typed, 0);

      await tester.tap(sendFinder);
      await tester.pump();

      expect(sent, ['put back']);
      expect(typed, 0);
    });
  });

  group('Enter', () {
    testWidgets('sends what was typed, trimmed, and keeps focus', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(fieldFinder, '  hi there \n');
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);

      expect(sent, ['hi there']);
      expect(text.text, isEmpty);
      expect(field.hasPrimaryFocus, isTrue);

      await tester.enterText(fieldFinder, 'again');
      await pressKeyAndPump(tester, LogicalKeyboardKey.numpadEnter);
      expect(sent, ['hi there', 'again']);
    });

    testWidgets('sends nothing while the platform says it is composing, though '
        'the field does not', (tester) async {
      var composing = true;
      await show(tester, inputMethodComposing: () => composing);
      // What the web's semantic text field reports: no composing range.
      await tester.enterText(fieldFinder, 'にほん');
      await tester.pump();
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, isEmpty);
      expect(text.text, 'にほん');

      composing = false;
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, ['にほん']);
    });

    testWidgets('while composing sends nothing', (tester) async {
      await show(tester);
      await tester.showKeyboard(fieldFinder);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'にほん',
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange(start: 0, end: 3),
        ),
      );
      await tester.pump();
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, isEmpty);
      expect(text.text, 'にほん');

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '日本',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      // Safari's order: the end of the composition, then the Enter that
      // ended it.
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, isEmpty);

      await tester.pump(const Duration(milliseconds: 100));
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, ['日本']);
    });

    testWidgets('with Shift is left to the field, for a new line', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(fieldFinder, 'one');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final handled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      expect(handled, isFalse);
      expect(sent, isEmpty);
      expect(
        tester.widget<TextField>(fieldFinder).keyboardType,
        TextInputType.multiline,
      );
    });

    // Android gives an on-screen keyboard's Enter, which has no scan code, a
    // physical key of its own. A test can only send one with a scan code, so
    // any that isn't an Enter stands in.
    const noKey = PhysicalKeyboardKey.keyZ;

    for (final (keyboard, platform, inBrowser, physicalKey, sends) in [
      ('a phone browser', TargetPlatform.iOS, true, null, false),
      ('a phone browser', TargetPlatform.android, true, null, false),
      ("Android's screen", TargetPlatform.android, false, noKey, false),
      ('a keyboard on Android', TargetPlatform.android, false, null, true),
      ('a keyboard on iOS', TargetPlatform.iOS, false, null, true),
      ('a desktop browser', TargetPlatform.macOS, true, null, true),
      ('a desktop browser', TargetPlatform.windows, true, null, true),
    ]) {
      testWidgets(
        'from $keyboard (${platform.name}) '
        '${sends ? 'sends' : 'is left to the field, for a new line'}',
        (tester) async {
          await show(
            tester,
            inBrowser: inBrowser,
            people: const [
              (userId: 'ada', name: 'Ada', username: null),
            ],
          );
          await tester.enterText(fieldFinder, 'one');
          final handled = await tester.sendKeyEvent(
            LogicalKeyboardKey.enter,
            physicalKey: physicalKey,
          );
          expect(handled, sends);
          expect(sent, sends ? ['one'] : isEmpty);
          if (sends) return;

          // Nor does it pick whoever is suggested.
          await tester.enterText(fieldFinder, '@A');
          await tester.pumpAndSettle();
          expect(find.byKey(ChatMentionSuggestions.listKey), findsOneWidget);
          await tester.sendKeyEvent(
            LogicalKeyboardKey.enter,
            physicalKey: physicalKey,
          );
          expect(text.text, '@A');
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }

    testWidgets('held sends once, and on nothing typed sends nothing', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(fieldFinder, 'hi');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      text.text = 'next';
      final repeat = await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(sent, ['hi']);
      expect(repeat, isTrue, reason: 'it would start a line otherwise');

      text.text = '  \n ';
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, ['hi']);
    });
  });

  testWidgets('the button sends, and from the keyboard hands focus on', (
    tester,
  ) async {
    await show(tester);
    expect(sendWorks(tester), isFalse);

    await tester.enterText(fieldFinder, 'hi');
    await tester.pump();
    await tabUntilFocusWithin(tester, sendFinder);
    await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);

    expect(sent, ['hi']);
    expect(field.hasPrimaryFocus, isTrue);
  });

  testWidgets('the button waits for a connection, and says so', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, offline: true);
    await tester.enterText(fieldFinder, 'hi');
    await tester.pump();

    expect(sendWorks(tester), isFalse);
    expect(
      tester.getSemantics(sendFinder),
      isSemantics(hint: 'Needs a connection'),
    );
    expect(find.text('Needs a connection'), findsOneWidget);
    await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
    expect(sent, isEmpty);
    expect(text.text, 'hi');
    handle.dispose();
  });

  testWidgets('counts from 3,800 characters, and stops past 4,000', (
    tester,
  ) async {
    await show(tester);
    await tester.enterText(fieldFinder, 'a' * 3799);
    await tester.pump();
    expect(find.byKey(ChatComposer.counterKey), findsNothing);

    await tester.enterText(fieldFinder, 'a' * 3800);
    await tester.pump();
    expect(find.text('3800 of 4000 characters'), findsOneWidget);
    expect(sendWorks(tester), isTrue);

    // Counted as the server does: an emoji is one.
    await tester.enterText(fieldFinder, '🎲' * 4000);
    await tester.pump();
    expect(find.text('4000 of 4000 characters'), findsOneWidget);
    expect(sendWorks(tester), isTrue);

    await tester.enterText(fieldFinder, 'a' * 4001);
    await tester.pump();
    expect(find.textContaining('Too long to send'), findsOneWidget);
    expect(sendWorks(tester), isFalse);
    await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
    expect(sent, isEmpty);
    expect(text.text, hasLength(4001));
  });

  group('when posting is not allowed', () {
    for (final (refusal, until, words) in [
      (
        EventChatRefusedException.muted,
        DateTime(2026, 12, 22, 19),
        'A host has muted you in this chat until 7:00 PM.',
      ),
      (
        EventChatRefusedException.muted,
        null,
        'A host has muted you in this chat.',
      ),
      (
        EventChatRefusedException.readOnly,
        null,
        'This chat is read-only now.',
      ),
      (
        EventChatRefusedException.postNotAllowed,
        null,
        'You can read this chat, but not post in it.',
      ),
      (
        'EVENT_CHAT_NEW_CODE',
        null,
        'You can read this chat, but not post in it.',
      ),
    ]) {
      testWidgets('the field keeps the text and says "$words"', (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester);
        await tester.enterText(fieldFinder, 'half a thought');
        await show(
          tester,
          permission: ChatPermission(
            allowed: false,
            refusal: refusal,
            mutedUntil: until,
          ),
        );

        expect(text.text, 'half a thought');
        expect(tester.widget<TextField>(fieldFinder).readOnly, isTrue);
        expect(find.text(words), findsOneWidget);
        expect(
          tester.getSemantics(find.byType(EditableText)),
          isSemantics(isTextField: true, isReadOnly: true, hint: words),
        );
        expect(sendWorks(tester), isFalse);
        await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
        expect(sent, isEmpty);
        handle.dispose();
      });
    }
  });

  testWidgets('says which date it sends for', (tester) async {
    await show(tester, occurrenceId: 'o1');
    expect(find.text('Sending for Finals'), findsOneWidget);
  });

  testWidgets('shows whom it answers, and Cancel reply takes it back', (
    tester,
  ) async {
    await show(
      tester,
      replyTo: const ChatQuote(
        id: 'm1',
        sequence: 1,
        revision: 1,
        body: '**Bring** snacks',
        author: ChatAuthor(id: 'ada', username: 'ada', displayName: 'Ada'),
      ),
    );
    expect(find.text('Replying to Ada'), findsOneWidget);
    expect(find.text('Bring snacks'), findsOneWidget);

    await tester.tap(find.byTooltip('Cancel reply'));
    expect(cancelled, 1);
  });

  group('an edit', () {
    const edit = (saving: false, deleted: false);
    const line = 'Editing your message';

    testWidgets('is saved with the text still there, trimmed', (tester) async {
      await show(tester, edit: edit);
      expect(find.text(line), findsOneWidget);
      expect(find.byTooltip('Save changes'), findsOneWidget);
      await tester.enterText(fieldFinder, ' hi ');
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);

      expect(sent, ['hi']);
      expect(text.text, ' hi ');
    });

    testWidgets('is not left by the Escape of an input method', (tester) async {
      var composing = true;
      await show(tester, edit: edit, inputMethodComposing: () => composing);
      await tester.enterText(fieldFinder, 'にほん');
      await pressKeyAndPump(tester, LogicalKeyboardKey.escape);
      expect(cancelled, 0);

      composing = false;
      await pressKeyAndPump(tester, LogicalKeyboardKey.escape);
      expect(cancelled, 1);
    });

    testWidgets('is named by the field, for a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, edit: edit);
      expect(tester.getSemantics(fieldFinder), isSemantics(hint: line));
      handle.dispose();
    });

    testWidgets('says nothing of the date a message would be for', (
      tester,
    ) async {
      await show(tester, edit: edit, occurrenceId: 'o1');
      expect(find.byKey(ChatComposer.noteKey), findsNothing);
    });
  });

  test('the controller prints no text', () {
    text.write(
      const ChatDraft(
        'SECRET @',
      ).withMention(at: 7, end: 8, userId: 'ana', name: 'SECRET'),
    );
    expect('$text', isNot(contains('SECRET')));
    expect('$text', contains('ana'));
  });

  group('mentions', () {
    const ada = (userId: 'ada', name: 'Ada', username: 'countess');
    const ana = (userId: 'ana', name: '*Star*', username: 'ana');
    const people = [
      ada,
      (userId: 'bo', name: 'Bo', username: 'bo'),
      ana,
      (userId: 'cy', name: 'Ana Maria', username: 'cy'),
    ];
    final list = find.byKey(ChatMentionSuggestions.listKey);

    List<String> names(WidgetTester tester) => [
      for (final person in people)
        if (find
            .byKey(ChatMentionSuggestions.personKey(person.userId))
            .evaluate()
            .isNotEmpty)
          person.name,
    ];

    Future<void> type(WidgetTester tester, String typed) async {
      await tester.enterText(fieldFinder, typed);
      await tester.pumpAndSettle();
    }

    testWidgets('@ at the start or after a space lists people, by name or '
        'username', (tester) async {
      await show(tester, people: people);
      for (final (typed, listed) in [
        ('@', ['Ada', 'Bo', '*Star*', 'Ana Maria']),
        ('hi @an', ['*Star*', 'Ana Maria']),
        ('hi\n@AN', ['*Star*', 'Ana Maria']),
        ('@ana m', ['Ana Maria']),
        ('@count', ['Ada']),
        ('@tar', ['*Star*']),
        ('@zz', <String>[]),
        ('Dinner @ ', <String>[]),
        ('Dinner @ M', <String>[]),
        ('Dinner @\tM', <String>[]),
        ('x@a', <String>[]),
        ('@a\n', <String>[]),
        ('hi', <String>[]),
      ]) {
        await type(tester, typed);
        expect(names(tester), listed, reason: typed);
      }
    });

    testWidgets('with no list there is no node over the page', (tester) async {
      // On the web such a node takes the taps meant for what is under it.
      final handle = tester.ensureSemantics();
      await show(tester, people: people);
      final page = tester.view.physicalSize / tester.view.devicePixelRatio;

      List<SemanticsNode> covering() {
        final found = <SemanticsNode>[];
        bool visit(SemanticsNode node) {
          if (node.childrenCount == 0 && node.rect.size == page) {
            found.add(node);
          }
          node.visitChildren(visit);
          return true;
        }

        visit(
          tester
              .getSemantics(find.byType(ChatComposer))
              .owner!
              .rootSemanticsNode!,
        );
        return found;
      }

      expect(covering(), isEmpty);
      await type(tester, '@');
      expect(list, findsOneWidget);
      expect(covering(), isEmpty);
      await type(tester, 'hi');
      expect(list, findsNothing);
      expect(covering(), isEmpty);
      handle.dispose();
    });

    testWidgets('after an @ alone, Enter sends', (tester) async {
      await show(tester, people: people);
      await type(tester, 'Dinner @ M');
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, ['Dinner @ M']);
    });

    testWidgets('a ring that stands out marks the one the keys are on', (
      tester,
    ) async {
      for (final theme in [
        BgeTheme.light(),
        BgeTheme.dark(),
        BgeTheme.highContrastLight(),
        BgeTheme.highContrastDark(),
      ]) {
        await show(tester, people: people, theme: theme);
        await type(tester, '@');
        await pressKeyAndPump(tester, LogicalKeyboardKey.arrowDown);

        BoxDecoration? ring(String id) => tester
            .widgetList<DecoratedBox>(
              find.ancestor(
                of: find.byKey(ChatMentionSuggestions.personKey(id)),
                matching: find.byType(DecoratedBox),
              ),
            )
            .where((box) => box.position == DecorationPosition.foreground)
            .map((box) => box.decoration)
            .whereType<BoxDecoration>()
            .where((box) => box.border != null)
            .firstOrNull;
        expect(ring('ada'), isNull);
        final edge = (ring('bo')!.border! as Border).top;
        expect(
          edge.width,
          BgeTokens.of(tester.element(list)).focusOutlineWidth,
        );
        final colors = theme.colorScheme;
        for (final beside in [
          colors.surfaceContainerHigh,
          colors.secondaryContainer,
        ]) {
          expect(
            Wcag.contrastRatio(edge.color, beside),
            greaterThanOrEqualTo(3),
          );
        }
        await type(tester, '');
      }
    });

    testWidgets('Enter picks and sends nothing, then sends', (tester) async {
      await show(tester, people: people);
      await type(tester, 'hi @st');
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, isEmpty);
      expect(text.text, 'hi @*Star* ');
      expect(text.selection.baseOffset, text.text.length);
      expect(list, findsNothing);

      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, [r'hi <@ana\|\*Star\*>']);
      expect(text.draft.mentions, isEmpty);
    });

    testWidgets('Down and Up move, and Tab picks, with focus in the field', (
      tester,
    ) async {
      await show(tester, people: people);
      await type(tester, '@');
      await pressKeyAndPump(tester, LogicalKeyboardKey.arrowDown);
      await pressKeyAndPump(tester, LogicalKeyboardKey.tab);
      expect(text.text, '@Bo ');
      expect(field.hasPrimaryFocus, isTrue);

      await type(tester, '@');
      await pressKeyAndPump(tester, LogicalKeyboardKey.arrowUp);
      await pressKeyAndPump(tester, LogicalKeyboardKey.numpadEnter);
      expect(text.text, '@Ana Maria ');
      expect(sent, isEmpty);
    });

    testWidgets('Escape closes the list before it leaves an edit, until '
        'another @', (tester) async {
      await show(
        tester,
        people: people,
        edit: (saving: false, deleted: false),
      );
      await type(tester, '@a');
      await pressKeyAndPump(tester, LogicalKeyboardKey.escape);
      expect(list, findsNothing);
      expect(cancelled, 0);
      await type(tester, '@ad');
      expect(list, findsNothing);
      await type(tester, '@ad @');
      expect(list, findsOneWidget);

      await pressKeyAndPump(tester, LogicalKeyboardKey.escape);
      await pressKeyAndPump(tester, LogicalKeyboardKey.escape);
      expect(cancelled, 1);
    });

    testWidgets('while an input method composes, the keys are its own', (
      tester,
    ) async {
      var composing = true;
      await show(
        tester,
        people: people,
        inputMethodComposing: () => composing,
      );
      await type(tester, '@a');
      expect(list, findsOneWidget);
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.escape,
        LogicalKeyboardKey.arrowDown,
      ]) {
        await pressKeyAndPump(tester, key);
        expect(text.text, '@a');
        expect(list, findsOneWidget);
      }
      expect(sent, isEmpty);

      composing = false;
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(text.text, '@Ada ');
      expect(sent, isEmpty);
    });

    testWidgets('a press picks, and leaves focus in the field', (tester) async {
      await show(tester, people: people);
      await type(tester, 'hi @ there');
      text.selection = const TextSelection.collapsed(offset: 4);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ChatMentionSuggestions.personKey('ada')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(text.text, 'hi @Ada there');
      expect(field.hasPrimaryFocus, isTrue);
      expect(list, findsNothing);
    });

    testWidgets('a letter taken from a name leaves plain text', (tester) async {
      await show(tester, people: people);
      await type(tester, '@ad');
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      await type(tester, '@Ad ');
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, ['@Ad']);
    });

    testWidgets('the number who match, and each the arrows reach, is said', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester, people: people);
      await type(tester, '@an');
      expect(find.bySemanticsLabel('2 people match'), findsOneWidget);
      await pressKeyAndPump(tester, LogicalKeyboardKey.arrowDown);
      expect(find.bySemanticsLabel('Ana Maria, 2 of 2'), findsOneWidget);
      await pressKeyAndPump(tester, LogicalKeyboardKey.arrowDown);
      expect(find.bySemanticsLabel('*Star*, 1 of 2'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('no list where the field takes no text, or has no focus', (
      tester,
    ) async {
      await show(tester, people: people);
      await type(tester, '@');
      await show(
        tester,
        people: people,
        permission: const ChatPermission(allowed: false),
      );
      expect(list, findsNothing);
      await show(tester, people: people);
      await tester.pumpAndSettle();
      expect(list, findsOneWidget);
      field.unfocus();
      await tester.pumpAndSettle();
      expect(list, findsNothing);
    });

    ChatDraft naming(int people) => [
      for (var i = 0; i < people; i++)
        const ChatDraft(
          '@',
        ).withMention(at: 0, end: 1, userId: 'u$i', name: 'Someone'),
    ].reduce((all, one) => all.followedBy(one));

    testWidgets('the 21st person is refused before sending', (tester) async {
      await show(tester);
      text.write(naming(20));
      await tester.pump();
      expect(sendWorks(tester), isTrue);

      text.write(naming(21));
      await tester.pump();
      expect(sendWorks(tester), isFalse);
      expect(
        find.text('You can mention up to 20 people.'),
        findsOneWidget,
      );

      text.write(ChatDraft([for (var i = 0; i < 21; i++) '<@p$i>'].join(' ')));
      await tester.pump();
      expect(sendWorks(tester), isFalse, reason: 'pasted');
      field.requestFocus();
      await tester.pump();
      await pressKeyAndPump(tester, LogicalKeyboardKey.enter);
      expect(sent, isEmpty);
    });

    testWidgets('the limit is of what is sent, and not of what is shown', (
      tester,
    ) async {
      await show(tester);
      text.write(ChatDraft('a' * 3990).followedBy(naming(1)));
      await tester.pump();
      expect(text.text.length, lessThan(4000));
      expect(sendWorks(tester), isFalse);
      expect(find.textContaining('Too long to send'), findsOneWidget);
    });

    testWidgets('a name that names someone is bold', (tester) async {
      await show(tester);
      text.write(const ChatDraft('hi ').followedBy(naming(1)));
      await tester.pump();
      final bold = <String>[];
      tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable
          .text!
          .visitChildren((span) {
            if (span is TextSpan && span.style?.fontWeight == FontWeight.bold) {
              bold.add(span.text ?? '');
            }
            return true;
          });
      expect(bold, ['@Someone']);
    });

    testWidgets('a long list on a small screen keeps the one picked in view, '
        'and the field', (tester) async {
      useViewSize(tester, const Size(320, 400));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, people: people);
      await type(tester, '@');
      for (var i = 0; i < 3; i++) {
        await pressKeyAndSettle(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Ana Maria').hitTestable(), findsOneWidget);
      expect(fieldFinder.hitTestable(), findsOneWidget);
    });
  });
}
