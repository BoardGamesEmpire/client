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

  group('accessibility audit', () {
    auditScreen(
      'shelf settings',
      build: (theme) => host(const HomeShelfSettings(), theme: theme),
      arrange: (tester) => tester.tap(find.byKey(_openKey)),
    );
  });
}
