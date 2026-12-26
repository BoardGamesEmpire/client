import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/people/user_collection_row.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_user_collection_remote.dart';

Widget _app(Widget child) => MaterialApp(
  theme: BgeTheme.light(),
  localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
  supportedLocales: GameCollectionLocalizations.supportedLocales,
  home: BgePage(child: child),
);

/// Pins one entry of another person's collection (#540): what it says, and
/// that it is read-only.
void main() {
  final entry = userEntry(
    'w',
    title: 'Wingspan',
    subtitle: 'Asia',
    copies: const [
      CollectionCopy(
        id: 'c1',
        release: CopyRelease(
          id: 'r1',
          editionName: 'Second printing',
          releaseYear: 2020,
        ),
        condition: GameCondition.likeNew,
      ),
      CollectionCopy(id: 'c2', condition: GameCondition.good),
      CollectionCopy(id: 'c3'),
    ],
  );

  testWidgets("row reads its copies' edition and condition", (tester) async {
    await tester.pumpWidget(_app(UserCollectionRow(item: entry)));

    expect(find.text('Wingspan: Asia'), findsOneWidget);
    expect(find.text('Board game · Physical · 3 copies'), findsOneWidget);
    expect(find.text('Second printing (2020) · Like new'), findsOneWidget);
    expect(find.text('Good'), findsOneWidget);
    // The copy with neither is counted, and has no line.
    expect(find.byType(BgeThumbnail), findsOneWidget);
  });

  testWidgets('row is one read-only semantics node', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(UserCollectionRow(item: entry)));

    final node = tester.getSemantics(
      find.descendant(
        of: find.byType(UserCollectionRow),
        matching: find.byType(MergeSemantics),
      ),
    );
    expect(node.label, contains('Wingspan: Asia'));
    expect(node.label, contains('Board game, Physical, 3 copies'));
    expect(node.label, contains('Second printing (2020), Like new'));
    // Read-only: nothing to tap, and no focus to take.
    final data = node.getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    expect(data.flagsCollection.isButton, isFalse);
    handle.dispose();
  });

  testWidgets('a favourite carries a heart', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(UserCollectionRow(item: userEntry('f', favorite: true))),
    );

    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(
      tester
          .getSemantics(
            find.descendant(
              of: find.byType(UserCollectionRow),
              matching: find.byType(MergeSemantics),
            ),
          )
          .label,
      contains('Favorite'),
    );
    handle.dispose();
  });

  for (final favorite in [false, null]) {
    testWidgets("a row that isn't a favourite has no heart ($favorite)", (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(UserCollectionRow(item: userEntry('f', favorite: favorite))),
      );

      expect(find.byIcon(Icons.favorite), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('Favorite')),
        findsNothing,
      );
      handle.dispose();
    });
  }

  testWidgets('row fits at 320dp and 200% text', (tester) async {
    useViewSize(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      _app(
        UserCollectionRow(
          item: userEntry(
            'x',
            title: 'A Very Long Title For A Game That Will Wrap Many Times',
            favorite: true,
            copies: const [
              CollectionCopy(
                id: 'c1',
                release: CopyRelease(
                  id: 'r1',
                  editionName: 'Collector Deluxe Anniversary Edition',
                  releaseYear: 2024,
                ),
                condition: GameCondition.veryGood,
              ),
            ],
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
  });
}
