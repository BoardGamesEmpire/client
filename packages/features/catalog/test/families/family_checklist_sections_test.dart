import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/expansions/expansion_checklist.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_cubit.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_state.dart';
import 'package:game_catalog/src/families/family_checklist_sections.dart';
import 'package:game_catalog/src/families/family_checklists_cubit.dart';
import 'package:game_catalog/src/search/data_gateway_search_grant.dart';
import 'package:game_catalog/src/widgets/catalog_fold_section.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

import '../support/catalog_app.dart';
import '../support/fake_games_remote.dart';

const _gateway = 'bgg';

/// [count] games of the family [id], External IDs `<id>1` on, [from] the
/// first's number. Those numbered in [held] are on the server.
GameFamilyPage _page(
  String id,
  int count, {
  int from = 1,
  String? name = 'Catan',
  GameFamilyKind kind = GameFamilyKind.series,
  bool? hasMore = false,
  Set<int> held = const {},
}) => GameFamilyPage(
  externalId: id,
  name: name,
  kind: kind,
  games: [
    for (var n = from; n < from + count; n++)
      hit(
        '$id$n',
        title: 'Game $id$n',
        gameId: held.contains(n) ? 'held-$id$n' : null,
      ),
  ],
  hasMore: hasMore,
);

GameSearchResults _expansions(
  List<String> ids, {
  Set<String> unavailable = const {},
}) => GameSearchResults(
  byDataGateway: {
    if (ids.isNotEmpty)
      _gateway: [
        for (final id in ids)
          hit(
            id,
            title: 'Expansion $id',
            contentType: ContentType.expansion,
          ),
      ],
  },
  unavailableDataGateways: unavailable,
);

void main() {
  late FakeGamesRemote remote;
  late DataGatewaySearchGrant grant;
  late ExpansionChecklistCubit expansions;
  late FamilyChecklistsCubit families;

  /// Whether the sections are drawn: a host takes them down and puts them
  /// back, as for an import refused for too many games.
  late ValueNotifier<bool> shown;

  setUp(() {
    remote = FakeGamesRemote()
      ..onFetchExpansions = (_) async => _expansions(['e1', 'e2']);
    grant = DataGatewaySearchGrant();
    shown = ValueNotifier(true);
  });

  /// The sections in a scroll view, as the quick look hosts them, between a
  /// control above and one below. Both cubits start reading.
  Future<void> pumpSections(
    WidgetTester tester, {
    ThemeData? theme,
    bool settle = true,
  }) async {
    expansions = ExpansionChecklistCubit(
      remote: remote,
      target: const GameExpansionsTarget.dataGateway(
        gatewayId: _gateway,
        externalId: 'searched',
      ),
      tickOnServer: false,
      grant: grant,
    );
    families = FamilyChecklistsCubit(
      remote: remote,
      gatewayId: _gateway,
      externalId: 'searched',
      grant: grant,
    );
    addTearDown(expansions.close);
    addTearDown(families.close);
    // As the import panel does: the games listed as expansions leave the
    // families.
    final moved = expansions.stream.listen((state) {
      if (state is ExpansionChecklistReady) {
        families.hideExpansions({
          for (final GameSearchHit(:externalId)
              in state.results.byDataGateway[_gateway] ?? const [])
            externalId,
        });
      }
    });
    addTearDown(moved.cancel);
    final folds = FamilySectionFolds();
    await tester.pumpWidget(
      catalogApp(
        theme: theme,
        Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                TextButton(onPressed: () {}, child: const Text('above')),
                ValueListenableBuilder<bool>(
                  valueListenable: shown,
                  builder: (context, shown, _) => shown
                      ? FamilyChecklistSections(
                          expansions: expansions,
                          families: families,
                          sourceNames: const {_gateway: 'BoardGameGeek'},
                          subject: 'Searched',
                          folds: folds,
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    unawaited(expansions.load());
    unawaited(families.load());
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  void answer(List<GameFamilyPage> pages) =>
      remote.onFetchFamilies = (_, _) async => GameFamilies(families: pages);

  Finder section(String id) =>
      find.byKey(FamilyChecklistSections.sectionKey(id));

  Finder heading(Finder section) => find.descendant(
    of: section,
    matching: find.byKey(CatalogFoldSection.headingKey),
  );

  Finder expansionsHeading() => heading(
    find.byKey(FamilyChecklistSections.expansionsKey),
  );

  Finder row(String family, String id) =>
      find.byKey(FamilyChecklistSections.rowKey(family, id));

  Finder selectAll(String family) =>
      find.byKey(FamilyChecklistSections.selectAllKey(family));

  Finder showMore(String family) =>
      find.byKey(FamilyChecklistSections.showMoreKey(family));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> unfold(WidgetTester tester, String family) =>
      tap(tester, heading(section(family)));

  CheckboxListTile tile(WidgetTester tester, Finder finder) =>
      tester.widget<CheckboxListTile>(finder);

  String? subtitleOf(WidgetTester tester, Finder heading) {
    // Over the room it keeps for a longer one, where it keeps any.
    return switch (tester.widget<ListTile>(heading).subtitle) {
      final Text text => text.data,
      final Stack stack => (stack.children.last as Text).data,
      _ => null,
    };
  }

  /// Puts keyboard focus on the control [finder] finds, which keeps a node.
  Future<void> focus(WidgetTester tester, Finder finder) async {
    final node = switch (tester.widget(finder)) {
      final CheckboxListTile tile => tile.focusNode!,
      final OutlinedButton button => button.focusNode!,
      final FilledButton button => button.focusNode!,
      final ListTile tile => tile.focusNode!,
      _ => throw StateError('no node'),
    }..requestFocus();
    // Not pumpAndSettle: a spinner elsewhere would never settle.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(node.hasPrimaryFocus, isTrue);
  }

  /// Whether focus is on the control [finder] finds.
  bool focused(WidgetTester tester, Finder finder) {
    final primary = FocusManager.instance.primaryFocus?.context;
    if (primary == null) return false;
    final target = tester.element(finder);
    var inside = primary == target;
    primary.visitAncestorElements((element) {
      inside = inside || element == target;
      return !inside;
    });
    return inside;
  }

  group('sections', () {
    testWidgets('Expansions comes first and open, then each family folded', (
      tester,
    ) async {
      answer([
        _page('a', 2),
        _page('b', 2, kind: GameFamilyKind.universe),
        _page('c', 2, kind: GameFamilyKind.unknown, name: 'Catan cards'),
        _page('d', 2, name: null),
      ]);

      await pumpSections(tester);

      expect(find.byType(CatalogFoldSection), findsNWidgets(5));
      final tops = [
        for (final finder in [
          expansionsHeading(),
          heading(section('a')),
          heading(section('b')),
          heading(section('c')),
          heading(section('d')),
        ])
          tester.getTopLeft(finder).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(find.text('Catan, series'), findsOneWidget);
      expect(find.text('Catan, universe'), findsOneWidget);
      expect(find.text('Catan cards'), findsOneWidget);
      expect(find.text('Related games'), findsOneWidget);
      // Expansions is open, the families folded.
      expect(find.text('Expansion e1'), findsOneWidget);
      expect(find.text('Game a1'), findsNothing);
      expect(subtitleOf(tester, expansionsHeading()), '2 expansions');
    });

    testWidgets('a heading is one button saying its name, count and ticks', (
      tester,
    ) async {
      answer([_page('a', 20, kind: GameFamilyKind.universe)]);
      await pumpSections(tester);
      await unfold(tester, 'a');
      for (final id in ['a1', 'a2', 'a3']) {
        await tap(tester, row('a', id));
      }
      await unfold(tester, 'a');

      final node = tester
          .getSemantics(heading(section('a')))
          .getSemanticsData();
      expect(node.label, contains('Catan, universe'));
      expect(node.label, contains('20 games, 3 selected'));
      expect(
        node.flagsCollection.isButton,
        isTrue,
      );
      expect(node.flagsCollection.isExpanded, Tristate.isFalse);
    });

    testWidgets('a family not read to its end counts more than it lists', (
      tester,
    ) async {
      answer([_page('a', 20, hasMore: true), _page('b', 1, hasMore: true)]);
      await pumpSections(tester);

      expect(
        subtitleOf(tester, heading(section('a'))),
        'More than 20 games',
      );
      expect(subtitleOf(tester, heading(section('b'))), 'More than 1 game');

      remote.onFetchFamilyPage = (_, _, _) async => _page('a', 1, from: 21);
      await unfold(tester, 'a');
      await tap(tester, showMore('a'));

      expect(subtitleOf(tester, heading(section('a'))), '21 games');
    });

    testWidgets('a family with nothing listed, and more to read, counts '
        'nothing', (tester) async {
      answer([_page('a', 0, hasMore: null), _page('b', 0)]);

      await pumpSections(tester);

      expect(subtitleOf(tester, heading(section('a'))), isNull);
      expect(subtitleOf(tester, heading(section('b'))), 'No games');
    });

    testWidgets('folding keeps the ticks', (tester) async {
      answer([_page('a', 2)]);
      await pumpSections(tester);
      await unfold(tester, 'a');
      await tap(tester, row('a', 'a1'));

      await unfold(tester, 'a');
      expect(row('a', 'a1'), findsNothing);
      expect(subtitleOf(tester, heading(section('a'))), '2 games, 1 selected');
      await unfold(tester, 'a');

      expect(tile(tester, row('a', 'a1')).value, isTrue);
    });

    testWidgets('the Expansions heading counts its ticks, and folds', (
      tester,
    ) async {
      answer(const []);
      await pumpSections(tester);
      await tap(tester, find.byKey(ExpansionChecklist.rowKey(_gateway, 'e1')));

      await tap(tester, expansionsHeading());

      expect(find.text('Expansion e1'), findsNothing);
      expect(
        subtitleOf(tester, expansionsHeading()),
        '2 expansions, 1 selected',
      );
    });

    testWidgets('a tick moves no row, though the count wraps', (tester) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      answer([_page('a', 2)]);
      await pumpSections(tester);
      await unfold(tester, 'a');

      for (final finder in [
        find.byKey(ExpansionChecklist.rowKey(_gateway, 'e1')),
        row('a', 'a1'),
      ]) {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        final before = tester.getRect(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.getRect(finder), before);
      }
    });

    testWidgets('each Select all says whose games it ticks', (tester) async {
      answer([
        _page('a', 1),
        _page('b', 1, kind: GameFamilyKind.universe),
      ]);
      await pumpSections(tester);
      await unfold(tester, 'a');
      await unfold(tester, 'b');

      String? spoken(Finder finder) =>
          (tile(tester, finder).title! as Text).semanticsLabel;

      expect(spoken(selectAll('a')), 'Select all games in Catan, series');
      expect(spoken(selectAll('b')), 'Select all games in Catan, universe');
      expect(
        spoken(find.byKey(ExpansionChecklist.selectAllKey(_gateway))),
        'Select all expansions of Searched',
      );
    });

    testWidgets('a game on the server is marked and not tickable', (
      tester,
    ) async {
      answer([
        _page('a', 2, held: {1}),
      ]);
      await pumpSections(tester);
      await unfold(tester, 'a');

      final held = tile(tester, row('a', 'a1'));
      expect(held.onChanged, isNull);
      expect(
        find.descendant(
          of: row('a', 'a1'),
          matching: find.text('On this server'),
        ),
        findsOneWidget,
      );
      await tap(tester, selectAll('a'));
      expect(families.tickedGames.map((g) => g.externalId), ['a2']);
    });

    testWidgets('Select all ticks the rows listed, and is partly ticked once '
        'more arrive', (tester) async {
      answer([_page('a', 2, hasMore: true)]);
      remote.onFetchFamilyPage = (_, _, _) async => _page('a', 2, from: 3);
      await pumpSections(tester);
      await unfold(tester, 'a');

      await tap(tester, selectAll('a'));
      expect(tile(tester, selectAll('a')).value, isTrue);
      await tap(tester, showMore('a'));

      expect(tile(tester, selectAll('a')).value, isNull);
      expect(tile(tester, row('a', 'a3')).value, isFalse);
      expect(families.tickedGames.map((g) => g.externalId), ['a1', 'a2']);
      expect(
        tile(tester, selectAll('a')).title,
        isA<Text>().having(
          (t) => t.semanticsLabel,
          'semanticsLabel',
          'Select all games in Catan, series',
        ),
      );
    });

    testWidgets("a family's rows wait for the expansions read, then leave out "
        'what it lists', (tester) async {
      final held = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) => held.future;
      answer([_page('a', 3)]);
      await pumpSections(tester, settle: false);
      await tester.pump();
      await tester.tap(heading(section('a')));
      await tester.pump();

      expect(row('a', 'a1'), findsNothing);
      expect(
        find.descendant(
          of: section('a'),
          matching: find.text('Looking for related games…'),
        ),
        findsOneWidget,
      );

      held.complete(_expansions(['a2']));
      await tester.pumpAndSettle();

      expect(row('a', 'a1'), findsOneWidget);
      expect(row('a', 'a2'), findsNothing);
      expect(row('a', 'a3'), findsOneWidget);
    });

    testWidgets('a failed expansions read lets families list everything, and '
        'its retry keeps them', (tester) async {
      remote.onFetchExpansions = (_) async => throw unreachable();
      answer([_page('a', 3)]);
      await pumpSections(tester);
      await unfold(tester, 'a');
      expect(row('a', 'a2'), findsOneWidget);
      final held = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) => held.future;

      await tester.ensureVisible(find.byKey(ExpansionChecklist.retryKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ExpansionChecklist.retryKey));
      await tester.pump();

      expect(row('a', 'a2'), findsOneWidget);
      held.complete(_expansions(['a2']));
      await tester.pumpAndSettle();
      expect(row('a', 'a2'), findsNothing);
    });

    testWidgets('the families load on a line where they will be, and a game in '
        'none draws nothing', (tester) async {
      final held = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => held.future;
      await pumpSections(tester, settle: false);
      await tester.pump();
      // Past the Expansions section's growth to its rows.
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Looking for related games…'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Looking for related games…')).dy,
        greaterThan(tester.getBottomLeft(find.text('Expansion e2')).dy),
      );

      held.complete(const GameFamilies());
      await tester.pumpAndSettle();

      expect(find.text('Looking for related games…'), findsNothing);
      expect(find.byType(CatalogFoldSection), findsOneWidget);
      expect(find.byType(BgeErrorState), findsNothing);
    });

    testWidgets('unanswered families are said, not read as none, and Retry '
        'reads them', (tester) async {
      remote.onFetchFamilies = (_, _) async =>
          const GameFamilies(unanswered: true);
      await pumpSections(tester);

      expect(find.text("Couldn't load related games"), findsOneWidget);
      expect(
        find.text("The data source didn't answer. Try again."),
        findsOneWidget,
      );

      final held = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => held.future;
      await focus(
        tester,
        find.byKey(FamilyChecklistSections.retryKey),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      // The button stays while it reads, and keeps its focus.
      expect(find.byKey(FamilyChecklistSections.retryKey), findsOneWidget);
      expect(focused(tester, find.byType(BgeErrorState)), isTrue);

      held.complete(GameFamilies(families: [_page('a', 1)]));
      await tester.pumpAndSettle();

      expect(find.byType(BgeErrorState), findsNothing);
      expect(focused(tester, heading(section('a'))), isTrue);
    });

    testWidgets('a families read that failed blames no data source, also while '
        'it is tried again', (tester) async {
      remote.onFetchFamilies = (_, _) async => throw unreachable();
      await pumpSections(tester);
      final body = find.text('Check your connection and try again.');

      expect(find.text("Couldn't load related games"), findsOneWidget);
      expect(body, findsOneWidget);
      expect(find.textContaining("data source didn't answer"), findsNothing);

      final held = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => held.future;
      await tester.ensureVisible(find.byKey(FamilyChecklistSections.retryKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(FamilyChecklistSections.retryKey));
      await tester.pump();
      expect(body, findsOneWidget);

      // Another cause this time, and so another body.
      held.complete(const GameFamilies(unanswered: true));
      await tester.pumpAndSettle();
      expect(body, findsNothing);
      expect(
        find.text("The data source didn't answer. Try again."),
        findsOneWidget,
      );
    });

    testWidgets('families that fail to load take no focus, so Tab starts '
        'where it would have', (tester) async {
      final held = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => held.future;
      await pumpSections(tester, settle: false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final before = FocusManager.instance.primaryFocus;

      held.complete(const GameFamilies(unanswered: true));
      await tester.pumpAndSettle();

      expect(find.byType(BgeErrorState), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(before));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        focused(tester, find.widgetWithText(TextButton, 'above')),
        isTrue,
      );
    });

    testWidgets('a Retry that fails again keeps its focus', (tester) async {
      remote.onFetchFamilies = (_, _) async => throw unreachable();
      await pumpSections(tester);
      final held = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => held.future;
      final retry = find.byKey(FamilyChecklistSections.retryKey);
      await tester.ensureVisible(retry);
      await focus(tester, retry);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      held.completeError(unreachable());
      await tester.pumpAndSettle();

      expect(find.byType(BgeErrorState), findsOneWidget);
      expect(focused(tester, retry), isTrue);
    });

    testWidgets('sections put back over unread families keep Retry while it '
        'reads', (tester) async {
      remote.onFetchFamilies = (_, _) async => throw unreachable();
      await pumpSections(tester);
      shown.value = false;
      await tester.pumpAndSettle();
      shown.value = true;
      await tester.pumpAndSettle();
      final held = Completer<GameFamilies>();
      remote.onFetchFamilies = (_, _) => held.future;
      final retry = find.byKey(FamilyChecklistSections.retryKey);
      await tester.ensureVisible(retry);
      await focus(tester, retry);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(retry, findsOneWidget);
      expect(focused(tester, retry), isTrue);
      held.complete(const GameFamilies());
      await tester.pumpAndSettle();
    });

    testWidgets('a Retry that answers no families leaves focus on the '
        'Expansions heading', (tester) async {
      remote.onFetchFamilies = (_, _) async => throw unreachable();
      await pumpSections(tester);
      answer(const []);

      await focus(tester, find.byKey(FamilyChecklistSections.retryKey));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(focused(tester, expansionsHeading()), isTrue);
    });

    testWidgets('a failed page says so above its button, which reads Try '
        'again', (tester) async {
      answer([_page('a', 2, hasMore: true)]);
      remote.onFetchFamilyPage = (_, _, _) async => throw unreachable();
      await pumpSections(tester);
      await unfold(tester, 'a');
      expect(
        find.descendant(of: showMore('a'), matching: find.text('Show more')),
        findsOneWidget,
      );

      await tap(tester, showMore('a'));

      final failure = find.text("Couldn't load more games. Try again.");
      expect(failure, findsOneWidget);
      expect(
        find.descendant(of: showMore('a'), matching: find.text('Try again')),
        findsOneWidget,
      );
      expect(
        tester.getBottomLeft(failure).dy,
        lessThan(tester.getTopLeft(showMore('a')).dy),
      );
      expect(row('a', 'a1'), findsOneWidget);

      remote.onFetchFamilyPage = (_, _, _) async => _page('a', 1, from: 3);
      await tap(tester, showMore('a'));

      expect(failure, findsNothing);
      expect(row('a', 'a3'), findsOneWidget);
    });

    testWidgets('Show more keeps its focus and its place on screen while more '
        'follow, and at the last page focus goes to the first new row', (
      tester,
    ) async {
      useViewSize(tester, const Size(400, 600));
      answer([_page('a', 8, hasMore: true)]);
      await pumpSections(tester);
      await unfold(tester, 'a');
      final held = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, _, _) => held.future;
      await tester.ensureVisible(showMore('a'));
      await tester.pumpAndSettle();
      await focus(tester, showMore('a'));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      // Inert while the page is read, and still focused.
      expect(focused(tester, showMore('a')), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(remote.calls.where((c) => c.startsWith('fetchFamilyPage')), [
        'fetchFamilyPage(bgg/a, 20)',
      ]);

      held.complete(_page('a', 8, from: 9, hasMore: true));
      await tester.pumpAndSettle();
      expect(focused(tester, showMore('a')), isTrue);
      expect(showMore('a').hitTestable(), findsOneWidget);

      // The last page's first row is on the server, so takes no focus.
      remote.onFetchFamilyPage = (_, _, _) async =>
          _page('a', 3, from: 17, held: {17});
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(showMore('a'), findsNothing);
      expect(focused(tester, row('a', 'a18')), isTrue);
      expect(row('a', 'a18').hitTestable(), findsOneWidget);
    });

    testWidgets('Show more says it is loading while the page is read', (
      tester,
    ) async {
      answer([_page('a', 2, hasMore: true)]);
      final held = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, _, _) => held.future;
      await pumpSections(tester);
      await unfold(tester, 'a');
      await tester.ensureVisible(showMore('a'));
      await tester.pumpAndSettle();

      await tester.tap(showMore('a'));
      await tester.pump();

      expect(
        find.descendant(
          of: showMore('a'),
          matching: find.text('Loading more games…'),
        ),
        findsOneWidget,
      );
      held.complete(_page('a', 1, from: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('sections put back while a page is out still hand focus to '
        'the first new row', (tester) async {
      answer([_page('a', 2, hasMore: true)]);
      final held = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, _, _) => held.future;
      await pumpSections(tester);
      await unfold(tester, 'a');
      await tester.ensureVisible(showMore('a'));
      await tester.pumpAndSettle();
      await tester.tap(showMore('a'));
      await tester.pump();
      shown.value = false;
      await tester.pump();
      shown.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await focus(tester, showMore('a'));

      held.complete(_page('a', 1, from: 3));
      await tester.pumpAndSettle();

      expect(showMore('a'), findsNothing);
      expect(focused(tester, row('a', 'a3')), isTrue);
    });

    testWidgets("another family's page in the same frame leaves focus on the "
        "last page's first new row", (tester) async {
      answer([_page('a', 2, hasMore: true), _page('b', 2, hasMore: true)]);
      final pages = {
        'a': Completer<GameFamilyPage>(),
        'b': Completer<GameFamilyPage>(),
      };
      remote.onFetchFamilyPage = (_, family, _) => pages[family]!.future;
      await pumpSections(tester);
      await unfold(tester, 'a');
      unawaited(families.showMore('b'));
      await focus(tester, showMore('a'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      pages['a']!.complete(_page('a', 1, from: 3));
      pages['b']!.complete(_page('b', 1, from: 3));
      await tester.pumpAndSettle();

      expect(row('a', 'a3'), findsOneWidget);
      expect(showMore('a'), findsNothing);
      expect(focused(tester, row('a', 'a3')), isTrue);
    });

    testWidgets("a last page's first new row that turns out to be an expansion "
        'in the same frame hands focus to the heading', (tester) async {
      remote.onFetchExpansions = (_) async => throw unreachable();
      answer([_page('a', 2, hasMore: true)]);
      final page = Completer<GameFamilyPage>();
      remote.onFetchFamilyPage = (_, _, _) => page.future;
      await pumpSections(tester);
      await unfold(tester, 'a');
      await focus(tester, showMore('a'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      final heard = families.stream.first;
      page.complete(_page('a', 1, from: 3));
      await heard;
      families.hideExpansions({'a3'});
      await tester.pumpAndSettle();

      expect(row('a', 'a3'), findsNothing);
      expect(focused(tester, heading(section('a'))), isTrue);
    });

    testWidgets('a last page that adds nothing hands focus to the heading', (
      tester,
    ) async {
      answer([_page('a', 2, hasMore: true)]);
      remote.onFetchFamilyPage = (_, _, _) async => _page('a', 0);
      await pumpSections(tester);
      await unfold(tester, 'a');
      await focus(tester, showMore('a'));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(showMore('a'), findsNothing);
      expect(focused(tester, heading(section('a'))), isTrue);
    });

    testWidgets('a focused row that turns out to be an expansion hands focus '
        'to its family heading', (tester) async {
      final held = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) async => throw unreachable();
      answer([_page('a', 3)]);
      await pumpSections(tester);
      await unfold(tester, 'a');
      remote.onFetchExpansions = (_) => held.future;
      unawaited(expansions.load());
      await tester.pump();
      await focus(tester, row('a', 'a2'));

      held.complete(_expansions(['a2']));
      await tester.pumpAndSettle();

      expect(row('a', 'a2'), findsNothing);
      expect(focused(tester, heading(section('a'))), isTrue);
    });

    testWidgets("the expansions' Try again hands focus to their heading", (
      tester,
    ) async {
      remote.onFetchExpansions = (_) async => throw unreachable();
      answer(const []);
      await pumpSections(tester);
      final held = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) => held.future;

      await focus(tester, find.byKey(ExpansionChecklist.retryKey));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();

      expect(focused(tester, expansionsHeading()), isTrue);
      held.complete(_expansions(['e1']));
      await tester.pumpAndSettle();
      expect(focused(tester, expansionsHeading()), isTrue);
    });

    testWidgets('a refused Expansions section goes, and hands its focus to the '
        'first family', (tester) async {
      final held = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) => held.future;
      answer([_page('a', 1)]);
      await pumpSections(tester, settle: false);
      await tester.pump();
      await focus(tester, expansionsHeading());

      held.completeError(const GamesForbiddenException('403'));
      await tester.pumpAndSettle();

      expect(find.byKey(FamilyChecklistSections.expansionsKey), findsNothing);
      expect(focused(tester, heading(section('a'))), isTrue);
      // A refused expansions read leaves the families listed.
      await unfold(tester, 'a');
      expect(row('a', 'a1'), findsOneWidget);
    });

    testWidgets('a refused page takes the families away, and hands focus to '
        'the Expansions heading', (tester) async {
      answer([_page('a', 1, hasMore: true)]);
      remote.onFetchFamilyPage = (_, _, _) async =>
          throw const GamesForbiddenException('403');
      await pumpSections(tester);
      await unfold(tester, 'a');
      await focus(tester, showMore('a'));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(section('a'), findsNothing);
      expect(focused(tester, expansionsHeading()), isTrue);
    });

    testWidgets('fits 320dp at twice the text size', (tester) async {
      useViewSize(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      answer([
        _page('a', 2, name: 'The Settlers of Catan: Histories', hasMore: true),
      ]);
      remote.onFetchFamilyPage = (_, _, _) async => throw unreachable();

      await pumpSections(tester);
      await unfold(tester, 'a');
      await tap(tester, row('a', 'a1'));
      await tap(tester, showMore('a'));

      expect(tester.takeException(), isNull);
      expect(
        find.text("Couldn't load more games. Try again."),
        findsOneWidget,
      );
    });
  });

  group('accessibility audit', () {
    auditScreen(
      'one family open with a failed page',
      pump: (tester, theme) async {
        remote = FakeGamesRemote()
          ..onFetchExpansions = (_) async => _expansions(['e1']);
        grant = DataGatewaySearchGrant();
        answer([
          _page('a', 2, hasMore: true, held: {2}),
          _page('b', 2, kind: GameFamilyKind.universe),
        ]);
        remote.onFetchFamilyPage = (_, _, _) async => throw unreachable();
        await pumpSections(tester, theme: theme);
      },
      arrange: (tester) async {
        await unfold(tester, 'a');
        await tap(tester, row('a', 'a1'));
        await tap(tester, showMore('a'));
      },
    );
  });
}
