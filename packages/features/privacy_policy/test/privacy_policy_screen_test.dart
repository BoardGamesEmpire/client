import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_policy/privacy_policy.dart';
import 'package:ui_tokens/ui_tokens.dart';

import 'support/fake_privacy_policy_remote.dart';

/// Pins the privacy policy page (#593): what it shows of a policy, the
/// language switch, and the failure and loading states.
void main() {
  late FakePrivacyPolicyRemote remote;
  late List<Uri> opened;

  setUp(() {
    remote = FakePrivacyPolicyRemote();
    opened = [];
  });

  /// A page as the app builds it: the cubit is provided above the screen, and
  /// the screen is a route that can go Back.
  Widget app({ThemeData? theme}) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: PrivacyPolicyLocalizations.localizationsDelegates,
    supportedLocales: PrivacyPolicyLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BlocProvider(
                create: (_) {
                  final cubit = PrivacyPolicyCubit(
                    remote: remote,
                    endpoint: '/api/privacy-policy',
                    acceptLanguage: () => 'en-US',
                  );
                  unawaited(cubit.load());
                  return cubit;
                },
                child: PrivacyPolicyScreen(
                  serverName: 'Test Server',
                  onOpenLink: opened.add,
                ),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester, {ThemeData? theme}) async {
    await tester.pumpWidget(app(theme: theme));
    await tester.tap(find.text('open'));
    // The page is reading: its spinner never settles, so the route's
    // transition is waited out instead.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> answer(WidgetTester tester, PrivacyPolicy policy) async {
    remote.last.answer.complete(policy);
    await tester.pumpAndSettle();
  }

  /// Chooses [tag] from the open list of languages. The read it starts spins,
  /// so the page is waited on for the list's exit only.
  Future<void> choose(WidgetTester tester, String tag) async {
    await tester.tap(find.text(tag));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> fail(WidgetTester tester) async {
    remote.last.answer.completeError(
      const PrivacyPolicyRemoteTransientException('down'),
    );
    await tester.pumpAndSettle();
  }

  Finder languageButton() => find.byKey(PrivacyPolicyScreen.languageButtonKey);

  testWidgets('shows the server, the UTC date and the policy', (tester) async {
    await open(tester);
    expect(find.byKey(PrivacyPolicyScreen.loadingKey), findsOneWidget);

    await answer(tester, policyFixture());

    expect(find.byKey(PrivacyPolicyScreen.loadingKey), findsNothing);
    expect(remote.last.endpoint, '/api/privacy-policy');
    expect(remote.last.acceptLanguage, 'en-US');
    // The app bar's title, and the line naming the server.
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.text('Privacy policy of Test Server'), findsOneWidget);
    expect(find.text('Last changed November 18, 2026'), findsOneWidget);
    expect(find.text('Our policy', findRichText: true), findsOneWidget);
    expect(
      find.textContaining('We keep your account details', findRichText: true),
      findsOneWidget,
    );
  });

  // The date is the UTC one wherever the device is. A `toLocal()` slip shows
  // the wrong day only where the offset carries the instant over a midnight,
  // so each case below catches it on one side of UTC and neither does on a
  // UTC host: midnight UTC falls on the day before west of UTC, and 23:30 UTC
  // falls on the day after east of it. Run with `TZ=America/Los_Angeles` or
  // `TZ=Pacific/Auckland` to see each fail.
  testWidgets('the date is the UTC one wherever the device is, west of UTC', (
    tester,
  ) async {
    await open(tester);

    // The same instant as a device-local time, which in a zone west of UTC
    // falls on the day before.
    await answer(
      tester,
      policyFixture(updatedAt: DateTime.utc(2026, 11, 18).toLocal()),
    );

    expect(find.text('Last changed November 18, 2026'), findsOneWidget);
  });

  testWidgets('the date is the UTC one wherever the device is, east of UTC', (
    tester,
  ) async {
    await open(tester);

    // Late in the UTC day, which in a zone east of UTC has already become the
    // next one.
    await answer(
      tester,
      policyFixture(updatedAt: DateTime.utc(2026, 11, 18, 23, 30).toLocal()),
    );

    expect(find.text('Last changed November 18, 2026'), findsOneWidget);
  });

  group('loaded as the only page (a web cold load)', () {
    /// The page with nothing under it, as a browser opens it at its address.
    Future<void> openAlone(
      WidgetTester tester, {
      VoidCallback? onLeave,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          localizationsDelegates:
              PrivacyPolicyLocalizations.localizationsDelegates,
          supportedLocales: PrivacyPolicyLocalizations.supportedLocales,
          home: BlocProvider(
            create: (_) {
              final cubit = PrivacyPolicyCubit(
                remote: remote,
                endpoint: '/api/privacy-policy',
                acceptLanguage: () => 'en-US',
              );
              unawaited(cubit.load());
              return cubit;
            },
            child: PrivacyPolicyScreen(
              serverName: 'Test Server',
              onOpenLink: opened.add,
              onLeave: onLeave,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('Back leaves through onLeave', (tester) async {
      var left = 0;
      await openAlone(tester, onLeave: () => left++);

      await tester.tap(find.byType(BackButton));
      await tester.pump();

      expect(left, 1);
    });

    testWidgets('has no Back with nowhere to go', (tester) async {
      await openAlone(tester);

      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('Back on a page with a page under it pops, not onLeave', (
      tester,
    ) async {
      var left = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          localizationsDelegates:
              PrivacyPolicyLocalizations.localizationsDelegates,
          supportedLocales: PrivacyPolicyLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => BlocProvider(
                    create: (_) => PrivacyPolicyCubit(
                      remote: remote,
                      endpoint: '/api/privacy-policy',
                      acceptLanguage: () => 'en-US',
                    ),
                    child: PrivacyPolicyScreen(
                      serverName: 'Test Server',
                      onOpenLink: opened.add,
                      onLeave: () => left++,
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      // The page is reading, and its spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(left, 0);
      expect(find.text('open'), findsOneWidget);
    });
  });

  testWidgets("the text's headings are headings below the page title", (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    await answer(
      tester,
      policyFixture(markdown: '# Our policy\n\n## What we keep\n\nAccounts.'),
    );

    int? level(String label) {
      final data = tester.getSemantics(find.text(label)).getSemanticsData();
      return data.flagsCollection.isHeader ? data.headingLevel : null;
    }

    // The app bar's title is the page's level 1.
    expect(level('Privacy policy'), 1);
    expect(level('Our policy'), 2);
    expect(level('What we keep'), 3);
    expect(level('Accounts.'), isNull);
    handle.dispose();
  });

  testWidgets('hides the language button with one language', (tester) async {
    await open(tester);
    await answer(tester, policyFixture());

    expect(languageButton(), findsNothing);
  });

  testWidgets('shows the language button with two, and switches', (
    tester,
  ) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en']),
    );
    expect(find.text('Language: de'), findsOneWidget);
    expect(remote.reads, hasLength(1));

    await tester.tap(languageButton());
    await tester.pumpAndSettle();
    expect(find.text('Choose a language'), findsOneWidget);
    expect(find.text('de'), findsOneWidget);
    expect(find.text('en'), findsOneWidget);

    await choose(tester, 'en');

    expect(remote.reads, hasLength(2));
    expect(remote.last.lang, 'en');
    // The policy being read stays, with the button saying what it waits for.
    expect(find.byKey(PrivacyPolicyScreen.loadingKey), findsNothing);
    expect(find.text('Our policy', findRichText: true), findsOneWidget);
    expect(find.text('Loading en…'), findsOneWidget);

    await answer(
      tester,
      policyFixture(availableLanguages: ['de', 'en']),
    );
    expect(find.text('Language: en'), findsOneWidget);
    expect(find.text('Loading en…'), findsNothing);
  });

  testWidgets('choosing the language already shown reads nothing', (
    tester,
  ) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en']),
    );

    await tester.tap(languageButton());
    await tester.pumpAndSettle();
    await tester.tap(find.text('de'));
    await tester.pumpAndSettle();

    expect(remote.reads, hasLength(1));
    expect(find.text('Language: de'), findsOneWidget);
  });

  testWidgets('tags are shown as tags, the served one selected', (
    tester,
  ) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(
        language: 'pt-BR',
        availableLanguages: ['de', 'en', 'pt-BR'],
      ),
    );

    await tester.tap(languageButton());
    await tester.pumpAndSettle();

    expect(find.text('pt-BR'), findsOneWidget);
    final selected = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('pt-BR').last,
        matching: find.byType(ListTile),
      ),
    );
    expect(selected.selected, isTrue);
    final other = tester.widget<ListTile>(
      find.ancestor(of: find.text('de'), matching: find.byType(ListTile)),
    );
    expect(other.selected, isFalse);
  });

  testWidgets('shows the served language when the asked one is unavailable', (
    tester,
  ) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en', 'fr']),
    );

    await tester.tap(languageButton());
    await tester.pumpAndSettle();
    await choose(tester, 'fr');
    expect(remote.last.lang, 'fr');

    // The server has no French text on hand after all, and serves English.
    await answer(
      tester,
      policyFixture(availableLanguages: ['de', 'en', 'fr']),
    );

    expect(find.text('Language: en'), findsOneWidget);
    await tester.tap(languageButton());
    await tester.pumpAndSettle();
    final selected = tester.widget<ListTile>(
      find.ancestor(of: find.text('en').last, matching: find.byType(ListTile)),
    );
    expect(selected.selected, isTrue);
    final asked = tester.widget<ListTile>(
      find.ancestor(of: find.text('fr'), matching: find.byType(ListTile)),
    );
    expect(asked.selected, isFalse);
  });

  testWidgets('a tag the server cannot be asked for is not offered', (
    tester,
  ) async {
    final tooLong = 'x' * (PrivacyPolicyRemoteDataSource.langMaxLength + 1);
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en', tooLong]),
    );

    await tester.tap(languageButton());
    await tester.pumpAndSettle();

    expect(find.text('en'), findsOneWidget);
    expect(find.text(tooLong), findsNothing);
  });

  testWidgets('a policy whose only other tag is unaskable has no switcher', (
    tester,
  ) async {
    final tooLong = 'x' * (PrivacyPolicyRemoteDataSource.langMaxLength + 1);
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', tooLong]),
    );

    expect(languageButton(), findsNothing);
  });

  testWidgets('a failed read shows Try again, and it retries', (tester) async {
    await open(tester);
    await fail(tester);

    expect(find.byKey(PrivacyPolicyScreen.errorKey), findsOneWidget);
    expect(find.text("Couldn't load the privacy policy."), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(remote.reads, hasLength(2));
    // The failure stays, its button inert and saying so, until the answer.
    expect(find.byKey(PrivacyPolicyScreen.loadingKey), findsNothing);
    expect(find.byKey(PrivacyPolicyScreen.errorKey), findsOneWidget);
    expect(find.text('Trying again…'), findsWidgets);

    await answer(tester, policyFixture());
    expect(find.byKey(PrivacyPolicyScreen.errorKey), findsNothing);
    expect(find.text('Our policy', findRichText: true), findsOneWidget);
  });

  testWidgets('a retry keeps the language the reader picked', (tester) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en']),
    );
    await tester.tap(languageButton());
    await tester.pumpAndSettle();
    await choose(tester, 'en');
    await fail(tester);

    await tester.tap(find.text('Try again'));
    await tester.pump();

    expect(remote.reads.map((r) => r.lang), [null, 'en', 'en']);
  });

  /// Whether primary focus is on, or inside, what [finder] finds.
  bool focusIsIn(Finder finder) {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        find
            .descendant(
              of: finder,
              matching: find.byElementPredicate((e) => e == context),
            )
            .evaluate()
            .isNotEmpty;
  }

  Finder retryButton() => find.descendant(
    of: find.byKey(PrivacyPolicyScreen.errorKey),
    matching: find.byType(FilledButton),
  );

  testWidgets('a retry keeps its button, and focus on it, while it runs', (
    tester,
  ) async {
    await open(tester);
    await fail(tester);
    expect(focusIsIn(retryButton()), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(remote.reads, hasLength(2));
    expect(retryButton(), findsOneWidget);
    expect(focusIsIn(retryButton()), isTrue);

    // A press while it runs asks nothing more.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(remote.reads, hasLength(2));

    // And a failure again leaves it where it was.
    await fail(tester);
    expect(find.text('Try again'), findsOneWidget);
    expect(focusIsIn(retryButton()), isTrue);
  });

  testWidgets('a retry that is answered parks focus on the page', (
    tester,
  ) async {
    await open(tester);
    await fail(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    await answer(tester, policyFixture());

    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      PrivacyPolicyScreen.pageFocusLabel,
    );
  });

  testWidgets('a retry is named for a screen reader while it runs', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    await fail(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(
      tester.getSemantics(retryButton()),
      matchesSemantics(
        label: 'Trying again…',
        isButton: true,
        hasEnabledState: true,
        isFocusable: true,
        isFocused: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  /// Tabs to the language button and opens the list from it, as a keyboard
  /// reader does.
  Future<void> openLanguageListByKeyboard(WidgetTester tester) async {
    for (var i = 0; i < 4 && !focusIsIn(languageButton()); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focusIsIn(languageButton()), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Choose a language'), findsOneWidget);
  }

  testWidgets('a language switch keeps its button, and focus on it, while it '
      'reads', (tester) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en']),
    );
    await openLanguageListByKeyboard(tester);
    await choose(tester, 'en');

    expect(languageButton(), findsOneWidget);
    expect(focusIsIn(languageButton()), isTrue);

    // Pressed again, it does nothing.
    await tester.tap(languageButton());
    await tester.pump();
    expect(find.text('Choose a language'), findsNothing);
    expect(remote.reads, hasLength(2));

    await answer(
      tester,
      policyFixture(availableLanguages: ['de', 'en']),
    );
    expect(focusIsIn(languageButton()), isTrue);
  });

  testWidgets('a switch that fails leaves focus on Try again, which retries '
      'that language', (tester) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(language: 'de', availableLanguages: ['de', 'en']),
    );
    await openLanguageListByKeyboard(tester);
    await choose(tester, 'en');
    expect(focusIsIn(languageButton()), isTrue);

    await fail(tester);

    expect(find.byKey(PrivacyPolicyScreen.errorKey), findsOneWidget);
    expect(focusIsIn(retryButton()), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(remote.reads.map((r) => r.lang), [null, 'en', 'en']);
  });

  testWidgets('focus on the app bar is left where the reader put it', (
    tester,
  ) async {
    await open(tester);
    await fail(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(focusIsIn(find.byType(BackButton)), isTrue);

    // A retry started some other way, and answered.
    final cubit = tester
        .element(find.byType(PrivacyPolicyScreen))
        .read<PrivacyPolicyCubit>();
    unawaited(cubit.retry());
    await tester.pump();
    await answer(tester, policyFixture());

    expect(focusIsIn(find.byType(BackButton)), isTrue);
  });

  testWidgets('a link opens outside the app', (tester) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(
        markdown: 'Read [our terms](https://example.test/terms) too.',
      ),
    );

    final link = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText().contains('our terms'),
    );
    TextSpan? find0(InlineSpan span) {
      if (span is! TextSpan) return null;
      if (span.recognizer is TapGestureRecognizer &&
          (span.text ?? '').contains('our terms')) {
        return span;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        final found = find0(child);
        if (found != null) return found;
      }
      return null;
    }

    final span = find0(tester.widget<RichText>(link.first).text);
    expect(span, isNotNull);
    (span!.recognizer! as TapGestureRecognizer).onTap!();

    expect(opened, [Uri.parse('https://example.test/terms')]);
  });

  testWidgets('an image is never fetched, and shows as its description', (
    tester,
  ) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(markdown: '![Our logo](https://example.test/logo.png)'),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.text('Image: Our logo'), findsOneWidget);
  });

  testWidgets('an image in a heading is never fetched either', (tester) async {
    await open(tester);
    await answer(
      tester,
      policyFixture(markdown: '# ![Our logo](https://example.test/logo.png)'),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.text('Image: Our logo', findRichText: true), findsOneWidget);
  });

  testWidgets("the text is in its own language's direction and voice, the "
      "page around it in the app's", (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    await answer(tester, policyFixture(availableLanguages: ['ar', 'en']));

    TextDirection direction(Finder finder) =>
        Directionality.of(tester.element(finder));
    Locale? voice(String text) => tester
        .getSemantics(find.textContaining(text, findRichText: true))
        .getSemanticsData()
        .locale;
    final policyText = find.byKey(PrivacyPolicyScreen.textKey);

    expect(direction(policyText), TextDirection.ltr);
    expect(voice('Our policy'), const Locale('en'));

    await tester.tap(languageButton());
    await tester.pumpAndSettle();
    await choose(tester, 'ar');
    await answer(
      tester,
      policyFixture(
        language: 'ar',
        markdown: '# سياستنا\n\n- حسابك',
        availableLanguages: ['ar', 'en'],
      ),
    );

    expect(direction(policyText), TextDirection.rtl);
    expect(voice('سياستنا'), const Locale('ar'));
    // The page around the text stays in the app's language.
    expect(direction(languageButton()), TextDirection.ltr);
    expect(voice('Test Server'), isNot(const Locale('ar')));
    handle.dispose();
  });

  testWidgets('a policy in a tag that is no language keeps the app direction', (
    tester,
  ) async {
    await open(tester);
    await answer(tester, policyFixture(language: '*'));

    expect(
      Directionality.of(
        tester.element(find.byKey(PrivacyPolicyScreen.textKey)),
      ),
      TextDirection.ltr,
    );
    expect(find.text('Our policy', findRichText: true), findsOneWidget);
  });

  testWidgets('the loading state is named for a screen reader', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await open(tester);

    expect(
      tester.getSemantics(find.byKey(PrivacyPolicyScreen.loadingKey)),
      matchesSemantics(
        label: 'Loading the privacy policy',
        isLiveRegion: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('the switcher is reachable by Tab at 2.0 text scale', (
    tester,
  ) async {
    useViewSize(tester, const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    await answer(
      tester,
      policyFixture(
        language: 'pt-BR',
        availableLanguages: ['de', 'en', 'fr', 'pt-BR', 'zh-Hant'],
        markdown: List.generate(
          40,
          (i) => 'Paragraph $i of a long policy that keeps a lot of detail.',
        ).join('\n\n'),
      ),
    );

    // Back is the first stop; the switcher is the next.
    var reached = false;
    for (var i = 0; i < 4 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final context = FocusManager.instance.primaryFocus?.context;
      reached =
          context != null &&
          find
              .descendant(
                of: languageButton(),
                matching: find.byElementPredicate((e) => e == context),
              )
              .evaluate()
              .isNotEmpty;
    }
    expect(reached, isTrue);
    expect(tester.takeException(), isNull);
  });

  group('accessibility audit', () {
    Future<void> Function(WidgetTester, ThemeData) pumpAs(
      PrivacyPolicy? policy, {
      bool fails = false,
    }) => (tester, theme) async {
      await open(tester, theme: theme);
      if (policy != null) {
        remote.last.answer.complete(policy);
      } else if (fails) {
        remote.last.answer.completeError(
          const PrivacyPolicyRemoteTransientException('down'),
        );
      } else {
        return;
      }
      await tester.pumpAndSettle();
    };

    auditScreen(
      'PrivacyPolicyScreen loaded, with a switcher',
      pump: pumpAs(
        policyFixture(
          language: 'pt-BR',
          availableLanguages: ['de', 'en', 'fr', 'pt-BR', 'zh-Hant'],
          markdown:
              '# Privacy policy\n\nWe keep your account details. See '
              '[the terms](https://example.test/terms).\n\n'
              '## What we keep\n\n- Your email\n- Your name\n\n'
              '${List.generate(12, (i) => 'Paragraph $i.').join('\n\n')}',
        ),
      ),
      arrange: (tester) async {
        expect(languageButton(), findsOneWidget);
      },
    );

    auditScreen(
      'PrivacyPolicyScreen failed',
      pump: pumpAs(null, fails: true),
      arrange: (tester) async {
        expect(find.byKey(PrivacyPolicyScreen.errorKey), findsOneWidget);
      },
    );

    auditScreen(
      'PrivacyPolicyScreen failed, retrying',
      pump: (tester, theme) async {
        await open(tester, theme: theme);
        remote.last.answer.completeError(
          const PrivacyPolicyRemoteTransientException('down'),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Try again'));
        await tester.tap(find.text('Try again'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      },
      settle: false,
      arrange: (tester) async {
        expect(find.text('Trying again…'), findsWidgets);
      },
    );

    auditScreen(
      'PrivacyPolicyScreen loaded, switching language',
      pump: (tester, theme) async {
        await open(tester, theme: theme);
        remote.last.answer.complete(
          policyFixture(language: 'de', availableLanguages: ['de', 'en']),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(languageButton());
        await tester.tap(languageButton());
        await tester.pumpAndSettle();
        await choose(tester, 'en');
      },
      settle: false,
      arrange: (tester) async {
        expect(find.text('Loading en…'), findsOneWidget);
      },
    );

    auditScreen(
      'PrivacyPolicyScreen loading',
      pump: pumpAs(null),
      settle: false,
    );
  });
}
