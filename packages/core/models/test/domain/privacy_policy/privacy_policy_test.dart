import 'package:models/domain.dart';
import 'package:test/test.dart';

Map<String, dynamic> _json({String source = 'operator'}) => {
  'language': 'de',
  'markdown': '# Datenschutz',
  'updatedAt': '2026-11-18T00:00:00.000Z',
  'source': source,
  'availableLanguages': ['de', 'en'],
};

void main() {
  group('PrivacyPolicy (#593)', () {
    test("parses the server's answer", () {
      final policy = PrivacyPolicy.fromJson(_json());

      expect(policy.language, 'de');
      expect(policy.markdown, '# Datenschutz');
      expect(policy.updatedAt.isUtc, isTrue);
      expect(policy.updatedAt, DateTime.utc(2026, 11, 18));
      expect(policy.source, PrivacyPolicySource.operator);
      expect(policy.availableLanguages, ['de', 'en']);
    });

    test('reads the standard source', () {
      expect(
        PrivacyPolicy.fromJson(_json(source: 'standard')).source,
        PrivacyPolicySource.standard,
      );
    });

    test('an unknown source reads as unknown', () {
      expect(
        PrivacyPolicy.fromJson(_json(source: 'imported')).source,
        PrivacyPolicySource.unknown,
      );
    });

    test('a missing source and language list take their defaults', () {
      final policy = PrivacyPolicy.fromJson({
        'language': 'en',
        'markdown': 'x',
        'updatedAt': '2026-11-18T00:00:00.000Z',
      });

      expect(policy.source, PrivacyPolicySource.unknown);
      expect(policy.availableLanguages, isEmpty);
    });
  });
}
