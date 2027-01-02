import 'dart:convert';

import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('encodeHomeLayout', () {
    test('gives each entry its id and hidden, with settings nested', () {
      final entries = encodeHomeLayout(
        HomeLayout(const [
          HomeLayoutEntry('core.stats', settings: '{"limit":5}'),
          HomeLayoutEntry('core.newest_games', hidden: true),
        ]),
      );

      expect(entries, [
        {
          'id': 'core.stats',
          'hidden': false,
          'settings': {'limit': 5},
        },
        {'id': 'core.newest_games', 'hidden': true},
      ]);
      // It is JSON as it stands.
      expect(jsonDecode(jsonEncode(entries)), entries);
    });

    test("an entry that wouldn't read back as it was is refused, by name", () {
      // What reading drops or changes: a blank id, an id used before, and
      // settings that aren't the text jsonEncode gives for a value.
      const good = HomeLayoutEntry('core.stats');
      for (final (entries, named) in const [
        ([good, HomeLayoutEntry('  ')], 'blank'),
        ([HomeLayoutEntry('')], 'blank'),
        ([good, HomeLayoutEntry('core.stats', hidden: true)], 'core.stats'),
        ([good, HomeLayoutEntry('plugin.x.y', settings: 'oops')], 'plugin.x.y'),
        ([good, HomeLayoutEntry('plugin.x.y', settings: 'null')], 'plugin.x.y'),
        (
          [good, HomeLayoutEntry('plugin.x.y', settings: '{ "a": 1 }')],
          'plugin.x.y',
        ),
        ([good, HomeLayoutEntry('plugin.x.y', settings: '1e2')], 'plugin.x.y'),
        (
          [good, HomeLayoutEntry('plugin.x.y', settings: '[1e401]')],
          'plugin.x.y',
        ),
      ]) {
        expect(
          () => encodeHomeLayout(HomeLayout(entries)),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.message.toString(),
              'message',
              contains(named),
            ),
          ),
          reason: '$entries',
        );
      }
    });
  });

  group('decodeHomeLayout', () {
    /// What each of [cases] reads as, decoded from JSON text as both an
    /// answer and a stored row are.
    void reads(Map<String, List<HomeLayoutEntry>?> cases) {
      for (final MapEntry(key: json, value: entries) in cases.entries) {
        expect(
          decodeHomeLayout(jsonDecode(json))?.entries,
          entries,
          reason: json,
        );
      }
    }

    const stats = HomeLayoutEntry('core.stats');
    const newest = HomeLayoutEntry('core.newest_games');

    test('no list, or one with no valid entry, is no layout', () {
      reads(const {
        'null': null,
        '{"id":"core.stats"}': null,
        '"core.stats"': null,
        '7': null,
        '[]': null,
        '[{"bad":1}]': null,
      });
    });

    test('an entry that is not an object, or has no id to speak of, is '
        'dropped', () {
      reads(const {
        '[null,42,"s",[],{"id":"core.stats"}]': [stats],
        '[{},{"id":null},{"id":7},{"id":"core.stats"}]': [stats],
        '[{"id":""},{"id":"  "},{"id":"core.stats"}]': [stats],
      });
    });

    test('hidden is read when it is a bool, false when it is absent, and '
        'drops the entry when it is anything else', () {
      reads(const {
        '[{"id":"core.stats"}]': [stats],
        '[{"id":"core.stats","hidden":false}]': [stats],
        '[{"id":"core.stats","hidden":true}]': [
          HomeLayoutEntry('core.stats', hidden: true),
        ],
        '[{"id":"core.stats","hidden":"yes"},{"id":"core.newest_games"}]': [
          newest,
        ],
        '[{"id":"core.stats","hidden":null},{"id":"core.newest_games"}]': [
          newest,
        ],
        '[{"id":"core.stats","hidden":0},{"id":"core.newest_games"}]': [newest],
      });
    });

    test('settings are kept as JSON text, and none when absent or null', () {
      reads(const {
        '[{"id":"a"},{"id":"b","settings":null}]': [
          HomeLayoutEntry('a'),
          HomeLayoutEntry('b'),
        ],
        '[{"id":"a","settings":{"k":[1,"t",null]}}]': [
          HomeLayoutEntry('a', settings: '{"k":[1,"t",null]}'),
        ],
        '[{"id":"a","settings":"text"},{"id":"b","settings":3}]': [
          HomeLayoutEntry('a', settings: '"text"'),
          HomeLayoutEntry('b', settings: '3'),
        ],
      });
    });

    test('the first entry with an id is the one kept', () {
      reads(const {
        '[{"id":"core.stats","hidden":true},{"id":"core.newest_games"},'
            '{"id":"core.stats"}]': [
          HomeLayoutEntry('core.stats', hidden: true),
          newest,
        ],
      });
    });

    test('a dropped entry claims no id', () {
      // jsonDecode reads 1e401 as infinity, which can't be encoded again.
      reads(const {
        '[{"id":"core.stats","settings":[1e401]},{"id":"core.newest_games"},'
            '{"id":"core.stats","hidden":true}]': [
          newest,
          HomeLayoutEntry('core.stats', hidden: true),
        ],
        '[{"id":"core.stats","hidden":"yes"},{"id":"core.stats"}]': [stats],
      });
    });

    test('a section this app does not know is kept', () {
      reads(const {
        '[{"id":"plugin.alice.news.top"},{"id":"core.stats"}]': [
          HomeLayoutEntry('plugin.alice.news.top'),
          stats,
        ],
      });
    });
  });

  test('a layout at the limit comes back whole, in order', () {
    final layout = HomeLayout([
      for (var i = 0; i < HomeLayout.maxEntries; i++)
        HomeLayoutEntry(
          'plugin.alice.news.key-$i',
          hidden: i.isOdd,
          settings: i % 3 == 0 ? '{"count":$i,"title":"Ünïcode $i"}' : null,
        ),
    ]);
    expect(layout.entries, hasLength(100));

    final back = decodeHomeLayout(
      jsonDecode(jsonEncode(encodeHomeLayout(layout))),
    );

    expect(back, layout);
    expect(
      [for (final entry in back!.entries) entry.settings],
      [for (final entry in layout.entries) entry.settings],
    );
  });
}
