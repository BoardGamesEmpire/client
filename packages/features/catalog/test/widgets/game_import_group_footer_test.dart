import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/src/widgets/game_import_group_footer.dart';
import 'package:game_catalog/src/widgets/game_import_group_sections.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

import '../support/catalog_app.dart';
import '../support/fake_games_remote.dart';
import '../support/import_group_harness.dart';

void main() {
  late ImportGroupHarness server;
  late FocusNode summaryFocus;

  setUp(() => server = ImportGroupHarness());

  /// The footer of a group of [count] games, its import started, under its
  /// sections where [sections] says so.
  Future<void> show(
    WidgetTester tester, {
    int count = 3,
    ValueNotifier<bool>? offline,
    Size view = const Size(400, 800),
    bool sections = false,
  }) async {
    useViewSize(tester, view);
    final group = server.groupOf([
      for (var n = 1; n <= count; n++) groupedGame('$n'),
    ]);
    summaryFocus = FocusNode();
    addTearDown(summaryFocus.dispose);
    await tester.pumpWidget(
      catalogApp(
        Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                if (sections)
                  GameImportGroupSections(group: group, onOpen: null),
                GameImportGroupFooter(
                  group: group,
                  summaryFocus: summaryFocus,
                ),
              ],
            ),
          ),
        ),
        offline: offline,
      ),
    );
    group.start();
    await server.settle(tester);
  }

  /// Ends the first batch with a job at each of [statuses], in game order.
  Future<void> answer(
    WidgetTester tester,
    List<ImportJobStatus> statuses,
  ) async {
    server.jobs['batch_${server.ids.length}'] = [
      for (final (i, status) in statuses.indexed) groupJob('${i + 1}', status),
    ];
    await server.poll(tester);
  }

  final summary = find.byKey(GameImportGroupFooter.summaryKey);
  final tryAgain = find.byKey(GameImportGroupFooter.tryAgainKey);
  final checkAgain = find.byKey(GameImportGroupFooter.checkAgainKey);

  String? summaryLabel(WidgetTester tester) => tester
      .widget<Text>(find.descendant(of: summary, matching: find.byType(Text)))
      .data;

  BgeBannerTone tone(WidgetTester tester) => tester
      .widget<BgeInlineBanner>(
        find.descendant(of: summary, matching: find.byType(BgeInlineBanner)),
      )
      .tone;

  const failed = ImportJobStatus.failed;
  const imported = ImportJobStatus.completed;
  const running = ImportJobStatus.running;

  testWidgets('says how many are done while any import runs, then what they '
      'came to, in one live region', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester);

    expect(summaryLabel(tester), 'Importing: 0 of 3 games done');
    expect(tone(tester), BgeBannerTone.info);
    final id = tester.getSemantics(summary).id;

    await answer(tester, [imported, imported, running]);
    expect(summaryLabel(tester), 'Importing: 2 of 3 games done');
    // No button while any import runs.
    expect(tryAgain, findsNothing);
    expect(checkAgain, findsNothing);

    await answer(tester, [imported, imported, imported]);
    expect(summaryLabel(tester), '3 games imported.');
    expect(tone(tester), BgeBannerTone.success);
    expect(tester.getSemantics(summary).id, id);
    expect(
      tester.getSemantics(summary),
      isSemantics(label: '3 games imported.', isLiveRegion: true),
    );
    expect(tryAgain, findsNothing);
    expect(checkAgain, findsNothing);
    handle.dispose();
  });

  testWidgets('one failed game offers no Try again for all', (tester) async {
    await show(tester);
    await answer(tester, [imported, failed, imported]);

    expect(summaryLabel(tester), '2 games imported, 1 not imported.');
    expect(tone(tester), BgeBannerTone.warning);
    expect(tryAgain, findsNothing);
  });

  testWidgets('two failed games offer Try 2 games again, which sends them and '
      'gives focus to the summary', (tester) async {
    await show(tester);
    await answer(tester, [imported, failed, failed]);
    expect(find.text('Try 2 games again'), findsOneWidget);

    await tester.tap(tryAgain);
    await server.settle(tester);

    expect(server.ids, ['corr-1', 'corr-2']);
    expect(
      server.remote.calls,
      contains('startImport(dg_bgg/2,dg_bgg/3 corr-2)'),
    );
    expect(summaryLabel(tester), 'Importing: 1 of 3 games done');
    expect(summaryFocus.hasPrimaryFocus, isTrue);
    expect(tryAgain, findsNothing);
  });

  // Unmoved, focus would fall on another game's Try again, and the next Enter
  // would import a game nobody chose.
  for (final how in ['a screen reader', 'a mouse', 'a finger']) {
    testWidgets("a section's own Try again, pressed by $how while a button "
        'for all has focus, gives focus to the summary', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, sections: true, view: const Size(400, 3000));
      await answer(tester, [failed, failed, failed]);
      Focus.of(
        tester.element(
          find.descendant(of: tryAgain, matching: find.byType(Text)),
        ),
      ).requestFocus();
      await tester.pump();

      final own = find.descendant(
        of: find.byKey(GameImportGroupSections.sectionKey(groupKey('1'))),
        matching: find.byKey(GameImportProgress.tryAgainKey),
      );
      if (how == 'a screen reader') {
        tester.semantics.tap(find.semantics.byLabel('Try again').first);
      } else {
        await tester.tap(
          own,
          kind: how == 'a mouse'
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
      }
      await server.settle(tester);

      expect(tryAgain, findsNothing);
      expect(summaryFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await server.settle(tester);
      expect(server.ids, ['corr-1', 'corr-2']);
      handle.dispose();
    });
  }

  testWidgets('a lost start offers Try again for every game, with the same '
      'id', (tester) async {
    server.refuses(unreachable());
    await show(tester);

    expect(find.text('Try 3 games again'), findsOneWidget);
    await tester.tap(tryAgain);
    await server.settle(tester);

    expect(server.ids, ['corr-1', 'corr-1']);
    expect(summaryFocus.hasPrimaryFocus, isTrue);
    expect(find.text('Try 3 games again'), findsOneWidget);
  });

  testWidgets('a game still running as its polls run out offers Check again, '
      'which polls and gives focus to the summary', (tester) async {
    await show(tester);
    server.jobs['batch_1'] = [
      groupJob('1', imported),
      groupJob('2', running),
      groupJob('3', running),
    ];
    for (var i = 0; i < 200; i++) {
      await server.poll(tester);
    }
    expect(checkAgain, findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);
    expect(tryAgain, findsNothing);
    final reads = server.remote.calls.length;

    await tester.tap(checkAgain);
    await server.settle(tester);

    expect(summaryLabel(tester), 'Importing: 1 of 3 games done');
    expect(summaryFocus.hasPrimaryFocus, isTrue);
    expect(checkAgain, findsNothing);
    await server.poll(tester);
    expect(server.remote.calls.skip(reads), contains('fetchImport(batch_1)'));
    expect(server.ids, ['corr-1'], reason: 'no start');
  });

  testWidgets('offline, Try again is disabled and says why, and Check again '
      'still polls', (tester) async {
    final handle = tester.ensureSemantics();
    final offline = ValueNotifier(false);
    addTearDown(offline.dispose);
    await show(tester, offline: offline);
    server.jobs['batch_1'] = [
      groupJob('1', failed),
      groupJob('2', failed),
      groupJob('3', running),
    ];
    for (var i = 0; i < 200; i++) {
      await server.poll(tester);
    }
    offline.value = true;
    await tester.pumpAndSettle();

    final node = tester.getSemantics(tryAgain).getSemanticsData();
    expect(node.flagsCollection.isEnabled, Tristate.isFalse);
    expect(node.hint, onlineOnlyCopy);
    expect(find.text(onlineOnlyCopy), findsOneWidget);
    expect(
      tester
          .getSemantics(checkAgain)
          .getSemanticsData()
          .flagsCollection
          .isEnabled,
      Tristate.isTrue,
    );
    handle.dispose();
  });

  testWidgets('at 320dp and twice the text size, both buttons overflow '
      'nothing', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, view: const Size(320, 640));
    server.jobs['batch_1'] = [
      groupJob('1', failed),
      groupJob('2', failed),
      groupJob('3', running),
    ];
    for (var i = 0; i < 200; i++) {
      await server.poll(tester);
    }
    await tester.pumpAndSettle();

    expect(tryAgain, findsOneWidget);
    expect(checkAgain, findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final button in [tryAgain, checkAgain]) {
      final rect = tester.getRect(button);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
    }
  });

  testWidgets('a group refused for too many games offers nothing', (
    tester,
  ) async {
    server.refuses(const GamesImportTooLargeException('400', max: 1000));
    await show(tester);

    expect(tryAgain, findsNothing);
    expect(checkAgain, findsNothing);
  });
}
