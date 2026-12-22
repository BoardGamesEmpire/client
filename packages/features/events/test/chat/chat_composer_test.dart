import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_composer.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_topic.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/chat_harness.dart';

void main() {
  late TextEditingController text;
  late FocusNode field;
  late List<String> sent;
  late int cancelled;

  setUp(() {
    text = TextEditingController();
    field = FocusNode();
    sent = [];
    cancelled = 0;
  });
  tearDown(() {
    text.dispose();
    field.dispose();
  });

  Future<void> show(
    WidgetTester tester, {
    ChatPermission permission = const ChatPermission(allowed: true),
    ComposerEdit? edit,
    ChatQuote? replyTo,
    String? occurrenceId,
    bool offline = false,
    bool Function()? inputMethodComposing,
    bool inBrowser = false,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: BgeTheme.light(),
      locale: const Locale('en', 'US'),
      localizationsDelegates: EventsLocalizations.localizationsDelegates,
      supportedLocales: EventsLocalizations.supportedLocales,
      home: BgeConnectivityScope(
        offline: offline,
        noticeShowing: offline,
        onlineOnlyReason: 'Needs a connection',
        child: Scaffold(
          body: ChatComposer(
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
            onSend: sent.add,
            onCancelReply: () => cancelled++,
            onCancelEdit: () => cancelled++,
            inputMethodComposing: inputMethodComposing,
            inBrowser: inBrowser,
          ),
        ),
      ),
    ),
  );

  final fieldFinder = find.byKey(ChatComposer.fieldKey);
  final sendFinder = find.byKey(ChatComposer.sendKey);

  bool sendWorks(WidgetTester tester) =>
      tester.widget<IconButton>(sendFinder).onPressed != null;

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
          await show(tester, inBrowser: inBrowser);
          await tester.enterText(fieldFinder, 'one');
          final handled = await tester.sendKeyEvent(
            LogicalKeyboardKey.enter,
            physicalKey: physicalKey,
          );
          expect(handled, sends);
          expect(sent, sends ? ['one'] : isEmpty);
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
}
