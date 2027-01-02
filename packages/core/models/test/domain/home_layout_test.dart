import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('HomeLayoutEntry', () {
    test('entries with the same three fields are equal', () {
      const a = HomeLayoutEntry('core.stats', hidden: true, settings: '{}');
      const b = HomeLayoutEntry('core.stats', hidden: true, settings: '{}');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('a different id, hidden or settings breaks equality', () {
      const base = HomeLayoutEntry('core.stats', settings: '{}');

      expect(base, isNot(const HomeLayoutEntry('core.newest_games')));
      expect(
        base,
        isNot(
          const HomeLayoutEntry('core.stats', hidden: true, settings: '{}'),
        ),
      );
      expect(base, isNot(const HomeLayoutEntry('core.stats', settings: '[]')));
      expect(base, isNot(const HomeLayoutEntry('core.stats')));
    });

    // The server stores settings as `jsonb`, which puts an object's keys in
    // an order of its own, and writes 1.0 as 1.
    test('settings that hold the same value are equal, however they are '
        'written', () {
      for (final (one, other) in const [
        ('{"count":15,"title":"Mine"}', '{"title":"Mine","count":15}'),
        (
          '{"a":{"x":1,"y":[{"p":1,"q":2}]}}',
          '{"a":{"y":[{"q":2,"p":1}],"x":1}}',
        ),
        ('{"count":1}', '{"count":1.0}'),
        ('1', '1.0'),
        ('{"a":1}', '{ "a": 1 }'),
      ]) {
        final a = HomeLayoutEntry('core.stats', settings: one);
        final b = HomeLayoutEntry('core.stats', settings: other);

        expect(a, b, reason: '$one and $other');
        expect(b, a, reason: '$other and $one');
        expect(a.hashCode, b.hashCode, reason: '$one and $other');
      }
    });

    test('settings that hold different values differ', () {
      for (final (one, other) in const <(String?, String?)>[
        ('[1,2]', '[2,1]'),
        ('{"a":[1,2]}', '{"a":[2,1]}'),
        ('{"a":1}', '{"a":2}'),
        ('{"a":1}', '{"b":1}'),
        ('{"a":1}', '{"a":1,"b":null}'),
        ('{"a":1}', '{"a":"1"}'),
        ('{"a":1}', '{"a":true}'),
        ('{}', '[]'),
        (null, '{}'),
        (null, 'null'),
      ]) {
        final a = HomeLayoutEntry('core.stats', settings: one);
        final b = HomeLayoutEntry('core.stats', settings: other);

        expect(a, isNot(b), reason: '$one and $other');
        expect(b, isNot(a), reason: '$other and $one');
      }
    });

    test("settings that aren't JSON are equal only as the same text", () {
      const entry = HomeLayoutEntry('core.stats', settings: 'not json');

      expect(
        entry,
        HomeLayoutEntry('core.stats', settings: ['not', 'json'].join(' ')),
      );
      expect(
        entry,
        isNot(const HomeLayoutEntry('core.stats', settings: 'not  json')),
      );
      expect(entry, isNot(const HomeLayoutEntry('core.stats', settings: '{}')));
    });

    test('is shown unless it says hidden, and has no settings by default', () {
      const entry = HomeLayoutEntry('core.stats');

      expect(entry.hidden, isFalse);
      expect(entry.settings, isNull);
    });

    test('copyWith changes hidden and keeps the id and settings', () {
      const entry = HomeLayoutEntry('core.stats', settings: '{"a":1}');

      final hidden = entry.copyWith(hidden: true);

      expect(
        hidden,
        const HomeLayoutEntry('core.stats', hidden: true, settings: '{"a":1}'),
      );
      expect(hidden.copyWith(), hidden);
    });

    test('copyWith changes settings and keeps the id and hidden', () {
      const entry = HomeLayoutEntry('core.stats', hidden: true);

      expect(
        entry.copyWith(settings: '{"a":1}'),
        const HomeLayoutEntry('core.stats', hidden: true, settings: '{"a":1}'),
      );
    });
  });

  group('HomeLayout', () {
    const a = HomeLayoutEntry('core.stats');
    const b = HomeLayoutEntry('core.newest_games');

    test('layouts with the same entries in the same order are equal', () {
      expect(HomeLayout(const [a, b]), HomeLayout(const [a, b]));
      expect(
        HomeLayout(const [a, b]).hashCode,
        HomeLayout(const [a, b]).hashCode,
      );
    });

    test('layouts whose settings have their keys in another order are '
        'equal', () {
      HomeLayout layout(String settings) =>
          HomeLayout([a, HomeLayoutEntry('core.shelf_1', settings: settings)]);

      final sent = layout('{"shows":"collection_recent","count":5}');
      final answered = layout('{"count":5,"shows":"collection_recent"}');

      expect(sent, answered);
      expect(sent.hashCode, answered.hashCode);
    });

    test('layouts compare by order', () {
      expect(HomeLayout(const [a, b]), isNot(HomeLayout(const [b, a])));
    });

    test('layouts of different lengths differ', () {
      expect(HomeLayout(const [a, b]), isNot(HomeLayout(const [a])));
    });

    test('entries is unmodifiable', () {
      final layout = HomeLayout(const [a]);

      expect(() => layout.entries.add(b), throwsUnsupportedError);
    });

    test('changing the list it was built from changes nothing', () {
      final source = [a];
      final layout = HomeLayout(source);

      source.add(b);

      expect(layout.entries, [a]);
    });
  });
}
