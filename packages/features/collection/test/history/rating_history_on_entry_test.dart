import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:bge_test_support/analytics.dart';
import 'package:bge_test_support/session.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/fake_copies.dart';
import '../support/list_items.dart';

class _MockRepository extends Mock implements GameCollectionRepository {}

class _MockSender extends Mock implements SyncOperationSender {}

const _notSynced = 'Rating history appears once this game has synced.';

/// Pins "Rating history" on a collection entry's page (#1134): under the
/// rating, it opens the history; for a game the server doesn't have yet it is
/// unavailable, says why, and opens nothing.
void main() {
  late _MockRepository repository;
  late StreamController<GameCollectionListItem?> watch;
  late FakeCopies copies;
  late List<String> opened;

  setUp(() {
    repository = _MockRepository();
    watch = StreamController<GameCollectionListItem?>.broadcast();
    copies = FakeCopies();
    opened = [];
    when(
      () => repository.watchCollectionListItem('gc_1'),
    ).thenAnswer((_) => watch.stream);
    when(
      () => repository.watchCopies('gc_1'),
    ).thenAnswer((_) => copies.watch());
    when(() => repository.reconciledCollectionEntryId(any())).thenReturn(null);
    when(() => repository.reconciledCopyId(any())).thenReturn(null);
  });

  tearDown(() {
    unawaited(watch.close());
    unawaited(copies.close());
  });

  Widget app({ThemeData? theme, bool offers = true}) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: GameCollectionLocalizations.localizationsDelegates,
    supportedLocales: GameCollectionLocalizations.supportedLocales,
    home: CollectionEntryScreen(
      repository: repository,
      sender: _MockSender(),
      session: FakeSessionLease(),
      entryId: 'gc_1',
      onOpenRatingHistory: offers ? (_, id) => opened.add(id) : null,
      analytics: noAnalytics,
    ),
  );

  Future<void> show(
    WidgetTester tester,
    GameCollectionListItem item, {
    ThemeData? theme,
    bool offers = true,
  }) async {
    copies.add(const [CollectionCopy(id: 'owned')]);
    await tester.pumpWidget(app(theme: theme, offers: offers));
    watch.add(item);
    await tester.pumpAndSettle();
  }

  Finder button() => find.byKey(CollectionEntryScreen.ratingHistoryKey);

  testWidgets('sits under the rating, and opens the history of the entry', (
    tester,
  ) async {
    await show(tester, listItem('gc_1', rating: 7));

    expect(
      tester.getTopLeft(button()).dy,
      greaterThan(tester.getTopLeft(find.text('7/10')).dy),
    );
    await tester.ensureVisible(button());
    await tester.pumpAndSettle();
    await tester.tap(button());
    await tester.pumpAndSettle();

    expect(opened, ['gc_1']);
  });

  // The page it opens is there a frame later, to a router's push.
  testWidgets('opens one history, though pressed again in the frame, and '
      'opens it again the next time where it opened nothing', (tester) async {
    await show(tester, listItem('gc_1', rating: 7));
    await tester.ensureVisible(button());
    await tester.pumpAndSettle();

    await tester.tap(button());
    await tester.tap(button());
    expect(opened, ['gc_1']);

    await tester.pump();
    await tester.tap(button());
    expect(opened, ['gc_1', 'gc_1']);
  });

  testWidgets("a game the server doesn't have yet says why it is "
      'unavailable, and opens nothing', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, listItem('gc_1', isLocalOnly: true));

    expect(find.text(_notSynced), findsOneWidget);
    final node = tester.getSemantics(button()).getSemanticsData();
    expect(node.label, 'Rating history');
    expect(node.hint, _notSynced);
    expect(node.flagsCollection.isEnabled, Tristate.isFalse);

    await tester.ensureVisible(button());
    await tester.pumpAndSettle();
    await tester.tap(button());
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    semantics.dispose();
  });

  // Disabled rather than held, since no press of its own made it unavailable
  // (#1191): it takes no focus, and is the same control once the game syncs.
  testWidgets('Rating history while local-only is disabled with its hint and '
      'keeps its place', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, listItem('gc_1', isLocalOnly: true));
    final element = tester.element(button());

    expect(
      tester.getSemantics(button()),
      isSemantics(
        label: 'Rating history',
        hint: _notSynced,
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        isFocusable: false,
        hasTapAction: false,
      ),
    );
    expect(
      Focus.of(tester.element(find.text('Rating history'))).canRequestFocus,
      isFalse,
    );

    watch.add(listItem('gc_1'));
    await tester.pumpAndSettle();
    expect(tester.element(button()), same(element));
    expect(find.text(_notSynced), findsNothing);
    expect(
      tester.getSemantics(button()),
      isSemantics(
        label: 'Rating history',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
      ),
    );
    await tester.ensureVisible(button());
    await tester.pumpAndSettle();
    await tester.tap(button());
    await tester.pumpAndSettle();
    expect(opened, ['gc_1']);
    semantics.dispose();
  });

  testWidgets('is not offered where there is none to open', (tester) async {
    await show(tester, listItem('gc_1'), offers: false);

    expect(button(), findsNothing);
  });

  group('accessibility audit', () {
    for (final (description, item) in [
      ('with Rating history', listItem('gc_1', rating: 7)),
      (
        "with Rating history, a game the server doesn't have yet",
        listItem('gc_1', isLocalOnly: true),
      ),
    ]) {
      auditScreen(
        'CollectionEntryScreen, $description',
        pump: (tester, theme) => show(tester, item, theme: theme),
      );
    }
  });
}
