import 'dart:ui' show Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

import '../support/catalog_app.dart';
import '../support/fake_game_pool.dart';

/// A cubit the test puts into a state by hand, noting what is asked of it.
class _ScriptedShelf extends AddedShelfCubit {
  final List<String> asked = [];

  void show(AddedShelfState state) => emit(state);

  @override
  void reshuffle() => asked.add('reshuffle');

  @override
  void retry() => asked.add('retry');

  @override
  void uncovered() => asked.add('uncovered');

  @override
  void onGone(String gameId) {}

  @override
  Future<void> cancelSources() async {}
}

/// The home page's row for a shelf the user added (#1481).
void main() {
  /// Every cubit made, in order.
  late List<_ScriptedShelf> made;

  /// The settings each was made with.
  late List<HomeShelfSettings> madeWith;

  /// The games found gone each was given.
  late List<Set<String>> madeWithout;

  setUp(() {
    made = [];
    madeWith = [];
    madeWithout = [];
  });

  AddedShelfCubit create(HomeShelfSettings settings, Set<String> goneIds) {
    final cubit = _ScriptedShelf();
    made.add(cubit);
    madeWith.add(settings);
    madeWithout.add(goneIds);
    return cubit;
  }

  AddedShelfSection section(
    HomeShelfSettings settings, {
    String id = 'core.shelf_a',
    void Function(BuildContext, GameQuickLookSeed)? onOpen,
  }) => AddedShelfSection(
    key: ValueKey(id),
    id: id,
    settings: settings,
    create: create,
    onOpen: onOpen,
  );

  final navigatorKey = GlobalKey<NavigatorState>();

  Widget page(List<Widget> sections, {ThemeData? theme}) => catalogApp(
    Scaffold(
      body: ShelfLoadingScope(
        child: SingleChildScrollView(child: Column(children: sections)),
      ),
    ),
    theme: theme,
  );

  const id = 'core.shelf_a';
  const server = HomeShelfSettings(source: HomeShelfSource.serverRandom);

  Finder heading([String shelf = id]) =>
      find.byKey(AddedShelfSection.headingKey(shelf));
  final reshuffle = find.byKey(AddedShelfSection.reshuffleKey(id));
  final retry = find.byKey(AddedShelfSection.retryKey(id));
  final loading = find.byKey(AddedShelfSection.loadingKey(id));
  final message = find.byKey(AddedShelfSection.messageKey(id));

  AddedShelfReady ready(
    List<String> ids, {
    int draw = 1,
    bool drawing = false,
    int offlineKept = 0,
  }) => AddedShelfReady(
    games: [for (final game in ids) summary(game)],
    draw: draw,
    drawing: drawing,
    offlineKept: offlineKept,
  );

  Future<void> put(
    WidgetTester tester,
    AddedShelfState state, {
    int cubit = 0,
  }) async {
    made[cubit].show(state);
    // The row's buttons come a frame after it.
    await tester.pump();
    await tester.pump();
  }

  Future<void> showSection(
    WidgetTester tester,
    HomeShelfSettings settings, {
    AddedShelfState? state,
    void Function(BuildContext, GameQuickLookSeed)? onOpen,
  }) async {
    await tester.pumpWidget(page([section(settings, onOpen: onOpen)]));
    if (state != null) await put(tester, state);
  }

  String messageOf(WidgetTester tester) => tester.widget<Text>(message).data!;

  bool isLive(WidgetTester tester, Finder finder) => tester
      .getSemantics(finder)
      .getSemanticsData()
      .flagsCollection
      .isLiveRegion;

  testWidgets('the heading names the shelf in every state', (tester) async {
    final handle = tester.ensureSemantics();
    await showSection(
      tester,
      const HomeShelfSettings(
        source: HomeShelfSource.serverRandom,
        title: 'Tonight',
      ),
    );

    for (final state in <AddedShelfState>[
      const AddedShelfLoading(),
      const AddedShelfRefused(),
      const AddedShelfFailed(),
      for (final reason in AddedShelfEmptyReason.values)
        AddedShelfEmpty(reason),
      ready(['g-1']),
    ]) {
      await put(tester, state);

      expect(heading(), findsOneWidget, reason: '$state');
      expect(headingNode(tester, 'Tonight', level: 2), isNotNull);
    }
    handle.dispose();
  });

  testWidgets('with no title it takes the name of its settings', (
    tester,
  ) async {
    await showSection(
      tester,
      const HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        players: 4,
      ),
    );

    expect(
      find.descendant(
        of: heading(),
        matching: find.text('Random from my collection: 4 players'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('with no source it draws nothing and reads nothing', (
    tester,
  ) async {
    await showSection(tester, const HomeShelfSettings(title: 'Tonight'));

    expect(find.byType(BgeShelf), findsNothing);
    expect(made, isEmpty);
  });

  testWidgets('loading shows a spinner', (tester) async {
    await showSection(tester, server);

    expect(loading, findsOneWidget);
    expect(made, hasLength(1));
  });

  for (final (source, state, text) in [
    for (final (source, text) in [
      (HomeShelfSource.serverRandom, 'This server has no games yet.'),
      (
        HomeShelfSource.householdsRandom,
        "Your households aren't sharing any games yet.",
      ),
      (HomeShelfSource.collectionRecent, 'Your collection is empty.'),
      (HomeShelfSource.collectionRandom, 'Your collection is empty.'),
      (HomeShelfSource.collectionUnrated, 'Your collection is empty.'),
      (HomeShelfSource.collectionTopRated, 'Your collection is empty.'),
    ])
      (source, const AddedShelfEmpty(AddedShelfEmptyReason.noGames), text),
    (
      HomeShelfSource.collectionRecent,
      const AddedShelfEmpty(AddedShelfEmptyReason.notSynced),
      "Your collection hasn't synced to this device yet.",
    ),
    (
      HomeShelfSource.collectionRandom,
      const AddedShelfEmpty(AddedShelfEmptyReason.nothingFits),
      'No games in your collection fit these settings.',
    ),
    (
      HomeShelfSource.collectionUnrated,
      const AddedShelfEmpty(AddedShelfEmptyReason.allRated),
      "You've rated every game you own.",
    ),
    (
      HomeShelfSource.collectionTopRated,
      const AddedShelfEmpty(AddedShelfEmptyReason.noneRated),
      "You haven't rated any games yet.",
    ),
    for (final source in HomeShelfSource.values)
      (
        source,
        const AddedShelfFailed(),
        source.readsCollection
            ? "Couldn't read your collection."
            : "Couldn't load these games.",
      ),
    (
      HomeShelfSource.serverRandom,
      const AddedShelfRefused(),
      "You don't have access to these games.",
    ),
  ]) {
    testWidgets('${source.wire} $state says "$text"', (tester) async {
      final handle = tester.ensureSemantics();

      await showSection(
        tester,
        HomeShelfSettings(source: source),
        state: state,
      );

      expect(messageOf(tester), text);
      expect(isLive(tester, message), isTrue);
      expect(retry, state is AddedShelfFailed ? findsOneWidget : findsNothing);
      expect(reshuffle, findsNothing);
      expect(find.byType(BgeCoverTile), findsNothing);
      handle.dispose();
    });
  }

  testWidgets('Try again asks, and is held while it is retrying', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await showSection(tester, server, state: const AddedShelfFailed());

    await tester.tap(retry);
    expect(made.single.asked, ['retry']);
    final focus = Focus.of(
      tester.element(find.descendant(of: retry, matching: find.byType(Text))),
    )..requestFocus();
    await tester.pump();

    await put(tester, const AddedShelfFailed(retrying: true));

    final button = tester.widget<BgeInertButton>(
      find.ancestor(of: retry, matching: find.byType(BgeInertButton)),
    );
    expect(button.inert, isTrue);
    expect(
      find.descendant(of: retry, matching: find.text('Trying again\u{2026}')),
      findsOneWidget,
    );
    expect(tester.widget<TextButton>(retry).onPressed, isNotNull);
    expect(focus.hasFocus, isTrue);
    expect(isLive(tester, message), isFalse);

    // A failed retry is said again.
    await put(tester, const AddedShelfFailed());
    expect(isLive(tester, message), isTrue);
    expect(focus.hasFocus, isTrue);
    handle.dispose();
  });

  for (final source in HomeShelfSource.values) {
    testWidgets(
      '${source.wire} with games ${source.isRandom ? 'offers' : 'does '
                'not offer'} Reshuffle',
      (tester) async {
        await showSection(
          tester,
          HomeShelfSettings(source: source),
          state: ready(['g-1']),
        );

        expect(reshuffle, source.isRandom ? findsOneWidget : findsNothing);
        if (source.isRandom) {
          await tester.tap(reshuffle);
          expect(made.single.asked, ['reshuffle']);
        }
      },
    );
  }

  testWidgets('a draw under way, a new draw and an offline press are shown '
      "as Home's other shelves show them", (tester) async {
    final handle = tester.ensureSemantics();
    await showSection(tester, server, state: ready(['g-1']));

    await put(tester, ready(['g-1'], drawing: true));
    expect(
      find.descendant(of: reshuffle, matching: find.byType(BgeSpinner)),
      findsOneWidget,
    );

    await put(tester, ready(['g-1'], offlineKept: 1));
    final note = find.text("You're offline, so these games stay.");
    expect(isLive(tester, note), isTrue);

    await put(tester, ready(['g-2'], draw: 2));
    expect(note, findsNothing);
    expect(find.bySemanticsLabel('New games to play'), findsOneWidget);
    expect(tester.widget<BgeShelf>(find.byType(BgeShelf)).resetToken, 2);
    handle.dispose();
  });

  group('when a reshuffle leaves no games', () {
    const before = Key('before');
    const after = Key('after');

    Future<void> showBetween(WidgetTester tester) async {
      await tester.pumpWidget(
        page([
          TextButton(
            key: before,
            onPressed: () {},
            child: const Text('Before'),
          ),
          section(server),
          TextButton(key: after, onPressed: () {}, child: const Text('After')),
        ]),
      );
      await put(tester, ready(['g-1']));
    }

    FocusNode nodeOf(WidgetTester tester, Finder button) => Focus.of(
      tester.element(
        find.descendant(of: button, matching: find.byType(Text)),
      ),
    );

    bool messageFocused(WidgetTester tester) =>
        Focus.maybeOf(tester.element(message))?.hasPrimaryFocus ?? false;

    for (final state in <AddedShelfState>[
      const AddedShelfRefused(),
      const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
    ]) {
      testWidgets('$state takes the focus the button had', (tester) async {
        final handle = tester.ensureSemantics();
        await showBetween(tester);
        nodeOf(tester, reshuffle).requestFocus();
        await tester.pump();
        await put(tester, ready(['g-1'], drawing: true));

        await put(tester, state);

        expect(reshuffle, findsNothing);
        expect(messageFocused(tester), isTrue);
        expect(
          tester.getSemantics(message).flagsCollection.isFocused,
          Tristate.isTrue,
        );
        // The next Tab goes on from there, not from the top of the page.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(nodeOf(tester, find.byKey(after)).hasPrimaryFocus, isTrue);
        handle.dispose();
      });

      testWidgets('$state takes no focus the button did not have', (
        tester,
      ) async {
        await showBetween(tester);
        final held = nodeOf(tester, find.byKey(before))..requestFocus();
        await tester.pump();

        await put(tester, state);

        expect(messageFocused(tester), isFalse);
        expect(held.hasPrimaryFocus, isTrue);
      });

      testWidgets('$state takes no focus when nothing had it', (tester) async {
        await showBetween(tester);
        final held = FocusManager.instance.primaryFocus;

        await put(tester, state);

        expect(messageFocused(tester), isFalse);
        expect(FocusManager.instance.primaryFocus, held);
      });
    }

    testWidgets('the message keeps focus as its reason changes', (
      tester,
    ) async {
      await showBetween(tester);
      nodeOf(tester, reshuffle).requestFocus();
      await tester.pump();
      await put(
        tester,
        const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
      );

      await put(tester, const AddedShelfRefused());

      expect(messageFocused(tester), isTrue);
    });
  });

  group('focus on a control that goes', () {
    const after = Key('after');

    FocusNode nodeOf(WidgetTester tester, Finder button) => Focus.of(
      tester.element(find.descendant(of: button, matching: find.byType(Text))),
    );

    bool holdsFocus(WidgetTester tester, Finder text) =>
        Focus.maybeOf(tester.element(text))?.hasPrimaryFocus ?? false;

    Finder headingText() =>
        find.descendant(of: heading(), matching: find.byType(Text));

    Future<void> showBefore(
      WidgetTester tester,
      HomeShelfSettings settings,
      AddedShelfState state,
    ) async {
      await tester.pumpWidget(
        page([
          TextButton(onPressed: () {}, child: const Text('Before')),
          section(settings, onOpen: (_, _) {}),
          TextButton(key: after, onPressed: () {}, child: const Text('After')),
        ]),
      );
      // An earlier stop, which the framework would give focus back to.
      nodeOf(tester, find.widgetWithText(TextButton, 'Before')).requestFocus();
      await tester.pump();
      await put(tester, state);
    }

    Future<void> retrying(
      WidgetTester tester,
      HomeShelfSettings settings,
    ) async {
      await showBefore(tester, settings, const AddedShelfFailed());
      nodeOf(tester, retry).requestFocus();
      await tester.pump();
      await put(tester, const AddedShelfFailed(retrying: true));
      expect(nodeOf(tester, retry).hasPrimaryFocus, isTrue);
    }

    for (final state in <AddedShelfState>[
      const AddedShelfRefused(),
      const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
    ]) {
      testWidgets('Try again answered with $state gives it to the '
          'message', (tester) async {
        await retrying(tester, server);

        await put(tester, state);

        expect(retry, findsNothing);
        expect(holdsFocus(tester, message), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(nodeOf(tester, find.byKey(after)).hasPrimaryFocus, isTrue);
      });
    }

    testWidgets('Try again answered with random games gives it to the '
        'heading, and Tab goes on to Reshuffle', (tester) async {
      final handle = tester.ensureSemantics();
      await retrying(tester, server);

      await put(tester, ready(['g-1']));

      expect(holdsFocus(tester, headingText()), isTrue);
      // The semantics follow a frame after the focus.
      await tester.pump();
      expect(
        headingNode(tester, 'Random games', level: 2).flagsCollection.isFocused,
        Tristate.isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(made.single.asked, isNot(contains('reshuffle')));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(nodeOf(tester, reshuffle).hasPrimaryFocus, isTrue);
      handle.dispose();
    });

    testWidgets('Try again answered with a list gives it to the '
        'heading', (tester) async {
      await retrying(
        tester,
        const HomeShelfSettings(source: HomeShelfSource.collectionRecent),
      );

      await put(tester, ready(['g-1']));

      expect(holdsFocus(tester, headingText()), isTrue);
    });

    testWidgets('Try again that fails again keeps it', (tester) async {
      await retrying(tester, server);

      await put(tester, const AddedShelfFailed());

      expect(nodeOf(tester, retry).hasPrimaryFocus, isTrue);
    });

    // The last game shown is found gone, and the shelf reads again.
    for (final state in <AddedShelfState>[
      const AddedShelfLoading(),
      const AddedShelfFailed(),
    ]) {
      testWidgets('Reshuffle taken away by $state gives it to the '
          'heading', (tester) async {
        await showBefore(tester, server, ready(['g-1']));
        nodeOf(tester, reshuffle).requestFocus();
        await tester.pump();

        await put(tester, state);

        expect(holdsFocus(tester, headingText()), isTrue);
      });
    }

    testWidgets('games arriving take none from outside the shelf', (
      tester,
    ) async {
      await showBefore(tester, server, const AddedShelfFailed());
      final held = FocusManager.instance.primaryFocus;

      await put(tester, ready(['g-1']));

      expect(FocusManager.instance.primaryFocus, same(held));
    });

    testWidgets('the heading is no Tab stop', (tester) async {
      await showBefore(tester, server, ready(['g-1']));

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      expect(nodeOf(tester, reshuffle).hasPrimaryFocus, isTrue);
    });
  });

  testWidgets('covers are named by title and subtitle, and open a quick '
      'look', (tester) async {
    final opened = <GameQuickLookSeed>[];
    await showSection(
      tester,
      server,
      state: const AddedShelfReady(
        games: [
          GameSummary(id: 'g-1', title: 'Pandemic', subtitle: 'Legacy'),
        ],
        draw: 1,
      ),
      onOpen: (_, seed) => opened.add(seed),
    );
    final cover = find.byKey(AddedShelfSection.coverKey(id, 'g-1'));
    expect(tester.widget<BgeCoverTile>(cover).label, 'Pandemic: Legacy');
    await tester.tap(cover);

    expect([for (final seed in opened) seed.id], ['g-1']);
  });

  testWidgets('a new title keeps the cubit; new games to read make a new '
      'one', (tester) async {
    const base = HomeShelfSettings(source: HomeShelfSource.collectionRandom);
    await showSection(tester, base, state: ready(['g-1']));

    await tester.pumpWidget(
      page([
        section(
          const HomeShelfSettings(
            source: HomeShelfSource.collectionRandom,
            title: 'Tonight',
          ),
        ),
      ]),
    );
    expect(made, hasLength(1));
    expect(find.text('Tonight'), findsOneWidget);
    expect(find.byType(BgeCoverTile), findsOneWidget);

    final changes = [
      const HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        count: 5,
      ),
      const HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        count: 5,
        players: 4,
      ),
      const HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        count: 5,
        players: 4,
        maxMinutes: 60,
      ),
      const HomeShelfSettings(source: HomeShelfSource.collectionRecent),
    ];
    for (final (index, settings) in changes.indexed) {
      await tester.pumpWidget(page([section(settings)]));

      expect(made, hasLength(index + 2));
      expect(madeWith.last, settings);
      expect(made[index].isClosed, isTrue);
    }
  });

  testWidgets('every cubit a shelf makes is given the same games found gone, '
      'and another shelf its own', (tester) async {
    const collection = HomeShelfSettings(
      source: HomeShelfSource.collectionRecent,
    );
    await tester.pumpWidget(
      page([section(collection), section(server, id: 'core.shelf_b')]),
    );
    await tester.pumpWidget(
      page([
        section(
          const HomeShelfSettings(
            source: HomeShelfSource.collectionRandom,
            count: 5,
          ),
        ),
        section(server, id: 'core.shelf_b'),
      ]),
    );

    expect(made, hasLength(3));
    expect(madeWithout[2], same(madeWithout[0]));
    expect(madeWithout[1], isNot(same(madeWithout[0])));
  });

  testWidgets('two shelves on a page are told apart by their keys, and one '
      'announces loading', (tester) async {
    final handle = tester.ensureSemantics();
    const other = 'core.shelf_b';
    Widget two(HomeShelfSettings first) => page([
      section(first),
      section(server, id: other),
    ]);
    await tester.pumpWidget(two(server));
    bool spinnerLive(String shelf) => isLive(
      tester,
      find.descendant(
        of: find.byKey(AddedShelfSection.loadingKey(shelf)),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(spinnerLive(id), isTrue);
    expect(spinnerLive(other), isFalse);

    // Reading for a new count replaces the spinner, and it still speaks.
    await tester.pumpWidget(
      two(
        const HomeShelfSettings(
          source: HomeShelfSource.serverRandom,
          count: 5,
        ),
      ),
    );
    expect(spinnerLive(id), isTrue);
    expect(spinnerLive(other), isFalse);

    await put(tester, ready(['g-1']), cubit: 1);
    await put(tester, ready(['g-1']), cubit: 2);
    expect(
      find.byKey(AddedShelfSection.coverKey(id, 'g-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(AddedShelfSection.coverKey(other, 'g-1')),
      findsOneWidget,
    );
    expect(heading(), findsOneWidget);
    expect(heading(other), findsOneWidget);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('uncovering the page asks the cubit', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        localizationsDelegates: GameCatalogLocalizations.localizationsDelegates,
        supportedLocales: GameCatalogLocalizations.supportedLocales,
        home: Scaffold(body: section(server)),
      ),
    );

    navigatorKey.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold()),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(made.single.asked, ['uncovered']);
  });

  testWidgets('at 320dp and 2.0 text the longest title and every message '
      'fit', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await showSection(
      tester,
      HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        title: 'W' * HomeShelfSettings.maxTitleLength,
      ),
    );

    for (final state in <AddedShelfState>[
      const AddedShelfRefused(),
      const AddedShelfFailed(),
      const AddedShelfFailed(retrying: true),
      for (final reason in AddedShelfEmptyReason.values)
        AddedShelfEmpty(reason),
      ready(['g-1', 'g-2', 'g-3'], draw: 2, drawing: true, offlineKept: 1),
    ]) {
      await put(tester, state);

      expect(tester.takeException(), isNull, reason: '$state');
    }
  });

  group('accessibility audit', () {
    for (final (name, state) in <(String, AddedShelfState)>[
      ('an added shelf with games', ready(['g-1', 'g-2'], offlineKept: 1)),
      ('an added shelf that failed', const AddedShelfFailed()),
      (
        'an added shelf with nothing',
        const AddedShelfEmpty(AddedShelfEmptyReason.notSynced),
      ),
    ]) {
      auditScreen(
        name,
        build: (theme) => page([section(server)], theme: theme),
        arrange: (tester) => put(tester, state, cubit: made.length - 1),
      );
    }
  });
}
