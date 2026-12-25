import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

import '../support/catalog_app.dart';

const _openKey = Key('open');

/// The pop-up that sets what a home shelf shows (#1480).
void main() {
  /// What each form opened has answered: the settings saved, or null.
  late List<HomeShelfSettings?> answers;

  setUp(() => answers = []);

  final save = find.byKey(ShelfFormKeys.submit);
  final count = find.byKey(ShelfFormKeys.count);

  Widget host(HomeShelfSettings settings, {ThemeData? theme}) => catalogApp(
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: _openKey,
          onPressed: () => unawaited(
            showShelfForm(context, settings: settings).then(answers.add),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
    theme: theme,
  );

  Future<void> open(
    WidgetTester tester, {
    HomeShelfSettings settings = const HomeShelfSettings(),
  }) async {
    await tester.pumpWidget(host(settings));
    await tester.tap(find.byKey(_openKey));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String label) async {
    await tester.ensureVisible(count);
    await tester.tap(count);
    await tester.pumpAndSettle();
    final choice = find.descendant(
      of: find.byType(MenuItemButton),
      matching: find.text(label),
    );
    await tester.ensureVisible(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
  }

  testWidgets('opens on the count given, named by its heading', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, settings: const HomeShelfSettings(count: 15));

    expect(
      routeNameNode(tester, 'Shelf settings').flagsCollection.scopesRoute,
      isTrue,
    );
    expect(headingNode(tester, 'Shelf settings', level: 1), isNotNull);
    expect(find.text('Games to show'), findsOneWidget);
    expect(
      find.descendant(of: count, matching: find.text('15 games')),
      findsOneWidget,
    );
    handle.dispose();
  }, variant: TargetPlatformVariant.all());

  testWidgets('offers 5, 10, 15 and 20', (tester) async {
    await open(tester);
    await tester.tap(count);
    await tester.pumpAndSettle();

    expect(
      [
        for (final item in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(MenuItemButton),
            matching: find.byType(Text),
          ),
        ))
          item.data,
      ],
      ['5 games', '10 games', '15 games', '20 games'],
    );
  });

  testWidgets('Save closes it and gives the count chosen', (tester) async {
    await open(tester);

    await pick(tester, '20 games');
    expect(answers, isEmpty);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(answers, [const HomeShelfSettings(count: 20)]);
    expect(save, findsNothing);
  });

  testWidgets('Save with nothing changed gives the settings as they were', (
    tester,
  ) async {
    await open(tester, settings: const HomeShelfSettings(count: 5));

    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(answers, [const HomeShelfSettings(count: 5)]);
  });

  testWidgets('dismissed, it gives nothing, whatever was chosen', (
    tester,
  ) async {
    await open(tester);
    await pick(tester, '20 games');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(answers, [null]);
    expect(save, findsNothing);
  });

  testWidgets('a second press of Save, while it closes, does nothing', (
    tester,
  ) async {
    await open(tester);
    final button = tester.widget<BgeSubmitButton>(save);

    button.onPressed!();
    await tester.pump();
    button.onPressed!();
    await tester.pumpAndSettle();

    expect(answers, [const HomeShelfSettings()]);
    expect(find.byKey(_openKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('at 320dp and 2.0 text nothing overflows, and Save can be '
      'reached with the keyboard up', (tester) async {
    useViewSize(tester, const Size(320, 480));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    expect(tester.takeException(), isNull);

    const keyboard = 260.0;
    tester.view.viewInsets = FakeViewPadding(
      bottom: keyboard * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.getRect(save).bottom, lessThanOrEqualTo(480 - keyboard));
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(answers, [const HomeShelfSettings()]);
  });

  group("an added shelf's form (#1481)", () {
    final shows = find.byKey(ShelfFormKeys.source);
    final players = find.byKey(ShelfFormKeys.players);
    final time = find.byKey(ShelfFormKeys.maxMinutes);
    final title = find.byKey(ShelfFormKeys.title);

    const all = {...HomeShelfSource.values};
    const random = HomeShelfSettings(source: HomeShelfSource.collectionRandom);

    Widget addedHost(
      HomeShelfSettings settings, {
      Set<HomeShelfSource> sources = all,
      bool adding = false,
      ThemeData? theme,
    }) => catalogApp(
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: _openKey,
            onPressed: () => unawaited(
              showShelfForm(
                context,
                settings: settings,
                sources: sources,
                adding: adding,
              ).then(answers.add),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
      theme: theme,
    );

    Future<void> openForm(
      WidgetTester tester, {
      HomeShelfSettings settings = random,
      Set<HomeShelfSource> sources = all,
      bool adding = false,
    }) async {
      await tester.pumpWidget(
        addedHost(settings, sources: sources, adding: adding),
      );
      await tester.tap(find.byKey(_openKey));
      await tester.pumpAndSettle();
    }

    Future<void> choose(
      WidgetTester tester,
      Finder field,
      String label,
    ) async {
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      final choice = find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.text(label),
      );
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
    }

    Future<List<String>> choices(WidgetTester tester, Finder field) async {
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      final offered = [
        for (final item in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(MenuItemButton),
            matching: find.byType(Text),
          ),
        ))
          item.data!,
      ];
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      return offered;
    }

    Future<void> submit(WidgetTester tester) async {
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
    }

    void shown(Finder field, String text) => expect(
      find.descendant(of: field, matching: find.text(text)),
      findsOneWidget,
    );

    for (final (adding, heading, button) in [
      (true, 'Add a shelf', 'Add'),
      (false, 'Shelf settings', 'Save'),
    ]) {
      testWidgets('is "$heading" with "$button" when adding is $adding', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await openForm(tester, adding: adding);

        expect(
          routeNameNode(tester, heading).flagsCollection.scopesRoute,
          isTrue,
        );
        expect(headingNode(tester, heading, level: 1), isNotNull);
        shown(save, button);
        handle.dispose();
      });
    }

    testWidgets('offers the sources given and the one already set', (
      tester,
    ) async {
      await openForm(
        tester,
        settings: const HomeShelfSettings(
          source: HomeShelfSource.collectionTopRated,
        ),
        sources: const {
          HomeShelfSource.householdsRandom,
          HomeShelfSource.serverRandom,
        },
      );

      shown(shows, 'My top rated');
      expect(await choices(tester, shows), [
        'Random games',
        'Random from my households',
        'My top rated',
      ]);
    });

    testWidgets('with one source to choose, Shows is read-only', (
      tester,
    ) async {
      await openForm(
        tester,
        settings: const HomeShelfSettings(),
        sources: const {HomeShelfSource.serverRandom},
        adding: true,
      );
      BgeDropdownField<HomeShelfSource> field() => tester.widget(shows);

      expect(field().readOnly, isTrue);
      shown(shows, 'Random games');
      await tester.tap(shows);
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNothing);

      await submit(tester);
      expect(answers, [
        const HomeShelfSettings(source: HomeShelfSource.serverRandom),
      ]);
    });

    testWidgets('one offered beside another already set is a choice', (
      tester,
    ) async {
      await openForm(tester, sources: const {HomeShelfSource.serverRandom});

      expect(
        tester.widget<BgeDropdownField<HomeShelfSource>>(shows).readOnly,
        isFalse,
      );
    });

    testWidgets('adding with nothing set starts on the first source '
        'offered', (tester) async {
      await openForm(
        tester,
        settings: const HomeShelfSettings(),
        sources: const {
          HomeShelfSource.collectionUnrated,
          HomeShelfSource.householdsRandom,
        },
        adding: true,
      );

      shown(shows, 'Random from my households');
      await submit(tester);

      expect(answers, [
        const HomeShelfSettings(source: HomeShelfSource.householdsRandom),
      ]);
    });

    testWidgets('asks for players and time only for a random draw from the '
        'collection', (tester) async {
      await openForm(tester);
      expect(players, findsOneWidget);
      expect(time, findsOneWidget);

      for (final other in [
        'Random games',
        'Random from my households',
        'Recently added to my collection',
        'Owned but not rated',
        'My top rated',
      ]) {
        await choose(tester, shows, other);

        expect(players, findsNothing, reason: other);
        expect(time, findsNothing, reason: other);
      }

      await choose(tester, shows, 'Random from my collection');
      expect(players, findsOneWidget);
      expect(time, findsOneWidget);
    });

    testWidgets('offers any or 1 to 10 players, and any or up to the usual '
        'times', (tester) async {
      await openForm(tester);

      shown(players, 'Any');
      shown(time, 'Any');
      expect(await choices(tester, players), [
        'Any',
        '1 player',
        for (var n = 2; n <= 10; n++) '$n players',
      ]);
      expect(await choices(tester, time), [
        'Any',
        for (final minutes in [30, 60, 90, 120, 180, 240])
          'Up to $minutes minutes',
      ]);
    });

    testWidgets('gives what was chosen, the title trimmed', (tester) async {
      await openForm(tester);

      await choose(tester, count, '20 games');
      await choose(tester, players, '4 players');
      await choose(tester, time, 'Up to 60 minutes');
      await tester.enterText(title, '  Tonight  ');
      await submit(tester);

      expect(answers, [
        const HomeShelfSettings(
          count: 20,
          source: HomeShelfSource.collectionRandom,
          title: 'Tonight',
          players: 4,
          maxMinutes: 60,
        ),
      ]);
    });

    testWidgets('a source that does not narrow is given no players or '
        'time', (tester) async {
      await openForm(tester);
      await choose(tester, players, '4 players');
      await choose(tester, time, 'Up to 60 minutes');

      await choose(tester, shows, 'My top rated');
      await tester.enterText(title, '   ');
      await submit(tester);

      expect(answers, [
        const HomeShelfSettings(source: HomeShelfSource.collectionTopRated),
      ]);
    });

    testWidgets('a stored value that is in no list is offered and kept', (
      tester,
    ) async {
      const stored = HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        title: 'Tonight',
        players: 14,
        maxMinutes: 45,
      );
      await openForm(tester, settings: stored);

      shown(players, '14 players');
      shown(time, 'Up to 45 minutes');
      expect((await choices(tester, players)).last, '14 players');
      expect(await choices(tester, time), [
        'Any',
        'Up to 30 minutes',
        'Up to 45 minutes',
        for (final minutes in [60, 90, 120, 180, 240]) 'Up to $minutes minutes',
      ]);
      await submit(tester);

      expect(answers, [stored]);
    });

    testWidgets('takes a title of 60 characters, and no more', (tester) async {
      await openForm(tester);
      shown(title, 'Title (optional)');

      await tester.enterText(title, '\u{1F3B2}' * 61);
      await submit(tester);

      expect(answers, isEmpty);
      expect(find.text("That's 61 characters. At most 60 fit."), findsWidgets);

      await tester.enterText(title, '\u{1F3B2}' * 60);
      await submit(tester);

      expect(answers.single!.title, '\u{1F3B2}' * 60);
    });

    testWidgets('a longer title already stored is kept until it is '
        'changed', (tester) async {
      final stored = HomeShelfSettings(
        source: HomeShelfSource.serverRandom,
        title: 'x' * 80,
      );
      await openForm(tester, settings: stored);

      await submit(tester);

      expect(answers, [stored]);
    });

    testWidgets('at 320dp and 2.0 text nothing overflows, and the button can '
        'be reached with the keyboard up', (tester) async {
      useViewSize(tester, const Size(320, 480));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openForm(tester, adding: true);
      expect(tester.takeException(), isNull);

      const keyboard = 260.0;
      tester.view.viewInsets = FakeViewPadding(
        bottom: keyboard * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await submit(tester);
      expect(answers, [random]);
    });

    group('accessibility audit', () {
      auditScreen(
        'add a shelf',
        build: (theme) => addedHost(random, adding: true, theme: theme),
        arrange: (tester) => tester.tap(find.byKey(_openKey)),
      );
    });
  });

  testWidgets("a built-in shelf's form keeps what it does not edit", (
    tester,
  ) async {
    const stored = HomeShelfSettings(
      title: 'Kept',
      players: 3,
      maxMinutes: 45,
    );
    await open(tester, settings: stored);

    await pick(tester, '5 games');
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(answers, [
      const HomeShelfSettings(
        count: 5,
        title: 'Kept',
        players: 3,
        maxMinutes: 45,
      ),
    ]);
    expect(find.byKey(ShelfFormKeys.title), findsNothing);
    expect(find.byKey(ShelfFormKeys.source), findsNothing);
  });

  group('accessibility audit', () {
    auditScreen(
      'shelf settings',
      build: (theme) => host(const HomeShelfSettings(), theme: theme),
      arrange: (tester) => tester.tap(find.byKey(_openKey)),
    );
  });
}
