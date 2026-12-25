import 'dart:convert';

import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('HomeShelfSettings (#1480)', () {
    test('no settings read as the default count, 10', () {
      expect(HomeShelfSettings.parse(null).count, 10);
      expect(const HomeShelfSettings().count, 10);
      expect(HomeShelfSettings.counts, [5, 10, 15, 20]);
    });

    for (final count in HomeShelfSettings.counts) {
      test('a saved count of $count reads as $count', () {
        expect(HomeShelfSettings.parse('{"count":$count}').count, count);
      });
    }

    for (final unreadable in [
      '{"count":7}',
      '{"count":"15"}',
      '{"count":15.5}',
      '{"count":null}',
      '{"count":[15]}',
      '{}',
      '[1]',
      '15',
      'null',
      'nope',
      '',
    ]) {
      test('settings of "$unreadable" read as the default count', () {
        expect(HomeShelfSettings.parse(unreadable).count, 10);
      });
    }

    test('writing keeps every key it does not know', () {
      final written = const HomeShelfSettings(
        count: 20,
      ).writeOver('{"x":{"y":1},"count":5}');

      expect(jsonDecode(written), {
        'x': {'y': 1},
        'count': 20,
      });
    });

    for (final over in [null, '[1]', 'nope', 'null']) {
      test('writing over $over, which is no object, replaces it', () {
        final written = const HomeShelfSettings(count: 20).writeOver(over);

        expect(jsonDecode(written), {'count': 20});
      });
    }

    test('writes the text jsonEncode gives, which a repository requires', () {
      for (final over in [null, '{ "x" : 1.50,\n"count": 5 }']) {
        final written = const HomeShelfSettings(count: 15).writeOver(over);

        expect(written, jsonEncode(jsonDecode(written)));
      }
    });

    test('equal by value', () {
      final a = HomeShelfSettings.parse('{"count":15,"x":1}');
      final b = HomeShelfSettings.parse('{"count":15}');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(const HomeShelfSettings()));
    });
  });

  group('HomeShelfSettings of an added shelf (#1481)', () {
    const sources = {
      HomeShelfSource.serverRandom: 'server_random',
      HomeShelfSource.householdsRandom: 'households_random',
      HomeShelfSource.collectionRecent: 'collection_recent',
      HomeShelfSource.collectionRandom: 'collection_random',
      HomeShelfSource.collectionUnrated: 'collection_unrated',
      HomeShelfSource.collectionTopRated: 'collection_top_rated',
    };

    Object? written(HomeShelfSettings settings, [String? over]) =>
        jsonDecode(settings.writeOver(over));

    test('every source has its wire name, and is read back from it', () {
      expect(HomeShelfSource.values, sources.keys.toList());
      for (final MapEntry(key: source, value: wire) in sources.entries) {
        expect(source.wire, wire);
        expect(HomeShelfSettings.parse('{"shows":"$wire"}').source, source);
      }
    });

    test('the random sources and the ones that read the collection', () {
      expect(HomeShelfSource.values.where((source) => source.isRandom), [
        HomeShelfSource.serverRandom,
        HomeShelfSource.householdsRandom,
        HomeShelfSource.collectionRandom,
      ]);
      expect(HomeShelfSource.values.where((source) => source.readsCollection), [
        HomeShelfSource.collectionRecent,
        HomeShelfSource.collectionRandom,
        HomeShelfSource.collectionUnrated,
        HomeShelfSource.collectionTopRated,
      ]);
    });

    test('every key is read', () {
      final settings = HomeShelfSettings.parse(
        '{"count":15,"shows":"collection_random","title":"Tonight",'
        '"players":4,"maxMinutes":60}',
      );

      expect(settings.count, 15);
      expect(settings.source, HomeShelfSource.collectionRandom);
      expect(settings.title, 'Tonight');
      expect(settings.players, 4);
      expect(settings.maxMinutes, 60);
    });

    for (final unreadable in [
      null,
      'nope',
      '[1]',
      '{}',
      '{"shows":"wishlist","title":7,"players":0,"maxMinutes":-1}',
      '{"shows":3,"title":["x"],"players":"4","maxMinutes":1.5}',
      '{"shows":null,"title":null,"players":1e401,"maxMinutes":1e401}',
    ]) {
      test('"$unreadable" reads no source, title, players or minutes', () {
        final settings = HomeShelfSettings.parse(unreadable);

        expect(settings.source, isNull);
        expect(settings.title, isNull);
        expect(settings.players, isNull);
        expect(settings.maxMinutes, isNull);
      });
    }

    test('a whole number written with a point is read, as on the web', () {
      final settings = HomeShelfSettings.parse(
        '{"players":4.0,"maxMinutes":60.0}',
      );

      expect(settings.players, 4);
      expect(settings.maxMinutes, 60);
    });

    for (final (stored, title) in [
      ('"  Tonight  "', 'Tonight'),
      ('"   "', null),
      ('""', null),
      // NUL and a surrogate with no partner are removed, a pair is kept.
      (r'"a\u0000b\ud800c\udc00d"', 'abcd'),
      (r'"\ud83c\udfb2"', '\u{1F3B2}'),
      (r'" \u0000 "', null),
    ]) {
      test('a stored title of $stored reads as $title', () {
        expect(
          HomeShelfSettings.parse(
            '{"shows":"server_random","title":$stored}',
          ).title,
          title,
        );
      });
    }

    test('writing applies the same title rule', () {
      final title = 'a${String.fromCharCodes(const [0, 0xd800])}b ';

      expect(
        written(
          HomeShelfSettings(
            source: HomeShelfSource.serverRandom,
            title: ' $title',
          ),
        ),
        {'count': 10, 'shows': 'server_random', 'title': 'ab'},
      );
      expect(
        written(
          const HomeShelfSettings(
            source: HomeShelfSource.serverRandom,
            title: '   ',
          ),
          '{"title":"Old"}',
        ),
        {'count': 10, 'shows': 'server_random'},
      );
    });

    test('with no source, writing changes the count alone', () {
      final over = jsonEncode({
        'count': 5,
        'shows': 'x',
        'title': ' T ',
        'players': 4,
        'maxMinutes': 60,
        'z': 1,
      });

      expect(written(const HomeShelfSettings(count: 20), over), {
        'count': 20,
        'shows': 'x',
        'title': ' T ',
        'players': 4,
        'maxMinutes': 60,
        'z': 1,
      });
    });

    test('with a source, writing sets every key and keeps unknown ones', () {
      expect(
        written(
          const HomeShelfSettings(
            count: 5,
            source: HomeShelfSource.collectionRandom,
            title: 'Tonight',
            players: 4,
            maxMinutes: 60,
          ),
          '{"z":{"y":1},"shows":"wishlist","players":2}',
        ),
        {
          'z': {'y': 1},
          'count': 5,
          'shows': 'collection_random',
          'title': 'Tonight',
          'players': 4,
          'maxMinutes': 60,
        },
      );
    });

    test('with a source, a title, players and minutes that are not set are '
        'dropped', () {
      expect(
        written(
          const HomeShelfSettings(source: HomeShelfSource.collectionRandom),
          '{"title":"Old","players":2,"maxMinutes":30,"z":1}',
        ),
        {'count': 10, 'shows': 'collection_random', 'z': 1},
      );
    });

    for (final source in HomeShelfSource.values) {
      if (source == HomeShelfSource.collectionRandom) continue;
      test('players and minutes are dropped from ${source.wire}', () {
        expect(
          written(
            HomeShelfSettings(source: source, players: 4, maxMinutes: 60),
            '{"players":2,"maxMinutes":30}',
          ),
          {'count': 10, 'shows': source.wire},
        );
      });
    }

    test('settings that differ in one value are not equal', () {
      const base = HomeShelfSettings(
        source: HomeShelfSource.collectionRandom,
        title: 'a',
        players: 2,
        maxMinutes: 30,
      );
      const others = [
        HomeShelfSettings(
          source: HomeShelfSource.collectionRecent,
          title: 'a',
          players: 2,
          maxMinutes: 30,
        ),
        HomeShelfSettings(
          source: HomeShelfSource.collectionRandom,
          title: 'b',
          players: 2,
          maxMinutes: 30,
        ),
        HomeShelfSettings(
          source: HomeShelfSource.collectionRandom,
          title: 'a',
          players: 3,
          maxMinutes: 30,
        ),
        HomeShelfSettings(
          source: HomeShelfSource.collectionRandom,
          title: 'a',
          players: 2,
          maxMinutes: 60,
        ),
      ];

      for (final other in others) {
        expect(other, isNot(base));
      }
      final same = HomeShelfSettings.parse(base.writeOver(null));
      expect(same, base);
      expect(same.hashCode, base.hashCode);
    });

    for (final character in ['"', r'\', '\u{1F3B2}', '\u0001']) {
      test('the longest title of ${jsonEncode(character)}, with every key set, '
          'fits the 1024 bytes the server takes', () {
        final settings = HomeShelfSettings(
          count: 20,
          source: HomeShelfSource.collectionRandom,
          title: character * HomeShelfSettings.maxTitleLength,
          players: 10,
          maxMinutes: 240,
        );

        expect(HomeShelfSettings.maxTitleLength, 60);
        expect(
          utf8.encode(settings.writeOver(null)).length,
          lessThan(1024),
        );
      });
    }
  });
}
