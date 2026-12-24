import 'dart:ui' show Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:game_catalog/src/widgets/catalog_fold_section.dart';
import 'package:game_catalog/src/widgets/game_import_group_sections.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/catalog_app.dart';
import '../support/fake_games_remote.dart';
import '../support/import_group_harness.dart';

void main() {
  late ImportGroupHarness server;
  late List<String> opened;

  setUp(() {
    server = ImportGroupHarness();
    opened = [];
  });

  /// The sections of a group of [games], its import started.
  Future<void> show(
    WidgetTester tester,
    List<GroupedGame> games, {
    bool opens = true,
    bool start = true,
  }) async {
    useViewSize(tester, const Size(400, 3000));
    final group = server.groupOf(games);
    await tester.pumpWidget(
      catalogApp(
        Scaffold(
          body: SingleChildScrollView(
            child: GameImportGroupSections(
              group: group,
              onOpen: opens ? (_, gameId) => opened.add(gameId) : null,
            ),
          ),
        ),
      ),
    );
    if (start) group.start();
    await server.settle(tester);
  }

  Finder section(String id, {String gateway = groupGateway}) => find.byKey(
    GameImportGroupSections.sectionKey(groupKey(id, gateway: gateway)),
  );

  Finder heading(String id) => find.descendant(
    of: section(id),
    matching: find.byKey(CatalogFoldSection.headingKey),
  );

  Finder progress(String id) => find.descendant(
    of: section(id),
    matching: find.byType(GameImportProgress),
  );

  /// What a screen reader says for [id]'s heading: its title, and, folded,
  /// where its import stands.
  String said(WidgetTester tester, String id) =>
      tester.getSemantics(heading(id)).getSemanticsData().label;

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await server.settle(tester);
  }

  List<GroupedGame> games(int count) => [
    for (var n = 1; n <= count; n++) groupedGame('$n'),
  ];

  testWidgets('a section for each game, in order, each its own progress, '
      'quiet, opening nothing by itself', (tester) async {
    await show(tester, games(2));
    server.jobs['batch_1'] = [
      groupJob('1', ImportJobStatus.completed),
      groupJob('2', ImportJobStatus.running),
    ];
    await server.poll(tester);

    expect(
      tester.getTopLeft(section('1')).dy,
      lessThan(tester.getTopLeft(section('2')).dy),
    );
    for (final id in ['1', '2']) {
      final widget = tester.widget<GameImportProgress>(progress(id));
      expect(widget.requestedTitle, 'Game $id');
      expect(widget.announce, isFalse);
      expect(widget.reveal, isFalse);
      expect(widget.openWhenImported, isFalse);
      expect(widget.offersCheckAgain, isFalse);
      expect(widget.offersTryAgain, isTrue);
    }
    expect(opened, isEmpty);

    await press(tester, find.byKey(GameImportProgress.openKey));
    expect(opened, ['g_1']);
  });

  testWidgets('with nothing to open a game, none offers Open', (tester) async {
    await show(tester, games(1), opens: false);
    server.jobs['batch_1'] = [groupJob('1', ImportJobStatus.completed)];
    await server.poll(tester);

    expect(find.byKey(GameImportProgress.openKey), findsNothing);
  });

  testWidgets('ten games start unfolded, with no line under their headings', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await show(tester, games(10));

    expect(find.byType(GameImportProgress), findsNWidgets(10));
    expect(said(tester, '1'), 'Game 1');
    handle.dispose();
  });

  testWidgets('eleven start folded, each heading saying its stage', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await show(tester, games(11), start: false);
    expect(find.byType(GameImportProgress), findsNothing);
    for (var n = 1; n <= 11; n++) {
      expect(
        tester
            .getSemantics(heading('$n'))
            .getSemanticsData()
            .flagsCollection
            .isExpanded,
        Tristate.isFalse,
      );
    }

    server.group.start();
    await server.settle(tester);
    expect(said(tester, '1'), 'Game 1\nWaiting');

    server.jobs['batch_1'] = [
      groupJob('1', ImportJobStatus.pending),
      groupJob('2', ImportJobStatus.running),
      groupJob('3', ImportJobStatus.completed),
      groupJob('4', ImportJobStatus.failed),
      groupJob('5', ImportJobStatus.cancelled),
      groupJob('6', ImportJobStatus.completed),
      groupExpansionJob('61', '6', ImportJobStatus.failed),
      groupJob('7', ImportJobStatus.completed),
      groupExpansionJob('71', '7', ImportJobStatus.running),
      for (var n = 8; n <= 11; n++) groupJob('$n', ImportJobStatus.completed),
    ];
    await server.poll(tester);

    expect(said(tester, '1'), 'Game 1\nWaiting');
    expect(said(tester, '2'), 'Game 2\nImporting');
    expect(said(tester, '3'), 'Game 3\nImported');
    expect(said(tester, '4'), 'Game 4\nFailed');
    expect(said(tester, '5'), 'Game 5\nCancelled');
    expect(said(tester, '6'), 'Game 6\nImported in part');
    // Drawn as well as spoken.
    expect(
      find.descendant(
        of: section('6'),
        matching: find.text('Imported in part'),
      ),
      findsOneWidget,
    );

    // Its polls run out, game 7 with its expansion still running.
    for (var i = 0; i < 200; i++) {
      await server.poll(tester);
    }
    expect(said(tester, '7'), 'Game 7\nStill importing');

    await press(tester, heading('6'));
    expect(progress('6'), findsOneWidget);
    expect(said(tester, '6'), 'Game 6');

    await press(tester, heading('6'));
    expect(progress('6'), findsNothing);
    expect(said(tester, '6'), 'Game 6\nImported in part');
    handle.dispose();
  });

  testWidgets('two DataGateways sharing an External ID keep their own titles', (
    tester,
  ) async {
    await show(tester, [
      groupedGame(
        '1',
        title: 'Catan',
        expansions: ['9'],
        titles: {'9': 'Catan: Seafarers'},
      ),
      groupedGame(
        '1',
        gateway: 'dg_other',
        title: 'Azul',
        expansions: ['9'],
        titles: {'9': 'Azul: Summer Pavilion'},
      ),
    ]);
    server.jobs['batch_1'] = [
      groupJob('1', ImportJobStatus.running, expansions: ['9']),
      groupExpansionJob('9', '1', ImportJobStatus.running),
      groupJob(
        '1',
        ImportJobStatus.running,
        gateway: 'dg_other',
        expansions: ['9'],
      ),
      groupExpansionJob(
        '9',
        '1',
        ImportJobStatus.running,
        gateway: 'dg_other',
      ),
    ];
    await server.poll(tester);

    Finder within(String gateway, String text) => find.descendant(
      of: section('1', gateway: gateway),
      matching: find.text(text),
    );
    expect(within(groupGateway, 'Catan: Seafarers'), findsOneWidget);
    expect(within(groupGateway, 'Azul: Summer Pavilion'), findsNothing);
    expect(within('dg_other', 'Azul: Summer Pavilion'), findsOneWidget);
  });

  testWidgets('a lost start of several games leaves none offering Try again, '
      'and a single game keeps its own', (tester) async {
    server.refuses(unreachable());
    await show(tester, games(2));

    expect(find.byType(GameImportProgress), findsNWidgets(2));
    expect(find.byKey(GameImportProgress.tryAgainKey), findsNothing);
  });

  testWidgets("one game's lost start keeps its own Try again", (tester) async {
    server.refuses(unreachable());
    await show(tester, games(1));

    expect(find.byKey(GameImportProgress.tryAgainKey), findsOneWidget);
  });

  // Folded, the section's progress is not there to see its retry fail, and to
  // forget the press.
  testWidgets('a retry that failed while its section was folded leaves no '
      'inert Try again once all are tried again', (tester) async {
    List<ImportJob> failed(List<String> ids) => [
      for (final id in ids)
        groupJob(
          id,
          ImportJobStatus.failed,
          errorCode: ImportErrorCode.gatewayError,
        ),
    ];
    await show(tester, games(2));
    server.jobs['batch_1'] = failed(['1', '2']);
    await server.poll(tester);

    await press(
      tester,
      find.descendant(
        of: section('1'),
        matching: find.byKey(GameImportProgress.tryAgainKey),
      ),
    );
    await press(tester, heading('1'));
    server.jobs['batch_2'] = failed(['1']);
    await server.poll(tester);
    server.group.tryAgainAll();
    await server.settle(tester);
    await press(tester, heading('1'));

    expect(progress('1'), findsOneWidget);
    expect(find.byKey(GameImportProgress.tryAgainKey), findsNothing);
  });

  testWidgets('a folded section stays folded through the group taking another '
      'press', (tester) async {
    server.refuses(const GamesRemotePermanentException('500'));
    await show(tester, games(2));
    await press(tester, heading('1'));
    expect(progress('1'), findsNothing);

    server.queues();
    server.group.tryAgainAll();
    await server.settle(tester);

    expect(progress('1'), findsNothing);
    expect(progress('2'), findsOneWidget);
  });
}
