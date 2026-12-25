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
}
