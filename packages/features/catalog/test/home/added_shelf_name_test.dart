import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:models/domain.dart';

/// What a shelf the user added is called (#1481).
void main() {
  late GameCatalogLocalizations l10n;

  setUpAll(() async {
    l10n = await GameCatalogLocalizations.delegate.load(const Locale('en'));
  });

  String? name(
    HomeShelfSource? source, {
    String? title,
    int? players,
    int? maxMinutes,
  }) => addedShelfName(
    l10n,
    HomeShelfSettings(
      source: source,
      title: title,
      players: players,
      maxMinutes: maxMinutes,
    ),
  );

  test('each source has its name', () {
    expect(
      [for (final source in HomeShelfSource.values) name(source)],
      [
        'Random games',
        'Random from my households',
        'Recently added to my collection',
        'Random from my collection',
        'Owned but not rated',
        'My top rated',
      ],
    );
  });

  test("the user's title is the name", () {
    for (final source in HomeShelfSource.values) {
      expect(name(source, title: 'Tonight', players: 4), 'Tonight');
    }
  });

  test('with no source there is no name, titled or not', () {
    expect(name(null), isNull);
    expect(name(null, title: 'Tonight'), isNull);
  });

  test('a narrowed random draw from the collection says how', () {
    const source = HomeShelfSource.collectionRandom;

    expect(name(source, players: 4), 'Random from my collection: 4 players');
    expect(name(source, players: 1), 'Random from my collection: 1 player');
    expect(
      name(source, maxMinutes: 60),
      'Random from my collection: up to 60 min',
    );
    expect(
      name(source, players: 4, maxMinutes: 60),
      'Random from my collection: 4 players, up to 60 min',
    );
    expect(
      name(source, maxMinutes: 240),
      'Random from my collection: up to 240 min',
    );
  });

  test("no other source says what it doesn't narrow by", () {
    expect(
      name(HomeShelfSource.collectionRecent, players: 4, maxMinutes: 60),
      'Recently added to my collection',
    );
  });
}
