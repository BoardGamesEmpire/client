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
