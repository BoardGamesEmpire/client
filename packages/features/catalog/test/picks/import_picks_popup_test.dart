import 'dart:async';
import 'dart:ui' show SemanticsAction, SemanticsFlag, Tristate;

import 'package:bge_test_support/live_topics.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/src/expansions/expansion_checklist.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_cubit.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/picks/import_picks_cubit.dart';
import 'package:game_catalog/src/picks/import_picks_popup.dart';
import 'package:game_catalog/src/picks/import_picks_state.dart';
import 'package:game_catalog/src/widgets/catalog_fold_section.dart';
import 'package:game_catalog/src/widgets/game_import_group_footer.dart';
import 'package:game_catalog/src/widgets/game_import_group_sections.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/catalog_app.dart';
import '../support/fake_games_remote.dart';

const _gateway = 'dg_bgg';

/// A result the server doesn't hold, as the search screen picks it.
GameSearchSourceHit _game(String externalId, String title) =>
    GameSearchSourceHit(
      source: const GameSearchSource(id: _gateway, name: 'BoardGameGeek'),
      hit: hit(externalId, title: title),
    );

final GameSearchSourceHit _catan = _game('13', 'Catan');
final GameSearchSourceHit _azul = _game('230802', 'Azul');
final GameSearchSourceHit _wingspan = _game('266192', 'Wingspan');

/// The batch the server queues for the game [externalId], `b_<externalId>`,
/// with its requested job at [status] and any [others].
ImportBatch _batch(
  String externalId,
  ImportJobStatus status, {
  String? gameId,
  ImportErrorCode? errorCode,
  List<String> expansions = const [],
  List<ImportJob> others = const [],
}) => ImportBatch(
  batchId: 'b_$externalId',
  correlationId: 'c_$externalId',
  status: ImportBatchStatus.running,
  jobs: [
    ImportJob(
      jobId: 'j_$externalId',
      status: status,
      origin: ImportJobOrigin.requested,
      gatewayId: _gateway,
      externalId: externalId,
      gameId: gameId,
      errorCode: errorCode,
      requestedExpansions: expansions,
    ),
    ...others,
  ],
);

/// An expansion chosen with the game [of], as a job of its batch.
ImportJob _chosen(String of, String externalId, ImportJobStatus status) =>
    ImportJob(
      jobId: 'j_$externalId',
      status: status,
      origin: ImportJobOrigin.chosenExpansion,
      parentJobId: 'j_$of',
      gatewayId: _gateway,
      externalId: externalId,
      gameId: status == ImportJobStatus.completed ? 'g_$externalId' : null,
    );

void main() {
  late FakeGamesRemote remote;
  late ImportPicksCubit picks;

  /// What each `onFinished` was given, in order.
  late List<Map<ImportPickKey, String>> finished;

  /// How each game's part of its batch stands.
  late List<ImportBatch> page;

  /// The External IDs each batch was queued with, by the batch's id.
  late Map<String, List<String>> queued;

  /// The list pollers the pop-ups made, one for each press of Import.
  late List<ImportBatchPoller> pollers;

  /// What the checklists' refusals are recorded on.
  late DataGatewaySearchGrant grant;

  setUp(() {
    remote = FakeGamesRemote();
    finished = [];
    page = [];
    queued = {};
    pollers = [];
    grant = DataGatewaySearchGrant();
    picks = ImportPicksCubit(
      newChecklist: (pick) => ExpansionChecklistCubit(
        remote: remote,
        target: GameExpansionsTarget.dataGateway(
          gatewayId: pick.source.id,
          externalId: pick.hit.externalId,
        ),
        tickOnServer: false,
        grant: grant,
      ),
    )..startSelecting();
  });

  tearDown(() => picks.close());

  /// Picks [games], in order, as taps on the search's rows would.
  void pick(List<GameSearchSourceHit> games) => games.forEach(picks.toggle);

  /// Every game has [count] expansions at its DataGateway, with the ids
  /// `<game>-1` on.
  void expansions({int count = 2}) =>
      remote.onFetchExpansions = (target) async {
        final DataGatewayExpansionsTarget(:gatewayId, :externalId) =
            target as DataGatewayExpansionsTarget;
        return GameSearchResults(
          byDataGateway: {
            gatewayId: [
              for (var n = 1; n <= count; n++)
                GameSearchHit(
                  externalId: '$externalId-$n',
                  title: 'Expansion $n of $externalId',
                  contentType: ContentType.expansion,
                ),
            ],
          },
        );
      };

  /// The batch [batchId] as it stands: the jobs [page] has for its games.
  ImportBatch asQueued(String batchId) => ImportBatch(
    batchId: batchId,
    correlationId: 'c_$batchId',
    status: ImportBatchStatus.running,
    jobs: [
      for (final part in page)
        if (queued[batchId]?.contains(part.jobs.first.externalId) ?? false)
          ...part.jobs,
    ],
  );

  /// The server queues each start as a batch, `b_1` on, of the games it
  /// names, and answers for it as [page] has them.
  void queues() => remote
    ..onStartImport = ((games, correlationId) async {
      final batchId = 'b_${queued.length + 1}';
      queued[batchId] = [for (final game in games) game.externalId];
      return GameImportReceipt(
        batchId: batchId,
        jobs: [
          for (final game in games)
            ImportGameJob(
              gatewayId: _gateway,
              externalId: game.externalId,
              jobId: 'j_${game.externalId}',
            ),
        ],
        correlationId: correlationId,
      );
    })
    ..onFetchImport = ((batchId) async => asQueued(batchId))
    ..onFetchImports = ((_) async => [...queued.keys.map(asQueued)]);

  /// A page whose button opens the pop-up over [picks], with a list poller
  /// on the test's own clock, which moves only as the test pumps time. Given
  /// [liveTopics] it has the group's own poller, which follows them, and
  /// given [polledTopics] the test's own poller does.
  Widget opener(
    WidgetTester tester, {
    bool mayChooseExpansions = true,
    void Function(BuildContext popup, String gameId)? onOpen,
    LiveTopics? liveTopics,
    LiveTopics? polledTopics,
  }) => Scaffold(
    body: Center(
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => unawaited(
            showImportPicksPopup(
              context,
              picks: picks,
              remote: remote,
              mayChooseExpansions: mayChooseExpansions,
              sourceNames: const {_gateway: 'BoardGameGeek'},
              onOpen: onOpen,
              onFinished: finished.add,
              liveTopics: liveTopics,
              newPoller: liveTopics != null
                  ? null
                  : () {
                      final poller = ImportBatchPoller(
                        remote: remote,
                        liveTopics: polledTopics,
                        elapsed: () => Duration(
                          microseconds: tester.binding.clock
                              .now()
                              .microsecondsSinceEpoch,
                        ),
                      );
                      pollers.add(poller);
                      return poller;
                    },
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );

  /// Presses the page's button, and waits for the pop-up and its checklists.
  Future<void> reopen(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(ImportPicksPopup), findsOneWidget);
  }

  /// Opens the pop-up on a phone, where it is a sheet.
  Future<void> open(
    WidgetTester tester, {
    Size view = const Size(400, 800),
    bool mayChooseExpansions = true,
    void Function(BuildContext popup, String gameId)? onOpen,
    ValueListenable<bool>? offline,
    LiveTopics? liveTopics,
    LiveTopics? polledTopics,
  }) async {
    useViewSize(tester, view);
    await tester.pumpWidget(
      catalogApp(
        opener(
          tester,
          mayChooseExpansions: mayChooseExpansions,
          onOpen: onOpen,
          liveTopics: liveTopics,
          polledTopics: polledTopics,
        ),
        offline: offline,
      ),
    );
    await reopen(tester);
  }

  /// Closes the pop-up with Back, and waits for it to have gone.
  Future<void> close(WidgetTester tester) async {
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(ImportPicksPopup), findsNothing);
  }

  /// [game]'s section, while choosing or while importing.
  Finder section(GameSearchSourceHit game) => find.byWidgetPredicate(
    (widget) =>
        widget.key == ImportPicksPopup.sectionKey(game.pickKey) ||
        widget.key == GameImportGroupSections.sectionKey(game.pickKey),
  );

  /// The fold heading of [game]'s section.
  Finder heading(GameSearchSourceHit game) => find.descendant(
    of: section(game),
    matching: find.byKey(CatalogFoldSection.headingKey),
  );

  Finder row(String externalId) =>
      find.byKey(ExpansionChecklist.rowKey(_gateway, externalId));

  final importButton = find.byKey(ImportPicksPopup.importKey);
  final summary = find.byKey(GameImportGroupFooter.summaryKey);
  final tryAll = find.byKey(GameImportGroupFooter.tryAgainKey);
  final checkAll = find.byKey(GameImportGroupFooter.checkAgainKey);
  final tooMany = find.byKey(ImportPicksPopup.tooManyKey);

  /// The Try again of [game]'s own progress.
  Finder tryAgainOf(GameSearchSourceHit game) => find.descendant(
    of: section(game),
    matching: find.byKey(GameImportProgress.tryAgainKey),
  );

  /// The pop-up's own scroll view, which the footer is pinned under.
  final body = find
      .descendant(
        of: find.byType(ImportPicksPopup),
        matching: find.byType(Scrollable),
      )
      .first;

  String? importLabel(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(of: importButton, matching: find.byType(Text)),
      )
      .data;

  String? summaryLabel(WidgetTester tester) => tester
      .widget<Text>(find.descendant(of: summary, matching: find.byType(Text)))
      .data;

  /// The tone of the summary's banner.
  BgeBannerTone summaryTone(WidgetTester tester) => tester
      .widget<BgeInlineBanner>(
        find.descendant(of: summary, matching: find.byType(BgeInlineBanner)),
      )
      .tone;

  bool ticked(WidgetTester tester, String externalId) =>
      tester.widget<CheckboxListTile>(row(externalId)).value ?? false;

  Future<void> tick(WidgetTester tester, String externalId) async {
    final target = row(externalId);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// Folds or unfolds [game]'s section by its heading.
  Future<void> pressHeading(
    WidgetTester tester,
    GameSearchSourceHit game,
  ) async {
    await tester.ensureVisible(heading(game));
    await tester.pumpAndSettle();
    await tester.tap(heading(game));
    await tester.pumpAndSettle();
  }

  /// Presses Import, and lets every start reach the fake and answer. The
  /// progress's spinners never settle.
  Future<void> pressImport(WidgetTester tester) async {
    await tester.tap(importButton);
    await tester.pump();
    await tester.pump(Duration.zero);
  }

  /// Lets one poll's wait pass, draws what it found, and lets each section
  /// reach the height of what it now holds.
  Future<void> poll(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// The requests to the list route, `GET /games/import`.
  int listReads() =>
      remote.calls.where((call) => call.startsWith('fetchImports(')).length;

  /// The requests for one batch, `GET /games/import/:batchId`.
  int batchReads() =>
      remote.calls.where((call) => call.startsWith('fetchImport(')).length;

  List<String> starts() => [
    for (final call in remote.calls)
      if (call.startsWith('startImport(')) call,
  ];

  /// The correlation id [start] was sent with.
  String idOf(String start) =>
      start.substring(start.indexOf(' ') + 1, start.length - 1);

  /// Polls until [finder] is there: a poll run out of its time offers what it
  /// does.
  Future<void> pollUntil(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 160 && finder.evaluate().isEmpty; i++) {
      await poll(tester);
    }
    expect(finder, findsOneWidget);
  }

  group('choosing', () {
    testWidgets('lists every pick with its checklist open', (tester) async {
      final handle = tester.ensureSemantics();
      expansions();
      pick([_catan, _azul, _wingspan]);
      await open(tester);

      expect(find.text('3 picked games'), findsOneWidget);
      // In the order they were picked.
      final tops = [
        for (final game in [_catan, _azul, _wingspan])
          tester.getTopLeft(section(game)).dy,
      ];
      expect(tops, [...tops]..sort());
      for (final game in [_catan, _azul, _wingspan]) {
        expect(
          find.descendant(
            of: section(game),
            matching: find.byType(ExpansionChecklist),
          ),
          findsOneWidget,
        );
        final node = tester.getSemantics(heading(game)).getSemanticsData();
        expect(node.label, '${game.hit.title}, 2 expansions');
        expect(node.flagsCollection.isButton, isTrue);
        expect(node.flagsCollection.isExpanded, Tristate.isTrue);
      }
      expect(
        find.descendant(of: section(_catan), matching: row('13-1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: section(_azul), matching: row('230802-2')),
        findsOneWidget,
      );
      // Each checklist's Select all says whose expansions it ticks, and
      // none repeats the pop-up's own heading.
      expect(
        find.bySemanticsLabel('Select all expansions of Catan'),
        findsOneWidget,
      );
      expect(find.text('Expansions'), findsNothing);
      expect(importLabel(tester), 'Import 3 games');
      expect(summary, findsNothing);
      handle.dispose();
    });

    testWidgets('names the pop-up for a screen reader as it opens', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      expansions();
      pick([_catan, _azul]);
      await open(tester);

      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label == '2 picked games' &&
              node.getSemanticsData().flagsCollection.namesRoute,
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('its title is a level 1 heading: the pop-up is a page of its '
        'own (#1101)', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        expansions();
        pick([_catan, _azul]);
        await open(tester);

        headingNode(tester, '2 picked games', level: 1);
      } finally {
        handle.dispose();
      }
    });

    testWidgets("a heading says its game's expansions once they are read", (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final answer = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) => answer.future;
      pick([_catan]);
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(catalogApp(opener(tester)));
      await tester.tap(find.text('open'));
      // The checklist's spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      String spoken() =>
          tester.getSemantics(heading(_catan)).getSemanticsData().label;
      expect(spoken(), 'Catan');
      expect(importLabel(tester), 'Import 1 game');

      answer.complete(
        const GameSearchResults(
          byDataGateway: {
            _gateway: [
              GameSearchHit(
                externalId: '926',
                title: 'Catan: Seafarers',
                contentType: ContentType.expansion,
              ),
            ],
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(spoken(), 'Catan, 1 expansion');
      handle.dispose();
    });

    testWidgets('folding a section keeps its ticks when unfolded', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      expansions();
      pick([_catan, _azul]);
      await open(tester);
      await tick(tester, '13-1');
      expect(importLabel(tester), 'Import 2 games and 1 expansion');

      await pressHeading(tester, _catan);

      expect(row('13-1'), findsNothing);
      expect(picks.state.folded, {_catan.pickKey});
      expect(
        tester
            .getSemantics(heading(_catan))
            .getSemanticsData()
            .flagsCollection
            .isExpanded,
        Tristate.isFalse,
      );
      // Folded away, its tick is still counted.
      expect(importLabel(tester), 'Import 2 games and 1 expansion');
      // The other game's section stays as it was.
      expect(row('230802-1'), findsOneWidget);

      await pressHeading(tester, _catan);

      expect(ticked(tester, '13-1'), isTrue);
      expect(ticked(tester, '13-2'), isFalse);
      expect(picks.state.folded, isEmpty);
      handle.dispose();
    });

    testWidgets('the fold is kept when the pop-up opens again', (tester) async {
      expansions();
      pick([_catan, _azul]);
      await open(tester);
      await pressHeading(tester, _catan);
      await close(tester);

      await reopen(tester);

      expect(row('13-1'), findsNothing);
      expect(row('230802-1'), findsOneWidget);
      await pressHeading(tester, _catan);
      expect(row('13-1'), findsOneWidget);
    });

    testWidgets('closing before Import keeps ticks and reads nothing again', (
      tester,
    ) async {
      expansions();
      pick([_catan, _azul, _wingspan]);
      await open(tester);
      await tick(tester, '13-2');
      final before = picks.state;

      await close(tester);

      // Nothing started, so nobody is told, and the picks stand.
      expect(finished, isEmpty);
      expect(picks.state, before);
      expect(starts(), isEmpty);

      await reopen(tester);

      expect(ticked(tester, '13-2'), isTrue);
      expect(importLabel(tester), 'Import 3 games and 1 expansion');
      expect(
        remote.calls.where((call) => call.startsWith('fetchExpansions')).length,
        3,
      );
    });

    testWidgets('Import counts games and expansions', (tester) async {
      expansions(count: 3);
      pick([_catan, _azul, _wingspan]);
      await open(tester);
      expect(importLabel(tester), 'Import 3 games');

      await tick(tester, '230802-1');
      await tick(tester, '230802-3');
      expect(importLabel(tester), 'Import 3 games and 2 expansions');

      await tick(tester, '230802-1');
      expect(importLabel(tester), 'Import 3 games and 1 expansion');
      await tick(tester, '230802-3');
      expect(importLabel(tester), 'Import 3 games');
    });

    testWidgets('one game alone reads in the singular', (tester) async {
      expansions(count: 1);
      pick([_catan]);
      await open(tester);

      expect(find.text('1 picked game'), findsOneWidget);
      expect(importLabel(tester), 'Import 1 game');
      await tick(tester, '13-1');
      expect(importLabel(tester), 'Import 1 game and 1 expansion');
    });

    testWidgets('without the right to ask the DataGateways, it lists the '
        'games alone and reads nothing', (tester) async {
      final handle = tester.ensureSemantics();
      queues();
      pick([_catan, _azul]);
      await open(tester, mayChooseExpansions: false);

      expect(remote.expansionTargets, isEmpty);
      expect(find.byType(ExpansionChecklist), findsNothing);
      for (final game in [_catan, _azul]) {
        expect(
          find.descendant(
            of: section(game),
            matching: find.text(game.hit.title),
          ),
          findsOneWidget,
        );
        // Nothing to fold, so no button that would fold nothing.
        expect(heading(game), findsNothing);
        final node = tester
            .getSemantics(
              find.descendant(
                of: section(game),
                matching: find.text(game.hit.title),
              ),
            )
            .getSemanticsData();
        expect(node.flagsCollection.isButton, isFalse);
        expect(node.hasAction(SemanticsAction.tap), isFalse);
      }
      expect(importLabel(tester), 'Import 2 games');
      // Import is the pop-up's one stop.
      expect(await tabOrder(tester), ['Import 2 games']);

      // Each then imports alone, and its progress folds as any other's.
      await pressImport(tester);
      expect(remote.importedExpansions, [<String>[], <String>[]]);
      expect(remote.expansionTargets, isEmpty);
      expect(heading(_catan), findsOneWidget);
      expect(
        find.descendant(
          of: section(_azul),
          matching: find.byType(GameImportProgress),
        ),
        findsOneWidget,
      );

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
      handle.dispose();
    });

    testWidgets('a game whose checklist the server refuses is a plain title, '
        'and focus on its heading goes to the pop-up', (tester) async {
      final refusal = Completer<GameSearchResults>();
      remote.onFetchExpansions = (target) async =>
          (target as DataGatewayExpansionsTarget).externalId == '13'
          ? refusal.future
          : const GameSearchResults();
      queues();
      pick([_catan, _azul]);
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(catalogApp(opener(tester)));
      await tester.tap(find.text('open'));
      // Its checklist's spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(heading(_catan), findsOneWidget);
      // Azul's heading first, which focus would fall back to.
      for (final game in [_azul, _catan]) {
        Focus.of(
          tester.element(
            find.descendant(
              of: heading(game),
              matching: find.text(game.hit.title),
            ),
          ),
        ).requestFocus();
        await tester.pump();
      }

      refusal.completeError(const GamesForbiddenException('403'));
      await tester.pumpAndSettle();

      expect(heading(_catan), findsNothing);
      expect(
        find.descendant(of: section(_catan), matching: find.text('Catan')),
        findsOneWidget,
      );
      // The other game's section still folds, and took no focus: the pop-up's
      // own scope has it.
      expect(heading(_azul), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus,
        same(FocusScope.of(tester.element(find.byType(ImportPicksPopup)))),
      );

      // It still imports, alone.
      await pressImport(tester);
      expect(remote.importedExpansions, [<String>[], <String>[]]);
      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('offline: Import is disabled with its note, same tree', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final offline = ValueNotifier(true);
      addTearDown(offline.dispose);
      expansions();
      pick([_catan, _azul]);
      await open(tester, offline: offline);

      /// The elements that have to outlive the connection coming and going.
      List<Element> kept() => [
        tester.element(find.byType(ImportPicksPopup)),
        tester.element(importButton),
        tester.element(section(_catan)),
        tester.element(heading(_catan)),
        tester.element(row('13-1')),
        tester.element(section(_azul)),
        tester.element(body),
      ];

      /// The keyed widgets under the pop-up, in tree order.
      List<Key> keys() => [
        for (final element
            in find
                .descendant(
                  of: find.byType(ImportPicksPopup),
                  matching: find.byWidgetPredicate((w) => w.key != null),
                )
                .evaluate())
          element.widget.key!,
      ];

      expect(tester.widget<FilledButton>(importButton).onPressed, isNull);
      expect(find.text(onlineOnlyCopy), findsOneWidget);
      expect(
        tester.getSemantics(importButton),
        isSemantics(
          label: 'Import 2 games',
          hint: onlineOnlyCopy,
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );
      // Choosing is no write: ticking and folding work offline.
      await tick(tester, '13-1');
      expect(importLabel(tester), 'Import 2 games and 1 expansion');
      await pressHeading(tester, _azul);
      expect(row('230802-1'), findsNothing);
      await pressHeading(tester, _azul);
      final offlineElements = kept();
      final offlineKeys = keys();

      // A press does nothing.
      await tester.tap(importButton, warnIfMissed: false);
      await tester.pump();
      expect(starts(), isEmpty);

      offline.value = false;
      await tester.pumpAndSettle();

      expect(tester.widget<FilledButton>(importButton).onPressed, isNotNull);
      expect(find.text(onlineOnlyCopy), findsNothing);
      expect(kept(), offlineElements);
      expect(keys(), offlineKeys);
      expect(ticked(tester, '13-1'), isTrue);

      offline.value = true;
      await tester.pumpAndSettle();
      expect(kept(), offlineElements);
      expect(keys(), offlineKeys);
      handle.dispose();
    });
  });

  group('past ten picks', () {
    final games = [
      for (var n = 0; n <= sectionsOpenUpTo; n++) _game('$n', 'Game $n'),
    ];

    /// The games whose expansions have been asked for, in order.
    List<String> readFor() => [
      for (final target in remote.expansionTargets)
        (target as DataGatewayExpansionsTarget).externalId,
    ];

    bool isExpanded(WidgetTester tester, GameSearchSourceHit game) =>
        tester
            .getSemantics(heading(game))
            .getSemanticsData()
            .flagsCollection
            .isExpanded ==
        Tristate.isTrue;

    testWidgets('ten picks open unfolded and read ten', (tester) async {
      final handle = tester.ensureSemantics();
      expansions(count: 1);
      pick(games.take(sectionsOpenUpTo).toList());
      await open(tester);

      expect(readFor(), hasLength(sectionsOpenUpTo));
      for (final game in games.take(sectionsOpenUpTo)) {
        expect(isExpanded(tester, game), isTrue);
      }
      handle.dispose();
    });

    testWidgets('eleven picks start folded and read nothing', (tester) async {
      final handle = tester.ensureSemantics();
      expansions(count: 1);
      pick(games);
      await open(tester);

      expect(readFor(), isEmpty);
      for (final game in games) {
        expect(isExpanded(tester, game), isFalse);
        // Nothing read, so no count to say.
        expect(
          tester.getSemantics(heading(game)).getSemanticsData().label,
          game.hit.title,
        );
      }
      expect(find.byType(ExpansionChecklist), findsNothing);
      expect(importLabel(tester), 'Import 11 games');
      handle.dispose();
    });

    testWidgets('unfolding one of eleven reads that one, once', (tester) async {
      final handle = tester.ensureSemantics();
      expansions();
      pick(games);
      await open(tester);

      await pressHeading(tester, games[3]);

      expect(readFor(), ['3']);
      expect(row('3-1'), findsOneWidget);
      expect(
        tester.getSemantics(heading(games[3])).getSemanticsData().label,
        'Game 3, 2 expansions',
      );

      await pressHeading(tester, games[3]);
      await pressHeading(tester, games[3]);

      expect(readFor(), ['3']);
      handle.dispose();
    });

    testWidgets('closing and opening again keeps the unfolded one open and '
        'reads nothing', (tester) async {
      final handle = tester.ensureSemantics();
      expansions();
      pick(games);
      await open(tester);
      await pressHeading(tester, games[3]);
      await tick(tester, '3-2');

      await close(tester);
      await reopen(tester);

      expect(readFor(), ['3']);
      expect(isExpanded(tester, games[3]), isTrue);
      expect(ticked(tester, '3-2'), isTrue);
      expect(isExpanded(tester, games[2]), isFalse);
      handle.dispose();
    });

    testWidgets('a game never unfolded imports alone', (tester) async {
      expansions();
      queues();
      pick(games);
      await open(tester);
      await pressHeading(tester, games[3]);
      await tick(tester, '3-2');
      expect(importLabel(tester), 'Import 11 games and 1 expansion');

      await pressImport(tester);

      expect(remote.importedExpansions, [
        for (var n = 0; n <= sectionsOpenUpTo; n++) [if (n == 3) '3-2'],
      ]);
      expect(readFor(), ['3']);

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    // Once the server has refused one read, the grant refuses the next
    // without a request, at once: the heading goes as it is pressed.
    testWidgets('unfolding a game that is refused at once keeps focus on the '
        'pop-up', (tester) async {
      remote.onFetchExpansions = (_) async =>
          throw const GamesForbiddenException('403');
      pick(games);
      await open(tester);
      await pressHeading(tester, games[0]);
      expect(heading(games[0]), findsNothing);

      // A heading focus would otherwise fall back to.
      Focus.of(
        tester.element(
          find.descendant(of: heading(games[1]), matching: find.text('Game 1')),
        ),
      ).requestFocus();
      await tester.pump();
      Focus.of(
        tester.element(
          find.descendant(of: heading(games[2]), matching: find.text('Game 2')),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(heading(games[2]), findsNothing);
      expect(readFor(), ['0'], reason: 'refused without a request');
      expect(
        FocusManager.instance.primaryFocus,
        same(FocusScope.of(tester.element(find.byType(ImportPicksPopup)))),
      );
    });
  });

  group('importing', () {
    testWidgets('Import sends every pick in one request', (tester) async {
      expansions();
      queues();
      pick([_catan, _azul, _wingspan]);
      await open(tester);
      // Ticked out of order: each game lists them in its rows' order.
      await tick(tester, '13-2');
      await tick(tester, '13-1');
      await tick(tester, '266192-1');

      await pressImport(tester);

      expect(starts(), [
        startsWith(
          'startImport($_gateway/13,$_gateway/230802,$_gateway/266192 ',
        ),
      ]);
      expect(idOf(starts().single), isNotEmpty);
      expect(remote.importedExpansions, [
        ['13-1', '13-2'],
        <String>[],
        ['266192-1'],
      ]);

      // Each section is now its game's progress, and the footer is the
      // summary.
      for (final game in [_catan, _azul, _wingspan]) {
        expect(
          find.descendant(
            of: section(game),
            matching: find.byType(GameImportProgress),
          ),
          findsOneWidget,
        );
      }
      expect(find.byType(ExpansionChecklist), findsNothing);
      expect(importButton, findsNothing);
      expect(summaryLabel(tester), 'Importing: 0 of 3 games done');
      expect(pollers, hasLength(1), reason: 'one poller for every game');

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets("a game's chosen expansions are named in its progress", (
      tester,
    ) async {
      expansions();
      queues();
      pick([_catan]);
      await open(tester);
      await tick(tester, '13-1');
      await pressImport(tester);
      page = [
        _batch(
          '13',
          ImportJobStatus.running,
          others: [_chosen('13', '13-1', ImportJobStatus.pending)],
        ),
      ];

      await poll(tester);

      expect(find.text('Expansion 1 of 13'), findsOneWidget);

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Import unfolds a folded section onto its progress', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      expansions();
      queues();
      pick([_catan, _azul]);
      await open(tester);
      await pressHeading(tester, _catan);

      await pressImport(tester);

      expect(
        find.descendant(
          of: section(_catan),
          matching: find.byType(GameImportProgress),
        ),
        findsOneWidget,
      );
      final node = tester.getSemantics(heading(_catan)).getSemanticsData();
      expect(node.label, 'Catan');
      expect(node.flagsCollection.isExpanded, Tristate.isTrue);

      // A game's progress folds away under its heading too.
      await tester.tap(heading(_catan));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.descendant(
          of: section(_catan),
          matching: find.byType(GameImportProgress),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: section(_azul),
          matching: find.byType(GameImportProgress),
        ),
        findsOneWidget,
      );

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
      handle.dispose();
    });

    testWidgets('Import sends none of the expansion reads still waiting', (
      tester,
    ) async {
      final answers = <Completer<GameSearchResults>>[];
      remote.onFetchExpansions = (_) {
        final answer = Completer<GameSearchResults>();
        answers.add(answer);
        return answer.future;
      };
      queues();
      pick([for (var n = 0; n < 10; n++) _game('$n', 'Game $n')]);
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(catalogApp(opener(tester)));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(answers, hasLength(ImportPicksCubit.maxReads));

      await pressImport(tester);
      for (final answer in answers.toList()) {
        answer.complete(const GameSearchResults());
      }
      await tester.pump();
      await tester.pump(Duration.zero);

      expect(answers, hasLength(ImportPicksCubit.maxReads));
      expect(starts(), hasLength(1));
      expect(remote.importedExpansions, hasLength(10));
      expect(tester.takeException(), isNull);
      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Check again in the footer polls again, and an imported game '
        'keeps its Open', (tester) async {
      expansions(count: 1);
      queues();
      pick([_catan]);
      await open(tester, onOpen: (_, _) {});
      await tick(tester, '13-1');
      await pressImport(tester);
      page = [
        _batch(
          '13',
          ImportJobStatus.completed,
          gameId: 'g_catan',
          others: [_chosen('13', '13-1', ImportJobStatus.running)],
        ),
      ];
      final openGame = find.byKey(GameImportProgress.openKey);
      await pollUntil(tester, checkAll);
      expect(openGame, findsOneWidget, reason: 'precondition');
      // The game's section offers none of its own.
      expect(find.byKey(GameImportProgress.checkAgainKey), findsNothing);
      final reads = batchReads();

      await tester.tap(checkAll);
      await poll(tester);

      expect(batchReads(), greaterThan(reads));
      expect(starts(), hasLength(1), reason: 'no start');
      expect(checkAll, findsNothing);
      expect(openGame, findsOneWidget);
      expect(summaryLabel(tester), 'Importing: 0 of 1 game done');
      expect(Focus.of(tester.element(summary)).hasPrimaryFocus, isTrue);

      // Folding the section meanwhile keeps the Open it offered.
      Future<void> fold() async {
        await tester.ensureVisible(heading(_catan));
        await tester.pump();
        await tester.tap(heading(_catan));
        await poll(tester);
      }

      await fold();
      expect(openGame, findsNothing);
      await fold();
      expect(openGame, findsOneWidget);

      // Landed while folded: what it was is over.
      await fold();
      page = [
        _batch(
          '13',
          ImportJobStatus.completed,
          gameId: 'g_catan',
          others: [_chosen('13', '13-1', ImportJobStatus.completed)],
        ),
      ];
      await poll(tester);
      await fold();
      expect(checkAll, findsNothing);
      expect(openGame, findsOneWidget);
      expect(summaryLabel(tester), '1 game imported.');
      await close(tester);
    });

    testWidgets('folding a section while Try again runs keeps it', (
      tester,
    ) async {
      queues();
      final again = Completer<GameImportReceipt>();
      var tries = 0;
      remote.onStartImport = (_, _) async => tries++ == 0
          ? throw const GamesRemotePermanentException('500')
          : again.future;
      pick([_catan]);
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await tester.pumpAndSettle();
      final tryAgain = find.byKey(GameImportProgress.tryAgainKey);
      await tester.tap(tryAgain);
      await poll(tester);
      expect(tryAgain, findsOneWidget, reason: 'precondition');

      for (var i = 0; i < 2; i++) {
        await tester.tap(heading(_catan));
        await poll(tester);
      }
      expect(tryAgain, findsOneWidget);

      // Failed again while folded: live again.
      await tester.tap(heading(_catan));
      await poll(tester);
      again.completeError(const GamesRemotePermanentException('500'));
      await poll(tester);
      await tester.tap(heading(_catan));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<BgeInertButton>(
              find.ancestor(
                of: tryAgain,
                matching: find.byType(BgeInertButton),
              ),
            )
            .inert,
        isFalse,
      );
      await close(tester);
    });

    testWidgets('one batch is polled on its own route, once an interval', (
      tester,
    ) async {
      queues();
      final games = [
        for (var n = 0; n < sectionsOpenUpTo; n++) _game('x_$n', 'Game $n'),
      ];
      pick(games);
      page = [
        for (final game in games)
          _batch(game.hit.externalId, ImportJobStatus.running),
      ];
      await open(tester, mayChooseExpansions: false);

      await pressImport(tester);
      expect(starts(), hasLength(1));

      for (var i = 0; i < 3; i++) {
        await poll(tester);
      }

      // Twelve seconds: one request each four, for all ten.
      expect(batchReads(), 3);
      expect(listReads(), 0);
      expect(remote.calls, contains('fetchImport(b_1)'));
      expect(summaryLabel(tester), 'Importing: 0 of 10 games done');

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('progress per game is quiet and the summary speaks', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      expansions();
      queues();
      pick([_catan, _azul]);
      await open(tester);

      await pressImport(tester);

      // One live region: the summary. No game's own status is one.
      final statuses = find.byKey(GameImportProgress.statusKey);
      expect(statuses, findsNWidgets(2));
      for (final status in statuses.evaluate()) {
        expect(
          tester
              .getSemantics(find.byElementPredicate((e) => e == status))
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion,
          isFalse,
        );
      }
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);
      expect(
        tester.getSemantics(summary),
        isSemantics(
          label: 'Importing: 0 of 2 games done',
          isLiveRegion: true,
          isFocusable: true,
          isFocused: true,
        ),
      );
      final summaryNode = Focus.of(tester.element(summary));
      expect(summaryNode.hasPrimaryFocus, isTrue);
      expect(summaryNode.skipTraversal, isTrue, reason: 'no Tab stop');
      final id = tester.getSemantics(summary).id;

      // Each change is said once, by the same node, which keeps the focus.
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.running),
      ];
      await poll(tester);
      expect(summaryLabel(tester), 'Importing: 1 of 2 games done');
      expect(tester.getSemantics(summary).id, id);
      expect(summaryNode.hasPrimaryFocus, isTrue);
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);

      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      await poll(tester);
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(summary),
        isSemantics(
          label: '1 game imported, 1 not imported.',
          isLiveRegion: true,
          isFocused: true,
        ),
      );
      expect(tester.getSemantics(summary).id, id);
      expect(summaryNode.hasPrimaryFocus, isTrue);
      // Ended, the summary is the outcome's banner: some weren't imported.
      expect(summaryTone(tester), BgeBannerTone.warning);
      // The failed game's own banner says nothing by itself either.
      final failure = tester.widget<BgeInlineBanner>(
        find.descendant(
          of: section(_azul),
          matching: find.byType(BgeInlineBanner),
        ),
      );
      expect(failure.announce, isFalse);
      expect(failure.reveal, isFalse);
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);

      await close(tester);
      handle.dispose();
    });

    testWidgets('an import that ended behind another app is read on the way '
        'back (#1131)', (tester) async {
      final topics = FakeLiveTopics();
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.running),
        _batch('230802', ImportJobStatus.running),
      ];
      await open(tester, polledTopics: topics);
      await pressImport(tester);
      topics.current.hear(const LiveTopicJoined(state: null, resumed: false));
      await tester.pump(const Duration(seconds: 5));
      expect(batchReads(), 1);

      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.completed, gameId: 'g_azul'),
      ];
      // Another app in front, and back.
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      // Well inside a poll's 4 seconds.
      await tester.pump(const Duration(seconds: 1));
      expect(batchReads(), 2);
      await tester.pumpAndSettle();
      expect(summaryLabel(tester), '2 games imported.');

      await close(tester);
    });

    testWidgets("the picks' import follows its batch live, and the summary is "
        'still the only live region (#1131)', (tester) async {
      final handle = tester.ensureSemantics();
      final topics = FakeLiveTopics();
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.pending),
        _batch('230802', ImportJobStatus.pending),
      ];
      await open(tester, liveTopics: topics);
      await pressImport(tester);
      expect(topics.follows.single.topic, 'import:b_1');

      Future<void> hear(LiveTopicEvent event) async {
        topics.current.hear(event);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 500));
      }

      await hear(const LiveTopicJoined(state: null, resumed: false));
      expect(batchReads(), 1);
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);
      final id = tester.getSemantics(summary).id;

      // A game's own progress moves with the frame. The summary says nothing
      // of it until a read confirms it.
      String? status() => tester
          .widget<Text>(
            find
                .descendant(
                  of: find.descendant(
                    of: section(_catan),
                    matching: find.byKey(GameImportProgress.statusKey),
                  ),
                  matching: find.byType(Text),
                )
                .first,
          )
          .data;
      final waiting = status();
      await hear(
        const LiveTopicFrame(
          event: 'import:job-started',
          data: {'jobId': 'j_13'},
        ),
      );
      expect(status(), isNot(waiting));
      expect(batchReads(), 1);
      expect(summaryLabel(tester), 'Importing: 0 of 2 games done');
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);

      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.completed, gameId: 'g_azul'),
      ];
      await hear(
        const LiveTopicFrame(event: 'import:batch-completed', data: null),
      );
      await tester.pumpAndSettle();
      expect(batchReads(), 2);
      expect(summaryLabel(tester), '2 games imported.');
      expect(tester.getSemantics(summary).id, id);
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);
      expect(topics.isFollowed, isFalse);

      await close(tester);
      handle.dispose();
    });

    testWidgets('Tab goes on from the summary into the games', (tester) async {
      final handle = tester.ensureSemantics();
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      await open(tester, mayChooseExpansions: false, onOpen: (_, _) {});
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(summary)).hasPrimaryFocus, isTrue);

      // The walk starts on the summary, which holds focus without being a
      // stop, goes through each game's controls in order, and never comes
      // back to it.
      expect(await tabOrder(tester), [
        '1 game imported, 1 not imported.',
        'Catan',
        'Open Catan',
        'Azul',
        'Try again',
      ]);

      await close(tester);
      handle.dispose();
    });

    testWidgets('a game the batch has no job for is still running at its '
        'deadline', (tester) async {
      queues();
      pick([_catan, _azul]);
      // The batch lists nothing for Azul.
      page = [_batch('13', ImportJobStatus.completed, gameId: 'g_catan')];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);

      await poll(tester);
      expect(summaryLabel(tester), 'Importing: 1 of 2 games done');
      expect(
        find.descendant(
          of: section(_azul),
          matching: find.text('Waiting for the server to start the import…'),
        ),
        findsOneWidget,
      );

      // Its deadline, 90 seconds for one job, counts the polls with no news.
      for (var i = 0; i < 22; i++) {
        await poll(tester);
      }
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: section(_azul),
          matching: find.textContaining('taking longer than usual'),
        ),
        findsOneWidget,
      );
      expect(checkAll, findsOneWidget);
      expect(
        find.descendant(
          of: section(_azul),
          matching: find.byType(BgeInlineBanner),
        ),
        findsNothing,
        reason: 'not a failure',
      );
      expect(summaryLabel(tester), '1 game imported, 1 not imported.');
      expect(listReads(), 0);

      await close(tester);
      expect(finished, [
        {_catan.pickKey: 'g_catan'},
      ]);
    });

    testWidgets('a game imported while its expansions run on counts as '
        'imported', (tester) async {
      expansions(count: 1);
      queues();
      pick([_catan]);
      await open(tester, onOpen: (_, _) {});
      await tick(tester, '13-1');
      await pressImport(tester);
      // The game itself is on the server; its expansion never ends.
      page = [
        _batch(
          '13',
          ImportJobStatus.completed,
          gameId: 'g_catan',
          others: [_chosen('13', '13-1', ImportJobStatus.running)],
        ),
      ];

      await poll(tester);
      expect(summaryLabel(tester), 'Importing: 0 of 1 game done');
      // Two jobs: two minutes.
      for (var i = 0; i < 30; i++) {
        await poll(tester);
      }
      await tester.pumpAndSettle();

      expect(find.byKey(GameImportProgress.openKey), findsOneWidget);
      // Imported, and not the whole of what was asked for: the summary says
      // both, and doesn't call it a clean end.
      expect(
        summaryLabel(tester),
        "1 game imported. The import of 1 imported game didn't finish.",
      );
      expect(summaryTone(tester), BgeBannerTone.warning);

      await close(tester);
      expect(finished, [
        {_catan.pickKey: 'g_catan'},
      ]);
    });

    testWidgets('with nothing to open a game, an imported one offers no '
        'Open', (tester) async {
      queues();
      pick([_catan]);
      await open(tester);
      await pressImport(tester);
      page = [_batch('13', ImportJobStatus.completed, gameId: 'g_catan')];
      await poll(tester);

      expect(summaryLabel(tester), '1 game imported.');
      expect(find.byKey(GameImportProgress.openKey), findsNothing);
      await close(tester);
    });

    // A game whose own job has completed while its import runs on is held
    // by the server, but its import isn't done: its section offers no Open
    // yet and the summary doesn't count it, both by the one rule on the
    // state. Closing then still reports it held, so its row isn't picked
    // again (#595).
    testWidgets('a game held while its import runs on: neither Open nor the '
        'summary counts it yet, and closing reports it', (tester) async {
      expansions(count: 1);
      queues();
      pick([_catan, _azul]);
      await open(tester, onOpen: (_, _) {});
      await tick(tester, '13-1');
      await pressImport(tester);
      page = [
        _batch(
          '13',
          ImportJobStatus.completed,
          gameId: 'g_catan',
          others: [_chosen('13', '13-1', ImportJobStatus.running)],
        ),
        _batch('230802', ImportJobStatus.completed, gameId: 'g_azul'),
      ];

      await poll(tester);

      final catanState = tester
          .element(
            find.descendant(
              of: section(_catan),
              matching: find.byType(GameImportProgress),
            ),
          )
          .read<GameImportBloc>()
          .state;
      expect(catanState, isA<GameImportInProgress>());
      expect(catanState.heldGameId, 'g_catan');
      expect(
        find.descendant(
          of: section(_catan),
          matching: find.byKey(GameImportProgress.openKey),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: section(_azul),
          matching: find.byKey(GameImportProgress.openKey),
        ),
        findsOneWidget,
      );
      expect(summaryLabel(tester), 'Importing: 1 of 2 games done');

      await close(tester);
      // Catan's next poll's wait, which its closed bloc ends in nothing.
      await tester.pump(const Duration(seconds: 4));
      expect(finished, [
        {_catan.pickKey: 'g_catan', _azul.pickKey: 'g_azul'},
      ]);
    });

    testWidgets('every game on the server but one imported in part: the '
        'summary warns, and says what the quiet section cannot', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      queues();
      pick([_catan, _azul]);
      // Azul itself was imported. An expansion chosen with it wasn't.
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.completed,
          gameId: 'g_azul',
          others: [_chosen('230802', '230802-1', ImportJobStatus.failed)],
        ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();

      const said =
          "2 games imported. The import of 1 imported game didn't finish.";
      expect(summaryLabel(tester), said);
      expect(summaryTone(tester), BgeBannerTone.warning);
      // Heard, from the pop-up's one live region: Azul's own banner is quiet
      // here, and may be out of view.
      expect(
        tester.getSemantics(summary),
        isSemantics(label: said, isLiveRegion: true, isFocused: true),
      );
      final own = tester.widget<BgeInlineBanner>(
        find.descendant(
          of: section(_azul),
          matching: find.byType(BgeInlineBanner),
        ),
      );
      expect(own.tone, BgeBannerTone.warning);
      expect(own.announce, isFalse);
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);

      // Both games are on the server all the same.
      await close(tester);
      expect(finished, [
        {_catan.pickKey: 'g_catan', _azul.pickKey: 'g_azul'},
      ]);
      handle.dispose();
    });

    testWidgets('every game imported whole: the summary is the plain line, '
        'in the success tone', (tester) async {
      final handle = tester.ensureSemantics();
      queues();
      pick([_catan, _azul]);
      // An expansion chosen with Azul was imported too: nothing is missing.
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.completed,
          gameId: 'g_azul',
          others: [_chosen('230802', '230802-1', ImportJobStatus.completed)],
        ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();

      expect(summaryLabel(tester), '2 games imported.');
      expect(summaryTone(tester), BgeBannerTone.success);
      expect(
        tester.getSemantics(summary),
        isSemantics(label: '2 games imported.', isLiveRegion: true),
      );
      expect(find.byType(BgeInlineBanner), findsOneWidget);

      await close(tester);
      handle.dispose();
    });

    testWidgets('a game left out and games imported in part are both said', (
      tester,
    ) async {
      queues();
      pick([_catan, _azul, _wingspan]);
      page = [
        _batch(
          '13',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
        _batch(
          '230802',
          ImportJobStatus.completed,
          gameId: 'g_azul',
          others: [_chosen('230802', '230802-1', ImportJobStatus.failed)],
        ),
        _batch(
          '266192',
          ImportJobStatus.completed,
          gameId: 'g_wingspan',
          others: [_chosen('266192', '266192-1', ImportJobStatus.cancelled)],
        ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();

      expect(
        summaryLabel(tester),
        '2 games imported, 1 not imported. The imports of 2 imported games '
        "didn't finish.",
      );
      expect(summaryTone(tester), BgeBannerTone.warning);

      await close(tester);
    });

    testWidgets('Try again puts a failed game back to running, with a new '
        'correlation id, and the summary follows', (tester) async {
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();
      expect(summaryLabel(tester), '1 game imported, 1 not imported.');

      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.running),
      ];
      await tester.tap(find.byKey(GameImportProgress.tryAgainKey));
      await tester.pump();
      await tester.pump(Duration.zero);

      expect(summaryLabel(tester), 'Importing: 1 of 2 games done');
      expect(starts(), hasLength(2));
      expect(starts().last, startsWith('startImport($_gateway/230802 '));
      expect(
        idOf(starts().last),
        isNot(idOf(starts().first)),
        reason: 'a new correlation id',
      );

      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.completed, gameId: 'g_azul'),
      ];
      await poll(tester);
      await tester.pumpAndSettle();

      expect(summaryLabel(tester), '2 games imported.');
      expect(summaryTone(tester), BgeBannerTone.success);
      await close(tester);
      expect(finished, [
        {_catan.pickKey: 'g_catan', _azul.pickKey: 'g_azul'},
      ]);
    });

    testWidgets("a failure below the view doesn't move the list", (
      tester,
    ) async {
      queues();
      final games = [
        for (var n = 0; n < sectionsOpenUpTo; n++) _game('x_$n', 'Game $n'),
      ];
      pick(games);
      page = [
        for (final game in games)
          _batch(game.hit.externalId, ImportJobStatus.running),
      ];
      await open(
        tester,
        view: const Size(400, 500),
        mayChooseExpansions: false,
      );
      await pressImport(tester);
      await poll(tester);
      final position = tester.state<ScrollableState>(body).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, 0);

      // The last game fails, far below the view, while the user reads the
      // first.
      page = [
        for (final game in games.take(9))
          _batch(game.hit.externalId, ImportJobStatus.running),
        _batch('x_9', ImportJobStatus.failed),
      ];
      await poll(tester);
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        find.descendant(
          of: section(games.last),
          matching: find.byType(BgeInlineBanner),
        ),
        findsOneWidget,
      );
      expect(position.pixels, 0);
      // The summary, pinned under the list, is what says it.
      expect(summaryLabel(tester), 'Importing: 1 of 10 games done');
      expect(tester.getRect(summary).bottom, lessThanOrEqualTo(500));
      expect(
        tester.getRect(summary).top,
        greaterThanOrEqualTo(tester.getRect(body).bottom),
      );

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('pressing Import scrolls the list back to its first game', (
      tester,
    ) async {
      expansions(count: 6);
      queues();
      pick([_catan, _azul, _wingspan]);
      await open(tester, view: const Size(400, 500));
      final position = tester.state<ScrollableState>(body).position
        ..jumpTo(400);
      await tester.pumpAndSettle();

      await pressImport(tester);
      await tester.pump(const Duration(milliseconds: 500));

      expect(position.pixels, 0);
      expect(tester.getRect(section(_catan)).top, greaterThanOrEqualTo(0));

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('the whole group', () {
    /// Catan imported, and Azul and Wingspan failed.
    Future<void> twoFailed(WidgetTester tester) async {
      queues();
      pick([_catan, _azul, _wingspan]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
        _batch(
          '266192',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();
    }

    testWidgets('three failed games offer Try 3 games again, which sends them '
        'in one request', (tester) async {
      queues();
      pick([_catan, _azul, _wingspan]);
      page = [
        for (final id in ['13', '230802', '266192'])
          _batch(
            id,
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();
      expect(find.text('Try 3 games again'), findsOneWidget);
      expect(find.byKey(GameImportProgress.tryAgainKey), findsNWidgets(3));

      page = [
        for (final id in ['13', '230802', '266192'])
          _batch(id, ImportJobStatus.running),
      ];
      await tester.tap(tryAll);
      await tester.pump();
      await tester.pump(Duration.zero);

      expect(starts(), hasLength(2));
      expect(
        starts().last,
        startsWith(
          'startImport($_gateway/13,$_gateway/230802,$_gateway/266192 ',
        ),
      );
      expect(idOf(starts().last), isNot(idOf(starts().first)));
      expect(summaryLabel(tester), 'Importing: 0 of 3 games done');
      expect(tryAll, findsNothing);
      expect(Focus.of(tester.element(summary)).hasPrimaryFocus, isTrue);

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('one failed game offers only its own Try again', (
      tester,
    ) async {
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch(
          '230802',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();

      expect(tryAll, findsNothing);
      expect(tryAgainOf(_azul), findsOneWidget);
      await close(tester);
    });

    // The server may have queued them: only the same games with the same id
    // can't start a second import of any.
    testWidgets('after a lost start, no game offers Try again, and the footer '
        'sends the same id', (tester) async {
      queues();
      final queue = remote.onStartImport!;
      remote.onStartImport = (_, _) async => throw unreachable();
      pick([_catan, _azul]);
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(GameImportProgress.tryAgainKey), findsNothing);
      expect(find.text('Try 2 games again'), findsOneWidget);

      remote.onStartImport = queue;
      page = [
        for (final id in ['13', '230802'])
          _batch(id, ImportJobStatus.completed, gameId: 'g_$id'),
      ];
      await tester.tap(tryAll);
      await tester.pump();
      await tester.pump(Duration.zero);

      expect(starts(), hasLength(2));
      expect(starts().last, starts().first);
      await poll(tester);
      await tester.pumpAndSettle();
      expect(summaryLabel(tester), '2 games imported.');
      await close(tester);
    });

    testWidgets('an expansion two picks chose shows under both, and its '
        'failure marks both', (tester) async {
      // One expansion that goes with either game.
      remote.onFetchExpansions = (target) async {
        final DataGatewayExpansionsTarget(:gatewayId) =
            target as DataGatewayExpansionsTarget;
        return GameSearchResults(
          byDataGateway: {
            gatewayId: [
              hit(
                'x',
                title: 'Shared Expansion',
              ),
            ],
          },
        );
      };
      queues();
      pick([_catan, _azul]);
      await open(tester, view: const Size(400, 2000));
      for (final game in [_catan, _azul]) {
        final box = find.descendant(of: section(game), matching: row('x'));
        await tester.tap(box);
        await tester.pumpAndSettle();
      }
      expect(importLabel(tester), 'Import 2 games and 2 expansions');
      // Imported once, as a job under Catan's.
      page = [
        _batch(
          '13',
          ImportJobStatus.completed,
          gameId: 'g_catan',
          expansions: ['x'],
          others: [_chosen('13', 'x', ImportJobStatus.failed)],
        ),
        _batch(
          '230802',
          ImportJobStatus.completed,
          gameId: 'g_azul',
          expansions: ['x'],
        ),
      ];
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();

      for (final game in [_catan, _azul]) {
        expect(
          find.descendant(
            of: section(game),
            matching: find.text('Shared Expansion'),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<BgeInlineBanner>(
                find.descendant(
                  of: section(game),
                  matching: find.byType(BgeInlineBanner),
                ),
              )
              .tone,
          BgeBannerTone.warning,
        );
      }
      expect(
        summaryLabel(tester),
        "2 games imported. The imports of 2 imported games didn't finish.",
      );
      await close(tester);
    });

    testWidgets('with eleven games the progress starts folded, and each '
        'heading says its stage', (tester) async {
      final handle = tester.ensureSemantics();
      queues();
      final games = [
        for (var n = 0; n <= sectionsOpenUpTo; n++) _game('$n', 'Game $n'),
      ];
      pick(games);
      await open(
        tester,
        view: const Size(400, 2000),
        mayChooseExpansions: false,
      );
      await pressImport(tester);

      String said(GameSearchSourceHit game) =>
          tester.getSemantics(heading(game)).getSemanticsData().label;
      expect(find.byType(GameImportProgress), findsNothing);
      expect(said(games.first), 'Game 0\nWaiting');

      page = [
        _batch('0', ImportJobStatus.completed, gameId: 'g_0'),
        _batch('1', ImportJobStatus.running),
        for (var n = 2; n <= sectionsOpenUpTo; n++)
          _batch('$n', ImportJobStatus.failed),
      ];
      await poll(tester);

      expect(said(games[0]), 'Game 0\nImported');
      expect(said(games[1]), 'Game 1\nImporting');
      expect(said(games[2]), 'Game 2\nFailed');
      expect(find.byType(GameImportProgress), findsNothing);

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
      handle.dispose();
    });

    testWidgets('the buttons are disabled offline, and say why', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final offline = ValueNotifier(false);
      addTearDown(offline.dispose);
      queues();
      pick([_catan, _azul]);
      page = [
        for (final id in ['13', '230802'])
          _batch(
            id,
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
      ];
      await open(tester, mayChooseExpansions: false, offline: offline);
      await pressImport(tester);
      await poll(tester);
      await tester.pumpAndSettle();

      offline.value = true;
      await tester.pumpAndSettle();

      for (final button in [
        tryAll,
        tryAgainOf(_catan),
        tryAgainOf(_azul),
      ]) {
        final node = tester.getSemantics(button).getSemanticsData();
        expect(node.flagsCollection.isEnabled, Tristate.isFalse);
        expect(node.hint, onlineOnlyCopy);
      }
      await tester.tap(tryAll, warnIfMissed: false);
      await tester.pump();
      expect(starts(), hasLength(1));
      await close(tester);
      handle.dispose();
    });

    testWidgets('a press of Try 2 games again that fails at once offers it '
        'again, with focus on the summary', (tester) async {
      await twoFailed(tester);
      remote.onStartImport = (_, _) async =>
          throw const GamesRemotePermanentException('500');

      await tester.tap(tryAll);
      await tester.pumpAndSettle();

      expect(find.text('Try 2 games again'), findsOneWidget);
      expect(Focus.of(tester.element(summary)).hasPrimaryFocus, isTrue);
      await close(tester);
    });
  });

  group('too many games', () {
    const said =
        'At most 1,000 games can be imported at once, counting expansions. '
        'Pick fewer and try again.';

    /// Every start waits for the test, which refuses it for its size.
    List<Completer<GameImportReceipt>> held() {
      final starts = <Completer<GameImportReceipt>>[];
      remote.onStartImport = (_, _) {
        final start = Completer<GameImportReceipt>();
        starts.add(start);
        return start.future;
      };
      return starts;
    }

    Future<void> refuse(
      WidgetTester tester,
      Completer<GameImportReceipt> start,
    ) async {
      start.completeError(
        const GamesImportTooLargeException('400', max: 1000),
      );
    }

    testWidgets('goes back to choosing, with every tick, and says the '
        'maximum', (tester) async {
      final handle = tester.ensureSemantics();
      expansions();
      final waiting = held();
      pick([_catan, _azul]);
      await open(tester);
      await tick(tester, '13-1');
      await tick(tester, '230802-2');
      await pressImport(tester);
      expect(find.byType(GameImportProgress), findsNWidgets(2));

      await refuse(tester, waiting.single);
      // No frame on the way says an import failed: nothing was imported.
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump();
        expect(find.textContaining('Import failed'), findsNothing);
        expect(find.byType(GameImportProgress), findsNothing);
      }
      await tester.pumpAndSettle();

      expect(find.text(said), findsOneWidget);
      expect(summary, findsNothing);
      expect(importLabel(tester), 'Import 2 games and 2 expansions');
      expect(ticked(tester, '13-1'), isTrue);
      expect(ticked(tester, '230802-2'), isTrue);
      expect(picks.state.picks, [_catan, _azul]);
      expect(
        tester.getSemantics(tooMany),
        isSemantics(label: said, isLiveRegion: true, isFocused: true),
      );
      expect(find.semantics.byFlag(SemanticsFlag.isLiveRegion), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Closed then, nothing was imported: the picks stay.
      await close(tester);
      expect(finished, isEmpty);
      handle.dispose();
    });

    testWidgets('the banner goes with the next press', (tester) async {
      final waiting = held();
      pick([_catan, _azul]);
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await refuse(tester, waiting.single);
      await tester.pumpAndSettle();
      expect(tooMany, findsOneWidget);

      await pressImport(tester);

      expect(tooMany, findsNothing);
      expect(summaryLabel(tester), 'Importing: 0 of 2 games done');
      expect(starts(), hasLength(2));
      expect(idOf(starts().last), isNot(idOf(starts().first)));
      await close(tester);
    });

    /// The pop-up back at choosing, its import refused.
    Future<void> refused(
      WidgetTester tester, {
      ValueListenable<bool>? offline,
    }) async {
      expansions();
      final waiting = held();
      pick([_catan, _azul]);
      await open(tester, offline: offline);
      await pressImport(tester);
      await refuse(tester, waiting.single);
      await tester.pumpAndSettle();
      expect(tooMany, findsOneWidget);
    }

    testWidgets('the banner goes with a change of picks, and stays through a '
        'fold', (tester) async {
      await refused(tester);

      await pressHeading(tester, _catan);
      expect(tooMany, findsOneWidget);

      picks.toggle(_azul);
      await tester.pumpAndSettle();
      expect(tooMany, findsNothing);
      await close(tester);
    });

    // The server counts the expansions too, so a tick edits what was refused.
    testWidgets('the banner goes with a tick', (tester) async {
      await refused(tester);

      await tick(tester, '13-1');

      expect(tooMany, findsNothing);
      await close(tester);
    });

    for (final (state, offline) in [('online', false), ('offline', true)]) {
      testWidgets('the banner that goes with a tick, $state, hands its focus '
          'to Import', (tester) async {
        final handle = tester.ensureSemantics();
        final connection = ValueNotifier(false);
        addTearDown(connection.dispose);
        await refused(tester, offline: connection);
        connection.value = offline;
        await tester.pumpAndSettle();
        expect(tester.getSemantics(tooMany), isSemantics(isFocused: true));

        await tick(tester, '13-1');

        expect(tester.getSemantics(importButton), isSemantics(isFocused: true));
        await close(tester);
        handle.dispose();
      });
    }

    testWidgets('a tick leaves focus where it is, away from the banner', (
      tester,
    ) async {
      await refused(tester);
      final box = Focus.of(
        tester.element(
          find.descendant(of: row('13-1'), matching: find.byType(Text)).first,
        ),
      )..requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(tooMany, findsNothing);
      expect(box.hasPrimaryFocus, isTrue);
      await close(tester);
    });

    // Import drops the reads still waiting their turn, and choosing again
    // needs them.
    testWidgets('the expansions Import left unread are read after all', (
      tester,
    ) async {
      final answers = <Completer<GameSearchResults>>[];
      remote.onFetchExpansions = (_) {
        final answer = Completer<GameSearchResults>();
        answers.add(answer);
        return answer.future;
      };
      final waiting = held();
      pick([for (var n = 0; n < 5; n++) _game('$n', 'Game $n')]);
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(catalogApp(opener(tester)));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await pressImport(tester);
      await refuse(tester, waiting.single);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      for (var i = 0; i < answers.length; i++) {
        answers[i].complete(const GameSearchResults());
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(answers, hasLength(5));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await close(tester);
    });
  });

  group('leaving', () {
    testWidgets("Open pushes the game's page and removes the pop-up", (
      tester,
    ) async {
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.running),
      ];
      final opened = <String>[];
      BuildContext? openedFrom;
      await open(
        tester,
        mayChooseExpansions: false,
        onOpen: (popup, gameId) {
          opened.add(gameId);
          openedFrom = popup;
          // As the app's router does: the page is pushed a frame after the
          // press, so a second press can land before there is a page.
          WidgetsBinding.instance
            ..addPostFrameCallback(
              (_) => Navigator.of(popup, rootNavigator: true).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('page')),
                ),
              ),
            )
            ..ensureVisualUpdate();
        },
      );
      await pressImport(tester);
      await poll(tester);
      // Nothing opens by itself.
      expect(opened, isEmpty);
      final openCatan = find.descendant(
        of: section(_catan),
        matching: find.byKey(GameImportProgress.openKey),
      );
      expect(openCatan, findsOneWidget);
      expect(find.byKey(GameImportProgress.openKey), findsOneWidget);

      await tester.tap(openCatan);
      // Pressed again while the page is on its way, it opens no second one.
      await tester.tap(openCatan);
      await tester.pump();

      expect(opened, ['g_catan']);
      expect(openedFrom?.mounted, isTrue);
      expect(openedFrom?.widget, isA<ImportPicksPopup>());
      // Still following while the page arrives over it.
      expect(finished, isEmpty);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      expect(find.text('page'), findsOneWidget);
      expect(
        find.byType(ImportPicksPopup, skipOffstage: false),
        findsNothing,
      );
      expect(finished, [
        {_catan.pickKey: 'g_catan'},
      ]);

      // The pop-up gone, nothing is followed, and back lands on the opener.
      final reads = batchReads();
      expect(reads, isPositive);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      expect(batchReads(), reads);
      Navigator.of(tester.element(find.text('page'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      expect(find.byType(ImportPicksPopup), findsNothing);
      expect(finished, hasLength(1));
    });

    testWidgets('closing after Import stops polling and reports the '
        'imported', (tester) async {
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g1'),
        _batch('230802', ImportJobStatus.running),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      expect(batchReads(), 1);
      final following = [
        for (final progress in find.byType(GameImportProgress).evaluate())
          progress.read<GameImportBloc>(),
      ];
      expect(following, hasLength(2));

      // Back, as a user leaving mid-import does. The sheet stays mounted
      // through its exit, while each pump below elapses a poll's wait first.
      expect(await tester.binding.handlePopRoute(), isTrue);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 4));
      }

      expect(find.byType(ImportPicksPopup), findsNothing);
      expect(batchReads(), 1);
      expect(listReads(), 0);
      expect(finished, [
        {_catan.pickKey: 'g1'},
      ]);
      // Every import stopped where it stood. One left open would have asked
      // the closed poller, and taken its refusal for a failed import.
      expect(following.map((import) => import.isClosed), everyElement(isTrue));
      expect(following.last.state, isA<GameImportInProgress>());
      // And the one poller they shared answers nobody now.
      await expectLater(pollers.single.read('b_1'), throwsStateError);
      expect(batchReads(), 1);
    });

    testWidgets('closing with nothing imported yet still says the imports '
        'started', (tester) async {
      queues();
      pick([_catan]);
      page = [_batch('13', ImportJobStatus.running)];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);

      await close(tester);
      await tester.pump(const Duration(seconds: 4));

      expect(finished, [<ImportPickKey, String>{}]);
      expect(batchReads(), 0);
      expect(listReads(), 0);
    });

    for (final (name, answer) in <(String, Object)>[
      ('its batch', _batch('13', ImportJobStatus.completed, gameId: 'g1')),
      ('no answer', unreachable()),
      ('a refusal', const GamesForbiddenException('403')),
      ('a failure', StateError('boom')),
    ]) {
      testWidgets('a poll still out when the pop-up closes ends quietly, with '
          '$name', (tester) async {
        final request = Completer<ImportBatch>();
        queues();
        remote.onFetchImport = (_) => request.future;
        pick([_catan, _azul]);
        await open(tester, mayChooseExpansions: false);
        await pressImport(tester);
        // Both games read: one request, which stays out.
        await tester.pump(const Duration(seconds: 4));
        expect(batchReads(), 1);

        await close(tester);
        expect(finished, [<ImportPickKey, String>{}]);

        if (answer is ImportBatch) {
          request.complete(answer);
        } else {
          request.completeError(answer);
        }
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 4));
        }

        expect(tester.takeException(), isNull);
        expect(batchReads(), 1);
        expect(listReads(), 0);
        expect(finished, hasLength(1));
      });
    }

    testWidgets('a start still out when the pop-up closes ends quietly', (
      tester,
    ) async {
      final start = Completer<GameImportReceipt>();
      remote
        ..onStartImport = ((_, _) => start.future)
        ..onFetchImports = ((_) async => page);
      pick([_catan]);
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      expect(starts(), hasLength(1));

      await close(tester);
      start.complete(
        const GameImportReceipt(
          batchId: 'b_13',
          jobs: [
            ImportGameJob(
              gatewayId: _gateway,
              externalId: '13',
              jobId: 'j_13',
            ),
          ],
          correlationId: 'c',
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 4));
      }

      expect(tester.takeException(), isNull);
      expect(batchReads(), 0);
      expect(listReads(), 0);
      expect(finished, [<ImportPickKey, String>{}]);
    });

    testWidgets('taken down with the whole tree, it stops the imports and '
        'tells the caller once', (tester) async {
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.running),
      ];
      await open(tester, mayChooseExpansions: false);
      await pressImport(tester);
      await poll(tester);
      expect(batchReads(), 1);

      // No route pops: the navigator goes, and the pop-up with it.
      await tester.pumpWidget(const SizedBox.shrink());
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 4));
      }

      expect(tester.takeException(), isNull);
      expect(batchReads(), 1);
      expect(finished, [
        {_catan.pickKey: 'g_catan'},
      ]);
    });

    testWidgets('a window that changes class mid-import keeps the imports', (
      tester,
    ) async {
      queues();
      pick([_catan, _azul]);
      page = [
        _batch('13', ImportJobStatus.running),
        _batch('230802', ImportJobStatus.running),
      ];
      await open(tester, mayChooseExpansions: false);
      expect(find.byType(BottomSheet), findsOneWidget);
      await pressImport(tester);
      await poll(tester);
      expect(batchReads(), 1);
      final state = tester.state(find.byType(ImportPicksPopup));

      // Widened past the breakpoint, the sheet is redrawn as a dialog.
      tester.view.physicalSize = const Size(1000, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.state(find.byType(ImportPicksPopup)), same(state));
      expect(starts(), hasLength(1), reason: 'nothing started again');
      expect(finished, isEmpty, reason: 'still followed');
      page = [
        _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
        _batch('230802', ImportJobStatus.completed, gameId: 'g_azul'),
      ];
      await poll(tester);
      await tester.pumpAndSettle();
      expect(summaryLabel(tester), '2 games imported.');

      await close(tester);
      expect(finished, [
        {_catan.pickKey: 'g_catan', _azul.pickKey: 'g_azul'},
      ]);
    });

    testWidgets('a router dropping the page under it stops the imports '
        'too', (tester) async {
      useViewSize(tester, const Size(400, 800));
      queues();
      pick([_catan]);
      page = [_batch('13', ImportJobStatus.running)];
      // A pages-driven root navigator, as go_router's is: replacing the page
      // completes it and the pop-up above it, which no PopScope hears.
      final pages = ValueNotifier<List<Page<void>>>([
        MaterialPage<void>(
          key: const ValueKey('search'),
          child: opener(tester, mayChooseExpansions: false),
        ),
      ]);
      addTearDown(pages.dispose);
      await tester.pumpWidget(
        catalogApp(
          const SizedBox.shrink(),
          builder: (context, _) => ValueListenableBuilder(
            valueListenable: pages,
            builder: (context, list, _) =>
                Navigator(pages: list, onDidRemovePage: (_) {}),
          ),
        ),
      );
      await reopen(tester);
      await pressImport(tester);
      await poll(tester);
      expect(batchReads(), 1);

      pages.value = [
        const MaterialPage<void>(
          key: ValueKey('elsewhere'),
          child: Scaffold(body: Text('elsewhere')),
        ),
      ];
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 4));
      }

      expect(find.text('elsewhere'), findsOneWidget);
      expect(find.byType(ImportPicksPopup), findsNothing);
      expect(batchReads(), 1);
      expect(finished, [<ImportPickKey, String>{}]);
    });
  });

  group('layout', () {
    testWidgets('the Import button stays in view down a long list, and the '
        'list scrolls under it', (tester) async {
      expansions(count: 8);
      pick([_catan, _azul, _wingspan]);
      await open(tester, view: const Size(400, 600));

      final position = tester.state<ScrollableState>(body).position;
      expect(position.maxScrollExtent, greaterThan(0));
      final before = tester.getRect(importButton);
      expect(before.bottom, lessThanOrEqualTo(600));

      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(tester.getRect(importButton), before);
      // The last game's last row clears the footer.
      expect(
        tester.getRect(row('266192-8')).bottom,
        lessThanOrEqualTo(tester.getRect(importButton).top),
      );
    });

    testWidgets('in a wide window it is a dialog', (tester) async {
      expansions();
      pick([_catan, _azul]);
      await open(tester, view: const Size(1000, 800));

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester.getSize(find.byType(ImportPicksPopup)).width,
        lessThanOrEqualTo(BgeTokens.standard.contentMaxWidth),
      );
      expect(importLabel(tester), 'Import 2 games');
    });

    testWidgets('at 320dp and twice the text size nothing overflows, '
        'choosing or importing', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      expansions(count: 4);
      queues();
      final games = [
        _game('1', 'Twilight Imperium: Fourth Edition'),
        _game('2', 'Gloomhaven: Jaws of the Lion'),
        for (var n = 3; n <= sectionsOpenUpTo; n++) _game('$n', 'Game $n'),
      ];
      pick(games);
      await open(tester, view: const Size(320, 640));
      await tick(tester, '1-1');
      await tick(tester, '2-3');
      expect(importLabel(tester), 'Import 10 games and 2 expansions');
      expect(tester.takeException(), isNull);
      // The footer never takes more than half the pop-up, so the list keeps
      // at least half.
      double popupHeight() =>
          tester.getSize(find.byType(ImportPicksPopup)).height;
      final position = tester.state<ScrollableState>(body).position;
      expect(
        position.viewportDimension,
        greaterThanOrEqualTo(popupHeight() / 2),
      );

      page = [
        _batch('1', ImportJobStatus.completed, gameId: 'g_1'),
        _batch(
          '2',
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
        for (var n = 3; n <= sectionsOpenUpTo; n++)
          _batch('$n', ImportJobStatus.running),
      ];
      await pressImport(tester);
      await poll(tester);

      expect(tester.takeException(), isNull);
      expect(summaryLabel(tester), 'Importing: 2 of 10 games done');
      expect(
        position.viewportDimension,
        greaterThanOrEqualTo(popupHeight() / 2),
      );
      expect(tester.getRect(summary).bottom, lessThanOrEqualTo(640));

      await close(tester);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('layout of an ended import', () {
    testWidgets('at 320dp and twice the text size, with both buttons, nothing '
        'overflows', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      queues();
      pick([_catan, _azul, _wingspan]);
      page = [
        for (final id in ['13', '230802'])
          _batch(
            id,
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
        _batch('266192', ImportJobStatus.running),
      ];
      await open(
        tester,
        view: const Size(320, 640),
        mayChooseExpansions: false,
      );
      await pressImport(tester);
      await pollUntil(tester, checkAll);
      await tester.pumpAndSettle();

      expect(tryAll, findsOneWidget);
      expect(tester.takeException(), isNull);
      // The footer never takes more than half the pop-up.
      expect(
        tester.state<ScrollableState>(body).position.viewportDimension,
        greaterThanOrEqualTo(
          tester.getSize(find.byType(ImportPicksPopup)).height / 2,
        ),
      );
      await close(tester);
    });
  });

  group('keyboard', () {
    testWidgets('Tab reads the games in order, then Import, and nothing '
        'traps focus', (tester) async {
      final handle = tester.ensureSemantics();
      expansions(count: 1);
      pick([_catan, _azul]);
      await open(tester);

      await expectTraversable(
        tester,
        expectedOrder: [
          'Catan, 1 expansion',
          'Select all expansions of Catan',
          'Expansion 1 of 13\nExpansion',
          'Azul, 1 expansion',
          'Select all expansions of Azul',
          'Expansion 1 of 230802\nExpansion',
          'Import 2 games',
        ],
      );
      handle.dispose();
    });

    testWidgets('folding a section from inside it gives focus to its '
        'heading', (tester) async {
      expansions();
      pick([_catan, _azul]);
      await open(tester);
      final inside = Focus.of(
        tester.element(
          find.descendant(of: row('13-2'), matching: find.byType(Text)).first,
        ),
      )..requestFocus();
      await tester.pump();
      expect(inside.hasPrimaryFocus, isTrue);

      picks.setFolded(_catan.pickKey, folded: true);
      await tester.pumpAndSettle();

      expect(
        Focus.of(
          tester.element(
            find.descendant(
              of: heading(_catan),
              matching: find.text('Catan'),
            ),
          ),
        ).hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets("a checklist's Try again hands focus to its game's "
        'heading (#1047)', (tester) async {
      remote.onFetchExpansions = (_) async => throw unreachable();
      pick([_catan]);
      await open(tester);
      final retry = find.byKey(ExpansionChecklist.retryKey);
      final held = Completer<GameSearchResults>();
      remote.onFetchExpansions = (_) => held.future;
      tester.widget<FilledButton>(retry).focusNode!.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();

      final onHeading = Focus.of(
        tester.element(
          find.descendant(of: heading(_catan), matching: find.text('Catan')),
        ),
      );
      expect(retry, findsNothing);
      expect(onHeading.hasPrimaryFocus, isTrue);
      held.complete(const GameSearchResults());
      await tester.pumpAndSettle();
      expect(onHeading.hasPrimaryFocus, isTrue);
    });

    testWidgets('closed with Escape before Import, focus returns to what '
        'opened it', (tester) async {
      final handle = tester.ensureSemantics();
      expansions();
      pick([_catan]);
      useViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(catalogApp(opener(tester)));

      await expectFocusReturnsAfterDialog(
        tester,
        opener: find.text('open'),
        dismiss: () async {
          expect(find.byType(ImportPicksPopup), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        },
      );
      expect(find.byType(ImportPicksPopup), findsNothing);
      handle.dispose();
    });
  });

  group('accessibility audit', () {
    // ImportPicksPopup, choosing: two games, one folded, one expansion
    // ticked.
    auditScreen(
      'choosing, one section folded',
      pump: (tester, theme) async {
        expansions();
        pick([_catan, _azul]);
        await tester.pumpWidget(catalogApp(opener(tester), theme: theme));
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressHeading(tester, _catan);
        await tick(tester, '230802-1');
        expect(importLabel(tester), 'Import 2 games and 1 expansion');
      },
    );

    // The same pop-up with nothing to choose: the games alone.
    auditScreen(
      'choosing, the games alone',
      pump: (tester, theme) async {
        pick([_catan, _azul, _wingspan]);
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        expect(importLabel(tester), 'Import 3 games');
      },
    );

    // Offline, Import is disabled and says why: WCAG 1.4.3 exempts its
    // dimmed label, which the merged node says is disabled.
    auditScreen(
      'choosing, offline',
      pump: (tester, theme) async {
        final offline = ValueNotifier(true);
        addTearDown(offline.dispose);
        expansions(count: 1);
        pick([_catan]);
        await tester.pumpWidget(
          catalogApp(opener(tester), theme: theme, offline: offline),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        expect(find.text(onlineOnlyCopy), findsOneWidget);
      },
    );

    // Mid-import: the start still out, so the spinners never settle, and no
    // poll's wait outlives the test.
    auditScreen(
      'importing, the start still out',
      settle: false,
      pump: (tester, theme) async {
        final start = Completer<GameImportReceipt>();
        remote.onStartImport = (_, _) => start.future;
        pick([_catan, _azul]);
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressImport(tester);
        expect(summaryLabel(tester), 'Importing: 0 of 2 games done');
        expect(
          find.text('Sending the import to the server…'),
          findsNWidgets(2),
        );
      },
    );

    // Mid-import: one game of the batch done, with Open, while another's job
    // still runs. The second poll is left unanswered, so no poll's wait
    // outlives the test.
    auditScreen(
      'importing, one game done',
      settle: false,
      pump: (tester, theme) async {
        queues();
        pick([_catan, _azul]);
        page = [
          _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
          _batch('230802', ImportJobStatus.running),
        ];
        final answer = remote.onFetchImport!;
        final unanswered = Completer<ImportBatch>();
        var reads = 0;
        remote.onFetchImport = (batchId) =>
            reads++ == 0 ? answer(batchId) : unanswered.future;
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false, onOpen: (_, _) {}),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressImport(tester);
        await poll(tester);
        await poll(tester);
        expect(summaryLabel(tester), 'Importing: 1 of 2 games done');
        expect(find.byKey(GameImportProgress.openKey), findsOneWidget);
        expect(starts(), hasLength(1));
        expect(batchReads(), 2);
      },
    );

    // Ended: one imported, with Open; one failed, with Try again; one
    // imported in part.
    auditScreen(
      'ended, with a failure',
      pump: (tester, theme) async {
        queues();
        pick([_catan, _azul, _wingspan]);
        page = [
          _batch('13', ImportJobStatus.completed, gameId: 'g_catan'),
          _batch(
            '230802',
            ImportJobStatus.failed,
            errorCode: ImportErrorCode.gatewayError,
          ),
          _batch(
            '266192',
            ImportJobStatus.completed,
            gameId: 'g_wingspan',
            others: [_chosen('266192', '266192-1', ImportJobStatus.failed)],
          ),
        ];
        // Tall enough to hold it whole: scrolled, a control half under the
        // list's edge fails Flutter's tap-target check at its clipped size,
        // a limit of the tool (`docs/design/ACCESSIBILITY_AUDIT.md` §3).
        useViewSize(
          tester,
          Size(
            tester.view.physicalSize.width / tester.view.devicePixelRatio,
            3000,
          ),
        );
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false, onOpen: (_, _) {}),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressImport(tester);
        await poll(tester);
        expect(
          summaryLabel(tester),
          '2 games imported, 1 not imported. The import of 1 imported game '
          "didn't finish.",
        );
        expect(
          tester.state<ScrollableState>(body).position.maxScrollExtent,
          0,
          reason: 'the pop-up still scrolls',
        );
      },
    );

    /// Makes the view tall enough to hold the pop-up whole: scrolled, a
    /// control half under the list's edge fails Flutter's tap-target check at
    /// its clipped size, a limit of the tool
    /// (`docs/design/ACCESSIBILITY_AUDIT.md` §3).
    void tall(WidgetTester tester) => useViewSize(
      tester,
      Size(
        tester.view.physicalSize.width / tester.view.devicePixelRatio,
        3000,
      ),
    );

    auditScreen(
      'ended, with Try again and Check again',
      pump: (tester, theme) async {
        queues();
        pick([_catan, _azul, _wingspan]);
        page = [
          for (final id in ['13', '230802'])
            _batch(
              id,
              ImportJobStatus.failed,
              errorCode: ImportErrorCode.gatewayError,
            ),
          _batch('266192', ImportJobStatus.running),
        ];
        tall(tester);
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressImport(tester);
        await pollUntil(tester, checkAll);
        await tester.pumpAndSettle();
        expect(tryAll, findsOneWidget);
      },
    );

    auditScreen(
      'eleven games, folded',
      pump: (tester, theme) async {
        queues();
        final games = [
          for (var n = 0; n <= sectionsOpenUpTo; n++) _game('$n', 'Game $n'),
        ];
        pick(games);
        page = [
          for (final game in games)
            _batch(
              game.hit.externalId,
              ImportJobStatus.completed,
              gameId: 'g_${game.hit.externalId}',
            ),
        ];
        tall(tester);
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressImport(tester);
        await poll(tester);
        await tester.pumpAndSettle();
        expect(summaryLabel(tester), '11 games imported.');
        expect(find.byType(GameImportProgress), findsNothing);
      },
    );

    auditScreen(
      'too many games',
      pump: (tester, theme) async {
        remote.onStartImport = (_, _) async =>
            throw const GamesImportTooLargeException('400', max: 1000);
        pick([_catan, _azul]);
        await tester.pumpWidget(
          catalogApp(
            opener(tester, mayChooseExpansions: false),
            theme: theme,
          ),
        );
      },
      arrange: (tester) async {
        await reopen(tester);
        await pressImport(tester);
        await tester.pumpAndSettle();
        expect(tooMany, findsOneWidget);
      },
    );
  });
}
