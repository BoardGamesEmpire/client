import 'dart:async';

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/list_items.dart';

const _running = Hydration(state: HydrationState.running);
const _landed = Hydration(
  state: HydrationState.refreshed,
  everRefreshed: true,
  everConfirmed: true,
);
const _failedFirst = Hydration(
  state: HydrationState.failed,
  lastPassFailed: true,
);

const _partCopy =
    "Some of your collection may be missing. We couldn't load all of it.";

/// A collection whose every listener gets a stream of its own, so that a
/// retry's listen is seen. The real repository's streams share one read, so
/// that one section's retry reaches the others:
/// `own_collection_retry_test.dart`.
class _Repository implements GameCollectionRepository {
  final List<StreamController<List<GameCollectionListItem>>> watches = [];

  @override
  Stream<List<GameCollectionListItem>> watchCollectionListItems() {
    final watch = StreamController<List<GameCollectionListItem>>();
    watches.add(watch);
    return watch.stream;
  }

  /// The listeners still there.
  int get listening =>
      watches.where((watch) => watch.hasListener && !watch.isClosed).length;

  void emit(List<GameCollectionListItem> items) {
    for (final watch in watches) {
      if (watch.hasListener) watch.add(items);
    }
  }

  void fail() {
    for (final watch in watches) {
      if (watch.hasListener) {
        watch.addError(StateError('the collection failed'));
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Repository repository;
  late StreamController<Hydration> hydration;

  setUp(() {
    repository = _Repository();
    hydration = StreamController<Hydration>.broadcast();
  });

  tearDown(() => unawaited(hydration.close()));

  Widget app(Widget child) => MaterialApp(
    theme: BgeTheme.light(),
    localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
    supportedLocales: GameCollectionLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  Future<void> settle(WidgetTester tester) async {
    // Not pumpAndSettle: a spinner never settles.
    await tester.pump();
    await tester.pump();
  }

  /// [items] landing, after [status] where the section waits on a hydrate.
  Future<void> answer(
    WidgetTester tester, {
    List<GameCollectionListItem>? items,
    Hydration? status,
  }) async {
    if (status != null) {
      hydration.add(status);
      await tester.pump();
    }
    if (items != null) repository.emit(items);
    await settle(tester);
  }

  String textOf(WidgetTester tester, Key key) => tester
      .widget<Text>(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(Text),
          matchRoot: true,
        ),
      )
      .data!;

  List<GameCollectionListItem> privateGames(int count) => [
    for (var i = 0; i < count; i++) listItem('p$i', reach: Reach.private),
  ];

  /// The entries opened, in order.
  final opened = <String>[];
  setUp(opened.clear);

  final pages = GlobalKey<NavigatorState>();

  void openPage(String entryId) {
    opened.add(entryId);
    pages.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: TextButton(
            autofocus: true,
            onPressed: () {},
            child: Text('Entry $entryId'),
          ),
        ),
      ),
    );
  }

  /// [section] between controls of the page's own, two of them above it: Tab
  /// from the first, where [focusOn] starts, doesn't go past the section.
  Widget between(Widget section) => Column(
    children: [
      TextButton(onPressed: () {}, child: const Text('Elsewhere')),
      TextButton(onPressed: () {}, child: const Text('Before')),
      section,
      TextButton(onPressed: () {}, child: const Text('After')),
    ],
  );

  /// [section] on a page of a navigator inside the app's, as the shell's
  /// pages are. The picker goes on the app's navigator, over it.
  Widget paged(Widget section, {ThemeData? theme}) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
    supportedLocales: GameCollectionLocalizations.supportedLocales,
    home: Navigator(
      key: pages,
      observers: [BgePopupCoverObserver()],
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: SingleChildScrollView(
            child: between(section),
          ),
        ),
      ),
    ),
  );

  bool focusIn(Finder finder) {
    final focused = FocusManager.instance.primaryFocus?.context;
    return find
        .descendant(
          of: finder,
          matching: find.byElementPredicate(
            (e) => identical(e, focused),
          ),
          matchRoot: true,
        )
        .evaluate()
        .isNotEmpty;
  }

  String? focusLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> tabTo(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 20 && !focusIn(finder); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focusIn(finder), isTrue);
  }

  /// Focuses [finder]'s control, with a control at the top of the page
  /// focused before it, as that is where the framework would give focus back
  /// to.
  Future<void> focusOn(WidgetTester tester, Finder finder) async {
    for (final target in [
      find.widgetWithText(TextButton, 'Elsewhere'),
      finder,
    ]) {
      final text = find.descendant(
        of: target,
        matching: find.byType(Text),
        matchRoot: true,
      );
      Focus.of(tester.element(text.first)).requestFocus();
      await tester.pump();
      expect(focusIn(target), isTrue);
    }
  }

  Future<void> change(
    WidgetTester tester,
    List<GameCollectionListItem> items,
  ) async {
    repository.emit(items);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    pages.currentState!.pop();
    await tester.pumpAndSettle();
  }

  group('OwnCollectionStats', () {
    Widget stats({bool hydrate = true}) => app(
      OwnCollectionStats(
        repository: repository,
        hydration: hydrate ? hydration.stream : null,
      ),
    );

    testWidgets('a level-2 heading over the count', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(stats(hydrate: false));

      await answer(
        tester,
        items: [
          listItem('a', gameId: 'g1'),
          listItem('b', gameId: 'g1', medium: GameMedium.digital),
          listItem('c', contentType: ContentType.expansion),
        ],
      );

      headingNode(tester, 'Stats', level: 2);
      expect(
        textOf(tester, OwnCollectionStats.countKey),
        '1 game, 1 expansion',
      );
      handle.dispose();
    });

    testWidgets('draws nothing, heading included, until the collection is '
        'known', (tester) async {
      await tester.pumpWidget(stats());
      await settle(tester);
      expect(find.byType(Text), findsNothing);

      // Rows of a first sync still running are not the whole collection.
      await answer(tester, status: _running, items: [listItem('a')]);
      expect(find.byType(Text), findsNothing);
      expect(tester.getSize(find.byType(OwnCollectionStats)).height, 0);

      await answer(tester, status: _landed);
      expect(textOf(tester, OwnCollectionStats.countKey), '1 game');
      expect(find.byKey(OwnCollectionStats.headingKey), findsOneWidget);
    });

    testWidgets('draws nothing after a first sync that failed part way', (
      tester,
    ) async {
      await tester.pumpWidget(stats());

      await answer(tester, status: _failedFirst, items: [listItem('a')]);

      expect(find.byType(Text), findsNothing);
    });

    testWidgets('a known empty collection reads 0 games', (tester) async {
      await tester.pumpWidget(stats());

      await answer(tester, status: _landed, items: const []);

      expect(textOf(tester, OwnCollectionStats.countKey), '0 games');
    });

    testWidgets('a failed read draws nothing', (tester) async {
      await tester.pumpWidget(stats(hydrate: false));
      await answer(tester, items: [listItem('a')]);
      expect(find.byKey(OwnCollectionStats.countKey), findsOneWidget);

      repository.fail();
      await settle(tester);

      expect(find.byType(Text), findsNothing);
    });

    testWidgets('another repository is read, and the one before let go', (
      tester,
    ) async {
      await tester.pumpWidget(stats(hydrate: false));
      await answer(tester, items: [listItem('a')]);
      final before = repository;
      repository = _Repository();

      await tester.pumpWidget(stats(hydrate: false));
      await answer(tester, items: [listItem('a'), listItem('b')]);

      expect(textOf(tester, OwnCollectionStats.countKey), '2 games');
      expect(before.listening, 0);
    });
  });

  group('OwnCollectionSection', () {
    late int seeAll;

    setUp(() => seeAll = 0);

    Widget section({bool hydrate = true}) => app(
      OwnCollectionSection(
        repository: repository,
        hydration: hydrate ? hydration.stream : null,
        onOpen: (_, entryId) => opened.add(entryId),
        onSeeAll: () => seeAll++,
      ),
    );

    Future<void> show(
      WidgetTester tester,
      List<GameCollectionListItem> items,
    ) async {
      await tester.pumpWidget(section(hydrate: false));
      await answer(tester, items: items);
    }

    Finder row(String gameId) =>
        find.byKey(OwnCollectionSection.rowKey(gameId));

    testWidgets('a level-2 heading, the count, then a row per game', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await show(tester, [
        listItem('a', gameId: 'g1', title: 'Azul'),
        listItem(
          'b',
          gameId: 'g1',
          title: 'Azul',
          medium: GameMedium.digital,
        ),
        listItem('c', gameId: 'g2', title: 'Brass'),
      ]);

      headingNode(tester, 'Game collection', level: 2);
      expect(textOf(tester, OwnCollectionSection.countKey), '2 games');
      expect(row('g1'), findsOneWidget);
      expect(row('g2'), findsOneWidget);
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.byKey(OwnCollectionSection.countKey)).dy,
        lessThan(tester.getTopLeft(row('g1')).dy),
      );
      expect(find.byKey(OwnCollectionSection.seeAllKey), findsNothing);
      handle.dispose();
    });

    testWidgets('shows the five games changed most recently, newest first, '
        'and See all for the rest', (tester) async {
      DateTime day(int day) => DateTime.utc(2026, 1, day);
      await show(tester, [
        // In title order, as the repository lists them.
        listItem('a', gameId: 'g1', title: 'A', updatedAt: day(1)),
        listItem('b', gameId: 'g2', title: 'B', updatedAt: day(6)),
        listItem('c', gameId: 'g3', title: 'C', updatedAt: day(3)),
        listItem('d', gameId: 'g4', title: 'D', updatedAt: day(5)),
        // An old entry and the newest one: the game is as new as its newest.
        listItem('e1', gameId: 'g5', title: 'E', updatedAt: day(1)),
        listItem('e2', gameId: 'g5', title: 'E', updatedAt: day(9)),
        listItem('f', gameId: 'g6', title: 'F', updatedAt: day(4)),
      ]);

      final shown =
          [
            for (final id in ['g1', 'g2', 'g3', 'g4', 'g5', 'g6'])
              if (row(id).evaluate().isNotEmpty) id,
          ]..sort(
            (a, b) => tester
                .getTopLeft(row(a))
                .dy
                .compareTo(tester.getTopLeft(row(b)).dy),
          );
      expect(shown, ['g5', 'g2', 'g4', 'g6', 'g3']);
      expect(textOf(tester, OwnCollectionSection.countKey), '6 games');

      await tester.ensureVisible(find.byKey(OwnCollectionSection.seeAllKey));
      await tester.tap(find.byKey(OwnCollectionSection.seeAllKey));
      expect(seeAll, 1);
    });

    testWidgets('five games on more entries have no See all', (tester) async {
      await show(tester, [
        for (var i = 0; i < 5; i++) listItem('a$i', gameId: 'g$i'),
        listItem('b', gameId: 'g0', medium: GameMedium.digital),
      ]);

      expect(find.byType(ListTile), findsNWidgets(5));
      expect(find.byKey(OwnCollectionSection.seeAllKey), findsNothing);
    });

    testWidgets('says how many are set to Only me', (tester) async {
      await show(tester, [
        ...privateGames(3),
        listItem('f', reach: Reach.friends),
      ]);

      expect(
        textOf(tester, OwnCollectionSection.onlyMeKey),
        '3 games set to Only me',
      );
    });

    testWidgets('a game is set to Only me when any of its entries is, and '
        'counts once', (tester) async {
      await show(tester, [
        listItem('a', gameId: 'g1', reach: Reach.public),
        listItem('b', gameId: 'g1', reach: Reach.private),
        listItem('c', gameId: 'g1', reach: Reach.private),
      ]);

      expect(
        textOf(tester, OwnCollectionSection.onlyMeKey),
        '1 game set to Only me',
      );
    });

    // The line names games and expansions apart, as the count above it does.
    for (final (what, base, expansions, line) in [
      ('both', Reach.private, 3, '1 game and 3 expansions set to Only me'),
      ('only an expansion', Reach.public, 1, '1 expansion set to Only me'),
    ]) {
      testWidgets('with $what set to Only me, it counts expansions apart', (
        tester,
      ) async {
        await show(tester, [
          listItem('base', reach: base),
          for (var i = 0; i < expansions; i++)
            listItem(
              'x$i',
              reach: Reach.private,
              contentType: ContentType.expansion,
            ),
        ]);

        expect(textOf(tester, OwnCollectionSection.onlyMeKey), line);
      });
    }

    testWidgets('a game one platform calls an expansion is the game it is '
        'counted as above, though only that entry is set to Only me', (
      tester,
    ) async {
      await show(tester, [
        listItem('a', gameId: 'g1', reach: Reach.public),
        listItem(
          'b',
          gameId: 'g1',
          reach: Reach.private,
          contentType: ContentType.expansion,
        ),
      ]);

      expect(textOf(tester, OwnCollectionSection.countKey), '1 game');
      expect(
        textOf(tester, OwnCollectionSection.onlyMeKey),
        '1 game set to Only me',
      );
    });

    for (final reach in [Reach.friends, Reach.unknown]) {
      testWidgets('with none set to Only me there is no line ($reach)', (
        tester,
      ) async {
        await show(tester, [listItem('a', reach: reach)]);

        expect(find.byKey(OwnCollectionSection.countKey), findsOneWidget);
        expect(find.byKey(OwnCollectionSection.onlyMeKey), findsNothing);
      });
    }

    testWidgets('rows show as they land in the first sync, with no count', (
      tester,
    ) async {
      await tester.pumpWidget(section());
      await settle(tester);
      expect(find.byType(BgeLoadingState), findsOneWidget);

      await answer(tester, status: _running, items: const []);
      expect(find.byType(BgeLoadingState), findsOneWidget);
      expect(find.text('Nothing to show'), findsNothing);

      await answer(tester, items: privateGames(2));
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(find.byType(BgeLoadingState), findsNothing);
      expect(find.byKey(OwnCollectionSection.countKey), findsNothing);
      expect(find.byKey(OwnCollectionSection.onlyMeKey), findsNothing);

      await answer(tester, status: _landed);
      expect(textOf(tester, OwnCollectionSection.countKey), '2 games');
      expect(
        textOf(tester, OwnCollectionSection.onlyMeKey),
        '2 games set to Only me',
      );
    });

    testWidgets('no count before the hydrate is heard from', (tester) async {
      await tester.pumpWidget(section());

      await answer(tester, items: [listItem('a')]);

      expect(find.byType(ListTile), findsOneWidget);
      expect(find.byKey(OwnCollectionSection.countKey), findsNothing);
    });

    testWidgets('a collection confirmed earlier is counted while a pass '
        'runs', (tester) async {
      await tester.pumpWidget(section());

      await answer(
        tester,
        status: const Hydration(
          state: HydrationState.running,
          everConfirmed: true,
        ),
        items: const [],
      );

      expect(find.text('Nothing to show'), findsOneWidget);
    });

    testWidgets('known and empty reads Nothing to show', (tester) async {
      await tester.pumpWidget(section());

      await answer(tester, status: _landed, items: const []);

      expect(find.text('Nothing to show'), findsOneWidget);
      expect(find.byType(BgeLoadingState), findsNothing);
      expect(find.byKey(OwnCollectionSection.countKey), findsNothing);
    });

    testWidgets('a first sync that failed over an empty cache is said to '
        'have failed, not shown as empty or left spinning', (tester) async {
      await tester.pumpWidget(section());

      await answer(tester, status: _failedFirst, items: const []);

      expect(find.text("Couldn't load your collection."), findsOneWidget);
      expect(find.text('Nothing to show'), findsNothing);
      expect(find.byType(BgeLoadingState), findsNothing);
      // Nothing here can run a pass, so nothing offers to.
      expect(find.byKey(OwnCollectionSection.retryKey), findsNothing);

      await answer(tester, status: _landed);
      expect(find.text('Nothing to show'), findsOneWidget);
      expect(find.text("Couldn't load your collection."), findsNothing);
    });

    testWidgets('a first sync that failed part way shows the rows it got, says '
        'some may be missing, and counts none', (tester) async {
      await tester.pumpWidget(section());

      await answer(tester, status: _failedFirst, items: privateGames(2));

      expect(find.byType(ListTile), findsNWidgets(2));
      expect(find.text(_partCopy), findsOneWidget);
      expect(find.byKey(OwnCollectionSection.countKey), findsNothing);
      expect(find.byKey(OwnCollectionSection.onlyMeKey), findsNothing);

      // The next pass, while it runs, has established no more.
      await answer(
        tester,
        status: const Hydration(
          state: HydrationState.running,
          lastPassFailed: true,
        ),
      );
      expect(find.text(_partCopy), findsOneWidget);
      expect(find.byKey(OwnCollectionSection.countKey), findsNothing);

      await answer(tester, status: _landed);
      expect(find.text(_partCopy), findsNothing);
      expect(textOf(tester, OwnCollectionSection.countKey), '2 games');
    });

    testWidgets('a collection confirmed earlier is counted after a pass '
        'fails, with nothing said to be missing', (tester) async {
      await tester.pumpWidget(section());

      await answer(
        tester,
        status: const Hydration(
          state: HydrationState.failed,
          lastPassFailed: true,
          everConfirmed: true,
        ),
        items: privateGames(2),
      );

      expect(textOf(tester, OwnCollectionSection.countKey), '2 games');
      expect(find.text(_partCopy), findsNothing);
    });

    testWidgets('a failed read says so, and Try again listens afresh and '
        'moves focus to the heading', (tester) async {
      await tester.pumpWidget(section(hydrate: false));
      await settle(tester);

      repository.fail();
      await settle(tester);

      expect(find.text("Couldn't load your collection."), findsOneWidget);
      expect(find.text('Nothing to show'), findsNothing);
      expect(find.byType(ListTile), findsNothing);
      expect(repository.watches, hasLength(1));

      await tester.tap(find.byKey(OwnCollectionSection.retryKey));
      await settle(tester);

      expect(repository.watches, hasLength(2));
      expect(repository.listening, 1);
      expect(find.byType(BgeLoadingState), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        OwnCollectionSection.headingFocusLabel,
      );

      await answer(tester, items: [listItem('a')]);
      expect(find.byType(ListTile), findsOneWidget);
      expect(find.text("Couldn't load your collection."), findsNothing);
    });

    testWidgets('an entry waiting to sync shows its sync badge', (
      tester,
    ) async {
      await show(tester, [listItem('a', isDirty: true)]);

      expect(find.byType(BgeSyncBadge), findsOneWidget);
    });

    testWidgets('a game owned once opens its entry', (tester) async {
      await show(tester, [listItem('a')]);

      await tester.tap(find.byType(ListTile));
      await tester.pumpAndSettle();

      expect(opened, ['a']);
    });

    testWidgets('a game owned twice opens the picker, which follows the '
        'entries', (tester) async {
      final digital = listItem(
        'b',
        gameId: 'g1',
        medium: GameMedium.digital,
      );
      await show(tester, [
        listItem('a', gameId: 'g1', isDirty: true),
        digital,
      ]);

      await tester.tap(find.byType(ListTile));
      await tester.pumpAndSettle();

      final tileA = find.byKey(CollectionEntryPicker.tileKey('a'));
      final badge = find.descendant(
        of: tileA,
        matching: find.byType(BgeSyncBadge),
      );
      expect(tileA, findsOneWidget);
      expect(badge, findsOneWidget);
      expect(opened, isEmpty);

      repository.emit([listItem('a', gameId: 'g1'), digital]);
      await tester.pumpAndSettle();

      expect(badge, findsNothing);

      await tester.tap(find.byKey(CollectionEntryPicker.tileKey('b')));
      await tester.pumpAndSettle();

      expect(opened, ['b']);
    });

    testWidgets('lets the collection go when it goes', (tester) async {
      await show(tester, [listItem('a')]);
      expect(repository.listening, 1);

      await tester.pumpWidget(app(const SizedBox()));

      expect(repository.listening, 0);
    });

    testWidgets('fits at 320dp and 2.0 text', (tester) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await show(tester, [
        for (var i = 0; i < 6; i++)
          listItem(
            'a$i',
            title: 'A very long title for a game that wraps',
            favorite: true,
            isDirty: true,
            reach: Reach.private,
          ),
      ]);

      expect(find.byKey(OwnCollectionSection.onlyMeKey), findsOneWidget);
      expect(find.byKey(OwnCollectionSection.seeAllKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    group('keeping keyboard focus', () {
      Widget pagedSection() => paged(
        OwnCollectionSection(
          repository: repository,
          onOpen: (_, entryId) => openPage(entryId),
          onSeeAll: () => seeAll++,
        ),
      );

      /// Three games, a row each, in this order.
      final a = listItem('a', gameId: 'g1', updatedAt: DateTime.utc(2026, 3));
      final b = listItem('b', gameId: 'g2', updatedAt: DateTime.utc(2026, 2));
      final c = listItem('c', gameId: 'g3');

      /// A second entry of the second game.
      final b2 = listItem(
        'b2',
        gameId: 'g2',
        medium: GameMedium.digital,
        updatedAt: DateTime.utc(2026, 2),
      );

      Future<void> open(
        WidgetTester tester,
        List<GameCollectionListItem> items,
      ) async {
        await tester.pumpWidget(pagedSection());
        await answer(tester, items: items);
        await tabTo(tester, row('g2'));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }

      testWidgets('back from the last entry of a game removed, focus is on '
          'the row after it', (tester) async {
        await open(tester, [a, b, c]);

        await change(tester, [a, c]);
        await back(tester);

        expect(focusIn(row('g3')), isTrue);
      });

      testWidgets('and once the page is back', (tester) async {
        await open(tester, [a, b, c]);
        await back(tester);

        await change(tester, [a, c]);

        expect(focusIn(row('g3')), isTrue);
      });

      testWidgets('opened by a tap, the same', (tester) async {
        await tester.pumpWidget(pagedSection());
        await answer(tester, items: [a, b, c]);
        await tester.tap(row('g2'));
        await tester.pumpAndSettle();

        await change(tester, [a, c]);
        await back(tester);

        expect(focusIn(row('g3')), isTrue);
      });

      testWidgets('with no game left, it is on the heading', (tester) async {
        await open(tester, [b]);

        await change(tester, const []);
        await back(tester);

        expect(focusLabel(), OwnCollectionSection.headingFocusLabel);
      });

      testWidgets('back from an entry that is still there, focus is on its '
          'row', (tester) async {
        await open(tester, [a, b, c]);

        await back(tester);

        expect(focusIn(row('g2')), isTrue);
      });

      testWidgets('back from a copy removed from a stack, focus is on the '
          "game's row", (tester) async {
        await open(tester, [a, b, b2, c]);
        await tester.tap(find.byKey(CollectionEntryPicker.tileKey('b2')));
        await tester.pumpAndSettle();
        expect(opened, ['b2']);

        await change(tester, [a, b, c]);
        await back(tester);

        expect(focusIn(row('g2')), isTrue);
      });

      testWidgets('back from the picker of a game removed whole, focus is on '
          'the row after it', (tester) async {
        await open(tester, [a, b, b2, c]);
        await tester.tap(find.byKey(CollectionEntryPicker.tileKey('b2')));
        await tester.pumpAndSettle();

        await change(tester, [a, c]);
        await back(tester);

        expect(focusIn(row('g3')), isTrue);
      });

      testWidgets('a focused row that goes hands focus to the one after it, '
          'and to the heading once none is left', (tester) async {
        await tester.pumpWidget(pagedSection());
        await answer(tester, items: [a, b, c]);
        await tabTo(tester, row('g2'));

        await change(tester, [a, c]);
        expect(focusIn(row('g3')), isTrue);

        await change(tester, [a]);
        expect(focusIn(row('g1')), isTrue);

        await change(tester, const []);
        expect(focusLabel(), OwnCollectionSection.headingFocusLabel);
      });

      testWidgets('a failed read that takes the focused row hands focus to '
          'the heading', (tester) async {
        await tester.pumpWidget(pagedSection());
        await answer(tester, items: [a, b, c]);
        await tabTo(tester, row('g2'));

        repository.fail();
        await tester.pumpAndSettle();

        expect(focusLabel(), OwnCollectionSection.headingFocusLabel);
      });

      testWidgets('a focused row that turns from one entry into a stack keeps '
          'focus', (tester) async {
        await tester.pumpWidget(pagedSection());
        await answer(tester, items: [a, b, c]);
        await tabTo(tester, row('g2'));

        await change(tester, [a, b, b2, c]);
        expect(focusIn(row('g2')), isTrue);

        await change(tester, [a, b, c]);
        expect(focusIn(row('g2')), isTrue);
      });

      testWidgets('a sync that takes See all away while it has focus leaves '
          'focus on the last row', (tester) async {
        final six = [for (var i = 1; i <= 6; i++) listItem('$i')];
        await tester.pumpWidget(pagedSection());
        await answer(tester, items: six);
        await focusOn(tester, find.byKey(OwnCollectionSection.seeAllKey));

        await change(tester, six.sublist(0, 5));

        expect(find.byKey(OwnCollectionSection.seeAllKey), findsNothing);
        expect(focusIn(row('g-5')), isTrue);
      });

      /// Six games, so See all shows, with the page it opens over the
      /// section.
      Future<void> openAll(WidgetTester tester) async {
        await tester.pumpWidget(
          paged(
            OwnCollectionSection(
              repository: repository,
              onOpen: (_, entryId) => openPage(entryId),
              onSeeAll: () => openPage('all'),
            ),
          ),
        );
        await answer(
          tester,
          items: [for (var i = 1; i <= 6; i++) listItem('$i')],
        );
        await focusOn(tester, find.byKey(OwnCollectionSection.seeAllKey));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(opened, ['all']);
      }

      final five = [for (var i = 1; i <= 5; i++) listItem('$i')];

      testWidgets('back from the page See all opened, with See all gone, '
          'focus is on the last row', (tester) async {
        await openAll(tester);

        await change(tester, five);
        await back(tester);

        expect(focusIn(row('g-5')), isTrue);
      });

      testWidgets('and with See all gone once the page is back', (
        tester,
      ) async {
        await openAll(tester);
        await back(tester);

        await change(tester, five);

        expect(focusIn(row('g-5')), isTrue);
      });

      testWidgets('back from the page See all opened, with no game left, '
          'focus is on the heading', (tester) async {
        await openAll(tester);

        await change(tester, const []);
        await back(tester);

        expect(focusLabel(), OwnCollectionSection.headingFocusLabel);
      });

      testWidgets('back from the page See all opened, focus is on See all', (
        tester,
      ) async {
        await openAll(tester);

        await back(tester);

        expect(focusIn(find.byKey(OwnCollectionSection.seeAllKey)), isTrue);
      });

      testWidgets('See all gone and back again while its page is open keeps '
          'focus', (tester) async {
        await openAll(tester);

        await change(tester, five);
        await change(tester, [...five, listItem('6')]);
        await back(tester);

        expect(focusIn(find.byKey(OwnCollectionSection.seeAllKey)), isTrue);
      });

      testWidgets('another repository read while a row has focus leaves it on '
          'the heading', (tester) async {
        // Not paged: a route built once would keep the first repository.
        Widget of(_Repository repository) => app(
          between(
            OwnCollectionSection(
              repository: repository,
              onOpen: (_, entryId) => opened.add(entryId),
              onSeeAll: () {},
            ),
          ),
        );
        await tester.pumpWidget(of(repository));
        await answer(tester, items: [a, b, c]);
        await tabTo(tester, row('g2'));

        await tester.pumpWidget(of(_Repository()));
        await settle(tester);

        expect(row('g2'), findsNothing);
        expect(focusLabel(), OwnCollectionSection.headingFocusLabel);
      });

      testWidgets('a failed read that takes See all away while it has focus '
          'hands focus to the heading', (tester) async {
        await tester.pumpWidget(pagedSection());
        await answer(
          tester,
          items: [for (var i = 1; i <= 6; i++) listItem('$i')],
        );
        await focusOn(tester, find.byKey(OwnCollectionSection.seeAllKey));

        repository.fail();
        await tester.pumpAndSettle();

        expect(focusLabel(), OwnCollectionSection.headingFocusLabel);
      });
    });
  });

  group('OwnFavoritesSection', () {
    /// [count] favorites of a game each, `g-1` the newest.
    List<GameCollectionListItem> favorites(int count) => [
      for (var i = 1; i <= count; i++)
        listItem(
          '$i',
          title: 'Game $i',
          favorite: true,
          updatedAt: DateTime.utc(2026, 1, 28 - i),
        ),
    ];

    Widget section({bool hydrate = false}) => OwnFavoritesSection(
      repository: repository,
      hydration: hydrate ? hydration.stream : null,
      onOpen: (_, entryId) => openPage(entryId),
    );

    Future<void> show(
      WidgetTester tester,
      List<GameCollectionListItem> items, {
      ThemeData? theme,
    }) async {
      await tester.pumpWidget(paged(section(), theme: theme));
      await answer(tester, items: items);
    }

    Finder row(String gameId) => find.byKey(OwnFavoritesSection.rowKey(gameId));
    Finder showMore() => find.byKey(OwnFavoritesSection.showMoreKey);

    /// The games shown, of [favorites], from the top.
    List<String> shown() => [
      for (var i = 1; i <= 20; i++)
        if (row('g-$i').evaluate().isNotEmpty) 'g-$i',
    ];

    void expectNothingDrawn(WidgetTester tester) {
      expect(tester.getSize(find.byType(OwnFavoritesSection)).height, 0);
      expect(find.text('Favorites'), findsNothing);
    }

    Future<void> press(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    Future<void> expectTabGoesPast(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusIn(find.widgetWithText(TextButton, 'After')), isTrue);
    }

    testWidgets('a level-2 heading over the games marked as a favorite, the '
        'newest change first', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, [
        listItem(
          'a',
          title: 'A',
          favorite: true,
          updatedAt: DateTime.utc(2026, 2),
        ),
        listItem('b', title: 'B', updatedAt: DateTime.utc(2026, 5)),
        listItem('c', title: 'C', favorite: false),
        listItem(
          'd',
          title: 'D',
          favorite: true,
          updatedAt: DateTime.utc(2026, 3),
        ),
      ]);

      headingNode(tester, 'Favorites', level: 2);
      expect(find.byKey(OwnFavoritesSection.headingKey), findsOneWidget);
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(
        tester.getTopLeft(row('g-d')).dy,
        lessThan(tester.getTopLeft(row('g-a')).dy),
      );
      expect(showMore(), findsNothing);
      handle.dispose();
    });

    testWidgets('a game with one favorite entry of two is one row, the stack '
        'the collection draws', (tester) async {
      await show(tester, [
        // The favorite isn't the first: any entry's mark counts.
        listItem('a', gameId: 'g1'),
        listItem(
          'b',
          gameId: 'g1',
          medium: GameMedium.digital,
          favorite: true,
        ),
      ]);
      expect(row('g1'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);

      await tester.tap(row('g1'));
      await tester.pumpAndSettle();

      expect(find.byKey(CollectionEntryPicker.tileKey('a')), findsOneWidget);
      expect(find.byKey(CollectionEntryPicker.tileKey('b')), findsOneWidget);
    });

    testWidgets('none draws nothing, heading included', (tester) async {
      await show(tester, [listItem('a'), listItem('b', favorite: false)]);
      expectNothingDrawn(tester);

      await change(tester, const []);
      expectNothingDrawn(tester);
    });

    testWidgets('draws nothing before the cache answers, nor once its read '
        'fails', (tester) async {
      await tester.pumpWidget(paged(section()));
      await settle(tester);
      expectNothingDrawn(tester);
      expect(find.byType(BgeLoadingState), findsNothing);

      await change(tester, favorites(1));
      expect(shown(), ['g-1']);

      repository.fail();
      await tester.pumpAndSettle();
      expectNothingDrawn(tester);
      expect(find.byType(BgeInlineBanner), findsNothing);
    });

    testWidgets('rows show while the first sync runs', (tester) async {
      await tester.pumpWidget(paged(section(hydrate: true)));

      await answer(tester, status: _running, items: favorites(2));

      expect(shown(), ['g-1', 'g-2']);
    });

    testWidgets('Show more adds five in place', (tester) async {
      await show(tester, favorites(12));
      expect(shown(), hasLength(5));
      await focusOn(tester, showMore());

      await press(tester);

      expect(shown(), hasLength(10));
      expect(focusIn(showMore()), isTrue);

      await press(tester);

      expect(shown(), hasLength(12));
      expect(showMore(), findsNothing);
      // The first of the rows the button gave way to.
      expect(focusIn(row('g-11')), isTrue);
    });

    testWidgets('a tap opens the entry', (tester) async {
      await show(tester, favorites(1));

      await tester.tap(row('g-1'));
      await tester.pumpAndSettle();

      expect(opened, ['1']);
    });

    testWidgets('back from unmarking a favorite, focus is on the row after '
        'it', (tester) async {
      final three = favorites(3);
      await show(tester, three);
      await focusOn(tester, row('g-2'));
      await press(tester);
      expect(opened, ['2']);

      await change(tester, [
        three[0],
        listItem('2', title: 'Game 2', favorite: false),
        three[2],
      ]);
      await back(tester);

      expect(shown(), ['g-1', 'g-3']);
      expect(focusIn(row('g-3')), isTrue);
    });

    testWidgets('back from unmarking the last one, focus stays at the '
        'section', (tester) async {
      await show(tester, favorites(1));
      await focusOn(tester, row('g-1'));
      await press(tester);

      await change(tester, [listItem('1', favorite: false)]);
      await back(tester);

      expectNothingDrawn(tester);
      await expectTabGoesPast(tester);
    });

    testWidgets('a sync that takes the last row away while it has focus leaves '
        'focus at the section', (tester) async {
      await show(tester, favorites(1));
      await focusOn(tester, row('g-1'));

      await change(tester, const []);

      expectNothingDrawn(tester);
      await expectTabGoesPast(tester);
    });

    testWidgets('a sync that takes Show more away while it has focus leaves '
        'focus on the last row', (tester) async {
      final six = favorites(6);
      await show(tester, six);
      await focusOn(tester, showMore());

      await change(tester, six.sublist(0, 5));

      expect(showMore(), findsNothing);
      expect(focusIn(row('g-5')), isTrue);
    });

    testWidgets('a sync that lands as Show more is tapped, with no game left '
        'to add, leaves focus on the last row', (tester) async {
      final six = favorites(6);
      await show(tester, six);

      // A tap leaves focus on nothing, so only the press hands it on.
      await tester.tap(showMore());
      // Before the frame that would show the sixth.
      await change(tester, six.sublist(0, 5));

      expect(showMore(), findsNothing);
      expect(focusIn(row('g-5')), isTrue);
    });

    testWidgets('the focus node of a row that goes is let go', (tester) async {
      await show(tester, favorites(2));
      FocusNode nodeOf(String gameId) => tester
          .widgetList<Focus>(
            find.ancestor(of: row(gameId), matching: find.byType(Focus)),
          )
          .map((focus) => focus.focusNode)
          .nonNulls
          .firstWhere(
            (node) => node.debugLabel == 'OwnFavoritesSection row $gameId',
          );
      final stays = nodeOf('g-1');
      final goes = nodeOf('g-2');

      await change(tester, favorites(1));

      expect(nodeOf('g-1'), same(stays));
      // Only a disposed one refuses a listener.
      expect(() => goes.addListener(() {}), throwsFlutterError);
    });

    testWidgets('a failed read that takes Show more away while it has focus '
        'leaves focus at the section', (tester) async {
      await show(tester, favorites(6));
      await focusOn(tester, showMore());

      repository.fail();
      await tester.pumpAndSettle();

      expectNothingDrawn(tester);
      await expectTabGoesPast(tester);
    });

    testWidgets('another repository starts at five again', (tester) async {
      await tester.pumpWidget(app(between(section())));
      await answer(tester, items: favorites(12));
      await focusOn(tester, showMore());
      await press(tester);
      expect(shown(), hasLength(10));
      final before = repository;
      repository = _Repository();

      await tester.pumpWidget(app(between(section())));
      await settle(tester);

      expect(before.listening, 0);
      expectNothingDrawn(tester);
      // What had focus has gone with the rows, and its place is kept.
      await expectTabGoesPast(tester);

      await answer(tester, items: favorites(12));
      expect(shown(), hasLength(5));
    });

    testWidgets('fits at 320dp and 2.0 text', (tester) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await show(tester, [
        for (var i = 0; i < 6; i++)
          listItem(
            'a$i',
            title: 'A very long title for a game that wraps',
            favorite: true,
            isDirty: true,
          ),
      ]);

      expect(showMore(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    group('accessibility audit', () {
      auditScreen(
        'shown',
        pump: (tester, theme) => show(tester, favorites(6), theme: theme),
        arrange: (tester) async => expect(showMore(), findsOneWidget),
      );
    });
  });
}
