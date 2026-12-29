import 'package:di/di.dart' show LocalClockService;
import 'package:drift_storage/drift_storage.dart';
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

const _userId = 'user-abc';

/// Over the real repository: the sections of your own profile each listen to
/// the collection for themselves, and only one of them has a Try again. They
/// come back together because Drift gives equal queries one read (#1546),
/// which a fake with a stream per listener can't show.
void main() {
  late ServerDatabase db;
  late GameCollectionRepositoryImpl collection;

  setUp(() async {
    db = inMemoryServerDatabase();
    final games = GameRepositoryImpl(db, userId: _userId);
    collection = GameCollectionRepositoryImpl(
      db: db,
      syncQueue: SyncQueueRepositoryImpl(
        db,
        const LocalClockService(),
        userId: _userId,
      ),
      games: games,
      currentUserId: _userId,
      clock: const LocalClockService(),
    );
    await games.cachePlatformGameSummaries([
      const PlatformGameSummary(
        id: 'pg-1',
        platformId: 'plat-1',
        platformName: 'Tabletop',
        game: GameSummary(id: 'g-1', title: 'Game 1'),
      ),
    ]);
    await collection.mergeFromServer([
      CollectionEntrySnapshot(
        entry: GameCollection(
          id: 'gc-1',
          userId: _userId,
          platformGameId: 'pg-1',
          medium: GameMedium.physical,
          quantity: 1,
          favorite: true,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        copies: const [CollectionCopy(id: 'copy-1')],
      ),
    ], removalsSince: await collection.removalMark());
  });

  tearDown(() => db.close());

  testWidgets('Try again brings back the stats and the favorites too', (
    tester,
  ) async {
    // Lets the database answer, then draws what it said.
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      // Runs the timer Drift lets a read go on, which its close waits for.
      await tester.pump(const Duration(milliseconds: 1));
    }

    // Makes the read fail. Neither statement tells Drift that a table
    // changed, so nothing but the retry reads again.
    await tester.runAsync(
      () => db.customStatement('ALTER TABLE games RENAME TO games_away'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: BgeTheme.light(),
        localizationsDelegates:
            GameCollectionLocalizations.localizationsDelegates,
        supportedLocales: GameCollectionLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                OwnCollectionStats(repository: collection),
                OwnFavoritesSection(repository: collection, onOpen: (_, _) {}),
                OwnCollectionSection(
                  repository: collection,
                  onOpen: (_, _) {},
                  onSeeAll: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await settle();
    expect(find.byKey(OwnCollectionSection.retryKey), findsOneWidget);
    expect(find.byKey(OwnCollectionStats.countKey), findsNothing);
    expect(find.byKey(OwnFavoritesSection.headingKey), findsNothing);

    await tester.runAsync(
      () => db.customStatement('ALTER TABLE games_away RENAME TO games'),
    );
    await settle();
    expect(
      find.byKey(OwnCollectionSection.retryKey),
      findsOneWidget,
      reason: 'the repair alone reads nothing again',
    );

    await tester.tap(find.byKey(OwnCollectionSection.retryKey));
    await settle();

    expect(find.byKey(OwnCollectionSection.rowKey('g-1')), findsOneWidget);
    expect(find.byKey(OwnFavoritesSection.rowKey('g-1')), findsOneWidget);
    expect(find.byKey(OwnCollectionStats.countKey), findsOneWidget);

    // Unmounted while the database is open, so that no read outlives it.
    await tester.pumpWidget(const SizedBox());
    await settle();
  });
}
