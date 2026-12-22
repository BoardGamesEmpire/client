import 'package:bge_test_support/widgets.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/create/event_chat_rules.dart';
import 'package:events/src/create/event_create_controls.dart';
import 'package:events/src/create/event_rules_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _matched = 'Changed to match who can read';
const _staffNote = 'Hosts, co-hosts and moderators can always read and post.';

/// Pins an event's chat settings in the rules (#1179): what the create form
/// sends for them, how the two levels follow each other, and the section
/// that edits them.
void main() {
  FormControl<bool> enabledOf(FormGroup form) =>
      form.control(EventCreateControls.chatEnabled) as FormControl<bool>;
  FormControl<EventChatAccess> readOf(FormGroup form) =>
      form.control(EventCreateControls.chatRead)
          as FormControl<EventChatAccess>;
  FormControl<EventChatAccess> postOf(FormGroup form) =>
      form.control(EventCreateControls.chatPost)
          as FormControl<EventChatAccess>;
  FormControl<bool> spectatorsOf(FormGroup form) =>
      form.control(EventCreateControls.chatSpectators) as FormControl<bool>;

  group('what a create sends', () {
    test('an untouched create sends no chat settings', () {
      final form = buildEventCreateForm();

      expect(policyOf(form), isNull);

      // Nor beside another rule that is sent.
      form.control(EventCreateControls.memberInvites).value = false;
      expect(policyOf(form), const EventPolicyDraft(allowMemberInvites: false));
    });

    test('turning the chat off sends that alone', () {
      final form = buildEventCreateForm();
      enabledOf(form).value = false;

      expect(policyOf(form), const EventPolicyDraft(chatEnabled: false));
    });

    test('letting spectators post sends that alone', () {
      final form = buildEventCreateForm();
      spectatorsOf(form).value = true;

      expect(
        policyOf(form),
        const EventPolicyDraft(chatSpectatorsMayPost: true),
      );
    });

    test('a changed level sends both levels', () {
      final form = buildEventCreateForm();
      postOf(form).value = EventChatAccess.attending;

      // Who reads is at its default, and goes with it.
      expect(
        policyOf(form),
        const EventPolicyDraft(
          chatReadAccess: EventChatAccess.allAttendees,
          chatPostAccess: EventChatAccess.attending,
        ),
      );

      final narrowed = buildEventCreateForm();
      readOf(narrowed).value = EventChatAccess.responded;
      expect(
        policyOf(narrowed),
        const EventPolicyDraft(
          chatReadAccess: EventChatAccess.responded,
          chatPostAccess: EventChatAccess.responded,
        ),
      );
    });

    test('a chat turned off keeps the settings behind it', () {
      final form = buildEventCreateForm();
      readOf(form).value = EventChatAccess.attending;
      spectatorsOf(form).value = true;
      enabledOf(form).value = false;

      expect(
        policyOf(form),
        const EventPolicyDraft(
          chatEnabled: false,
          chatReadAccess: EventChatAccess.attending,
          chatPostAccess: EventChatAccess.attending,
          chatSpectatorsMayPost: true,
        ),
      );
    });

    test('widening who reads again leaves who posts where it was', () {
      final form = buildEventCreateForm();
      readOf(form).value = EventChatAccess.attending;
      readOf(form).value = EventChatAccess.allAttendees;

      expect(postOf(form).value, EventChatAccess.attending);
    });
  });

  group('the section', () {
    late FormGroup form;

    setUp(() => form = buildEventCreateForm());

    Widget host({
      bool readOnly = false,
      TextScaler textScaler = TextScaler.noScaling,
      ThemeData? theme,
    }) => MaterialApp(
      theme: theme ?? BgeTheme.light(),
      localizationsDelegates: EventsLocalizations.localizationsDelegates,
      supportedLocales: EventsLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: BgePage(
        child: ReactiveForm(
          formGroup: form,
          child: EventRulesSection(readOnly: readOnly),
        ),
      ),
    );

    Future<void> reveal(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    Future<void> open(
      WidgetTester tester, {
      bool readOnly = false,
      TextScaler textScaler = TextScaler.noScaling,
    }) async {
      await tester.pumpWidget(
        host(readOnly: readOnly, textScaler: textScaler),
      );
      final title = find.text('Advanced: rules');
      await reveal(tester, title);
      await tester.tap(title);
      await tester.pumpAndSettle();
    }

    /// Opens the menu [field] and picks [option] from it.
    Future<void> choose(WidgetTester tester, Key field, String option) async {
      await reveal(tester, find.byKey(field));
      await tester.tap(find.byKey(field));
      await tester.pumpAndSettle();
      // The menu's item: a field below may show the same words.
      await tester.tap(find.widgetWithText(MenuItemButton, option));
      await tester.pumpAndSettle();
    }

    Future<void> toggle(WidgetTester tester, Key field) async {
      await reveal(tester, find.byKey(field));
      await tester.tap(find.byKey(field));
      await tester.pumpAndSettle();
    }

    List<EventChatAccess> offered(WidgetTester tester, Key field) => tester
        .widget<BgeDropdownField<EventChatAccess>>(
          find.descendant(
            of: find.byKey(field),
            matching: find.byType(BgeDropdownField<EventChatAccess>),
            matchRoot: true,
          ),
        )
        .items
        .map((item) => item.value)
        .toList();

    Finder labelled(Key field, String label) =>
        find.descendant(of: find.byKey(field), matching: find.text(label));

    testWidgets('shows the chat settings under their own heading, each level '
        'named', (tester) async {
      await open(tester);

      expect(
        find.widgetWithText(BgeHeading, 'Event chat'),
        findsOneWidget,
      );
      expect(
        labelled(
          EventChatRules.enabledKey,
          'People can chat about this event',
        ),
        findsOneWidget,
      );
      expect(
        labelled(EventChatRules.readKey, 'Who can read'),
        findsOneWidget,
      );
      expect(labelled(EventChatRules.postKey, 'Who can post'), findsOneWidget);
      expect(
        labelled(EventChatRules.spectatorsKey, 'Spectators can post'),
        findsOneWidget,
      );
      expect(find.text(_staffNote), findsOneWidget);
      expect(find.text(_matched), findsNothing);

      final items = tester
          .widget<BgeDropdownField<EventChatAccess>>(
            find.byType(BgeDropdownField<EventChatAccess>).first,
          )
          .items;
      expect(items.map((item) => item.label), [
        'Everyone on the list',
        'Anyone who has answered',
        'Going or maybe',
        'Going only',
      ]);
    });

    testWidgets('narrowing who reads narrows who posts, and says so', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester);

      await choose(tester, EventChatRules.readKey, 'Going only');

      expect(postOf(form).value, EventChatAccess.attending);
      expect(labelled(EventChatRules.postKey, 'Going only'), findsOneWidget);
      expect(find.text(_matched), findsOneWidget);
      // The pick was on the other menu, so a screen reader is told.
      expect(
        tester.getSemantics(find.text(_matched)),
        isSemantics(label: _matched, isLiveRegion: true),
      );
      semantics.dispose();
    });

    testWidgets('the note goes once who posts is picked, or who reads no '
        'longer narrows it', (tester) async {
      await open(tester);

      await choose(tester, EventChatRules.readKey, 'Going or maybe');
      expect(find.text(_matched), findsOneWidget);
      await choose(tester, EventChatRules.postKey, 'Going only');
      expect(find.text(_matched), findsNothing);

      await choose(tester, EventChatRules.readKey, 'Going only');
      // Who posts was already there.
      expect(find.text(_matched), findsNothing);

      postOf(form).value = EventChatAccess.allAttendees;
      await tester.pumpAndSettle();
      readOf(form).value = EventChatAccess.responded;
      await tester.pumpAndSettle();
      expect(find.text(_matched), findsOneWidget);
      await choose(tester, EventChatRules.readKey, 'Everyone on the list');
      expect(find.text(_matched), findsNothing);
    });

    testWidgets('a refused level is not also said to have been matched', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, EventChatRules.readKey, 'Going or maybe');
      expect(find.text(_matched), findsOneWidget);

      postOf(form).setErrors({
        EventCreateErrors.chatPostWider: true,
      }, markAsDirty: false);
      await tester.pumpAndSettle();
      expect(find.text(_matched), findsNothing);

      postOf(form).removeError(EventCreateErrors.chatPostWider);
      await tester.pumpAndSettle();
      expect(find.text(_matched), findsOneWidget);
    });

    testWidgets('an error on a level the chat being off hides leaves the '
        'rules closed', (tester) async {
      await open(tester);
      await toggle(tester, EventChatRules.enabledKey);
      for (final level in [readOf(form), postOf(form)]) {
        level.setErrors({EventCreateErrors.chatPostWider: true});
      }
      await tester.pumpAndSettle();

      final title = find.text('Advanced: rules');
      await reveal(tester, title);
      await tester.tap(title);
      await tester.pumpAndSettle();

      expect(find.byKey(EventChatRules.enabledKey), findsNothing);
    });

    testWidgets('who posts offers no level wider than who reads', (
      tester,
    ) async {
      await open(tester);
      expect(offered(tester, EventChatRules.postKey), [
        EventChatAccess.allAttendees,
        EventChatAccess.responded,
        EventChatAccess.maybeOrAttending,
        EventChatAccess.attending,
      ]);

      await choose(tester, EventChatRules.readKey, 'Going or maybe');

      expect(offered(tester, EventChatRules.postKey), [
        EventChatAccess.maybeOrAttending,
        EventChatAccess.attending,
      ]);
      expect(offered(tester, EventChatRules.readKey), hasLength(4));
    });

    testWidgets('turning the chat off hides its other settings, and keeps '
        'their values', (tester) async {
      await open(tester);
      await choose(tester, EventChatRules.readKey, 'Anyone who has answered');
      await toggle(tester, EventChatRules.spectatorsKey);

      await toggle(tester, EventChatRules.enabledKey);

      expect(enabledOf(form).value, isFalse);
      for (final key in [
        EventChatRules.readKey,
        EventChatRules.postKey,
        EventChatRules.spectatorsKey,
      ]) {
        expect(find.byKey(key), findsNothing, reason: '$key');
      }
      expect(find.text(_staffNote), findsNothing);

      await toggle(tester, EventChatRules.enabledKey);

      expect(readOf(form).value, EventChatAccess.responded);
      expect(spectatorsOf(form).value, isTrue);
      expect(
        labelled(EventChatRules.readKey, 'Anyone who has answered'),
        findsOneWidget,
      );
    });

    testWidgets('a read-only section changes no chat setting', (tester) async {
      await open(tester, readOnly: true);

      await reveal(tester, find.byKey(EventChatRules.enabledKey));
      await tester.tap(
        find.byKey(EventChatRules.enabledKey),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(enabledOf(form).value, isTrue);

      for (final key in [EventChatRules.readKey, EventChatRules.postKey]) {
        await reveal(tester, find.byKey(key));
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
      }
      expect(find.text('Going only'), findsNothing);
      for (final field in tester.widgetList<BgeDropdownField<EventChatAccess>>(
        find.byType(BgeDropdownField<EventChatAccess>),
      )) {
        expect(field.readOnly, isTrue);
      }
      expect(readOf(form).enabled, isTrue);
    });

    testWidgets('the chat settings fit at 320dp wide at 2.0 text scale', (
      tester,
    ) async {
      useViewSize(tester, const Size(320, 568));
      await open(
        tester,
        textScaler: const TextScaler.linear(BgeTextScale.maxScaleFactor),
      );
      expect(tester.takeException(), isNull);

      await choose(tester, EventChatRules.readKey, 'Anyone who has answered');
      expect(tester.takeException(), isNull);
      expect(find.text(_matched), findsOneWidget);

      // A menu's choice and each note wrap whole.
      for (final finder in [
        labelled(EventChatRules.readKey, 'Anyone who has answered'),
        labelled(EventChatRules.postKey, 'Anyone who has answered'),
        find.text(_staffNote),
        find.text(_matched),
      ]) {
        await reveal(tester, finder);
        final text = tester.renderObject<RenderParagraph>(finder);
        expect(
          text.size.height,
          greaterThanOrEqualTo(text.getMaxIntrinsicHeight(text.size.width)),
          reason: '$finder',
        );
        expect(text.didExceedMaxLines, isFalse, reason: '$finder');
      }
    });
  });
}
