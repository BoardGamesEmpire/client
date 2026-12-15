import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('UserProfileSeed', () {
    test('name prefers the display name', () {
      const seed = UserProfileSeed(
        userId: 'u-2',
        username: 'ben',
        displayName: 'Ben B',
      );

      expect(seed.name, 'Ben B');
    });

    test('name falls back to the username', () {
      const seed = UserProfileSeed(userId: 'u-2', username: 'ben');

      expect(seed.name, 'ben');
    });

    test('blank names read as none', () {
      const seed = UserProfileSeed(
        userId: 'u-2',
        username: '  ',
        displayName: '  ',
      );

      expect(seed.name, isNull);
      expect(const UserProfileSeed(userId: 'u-2').name, isNull);
    });

    test('equal seeds are ==', () {
      const a = UserProfileSeed(
        userId: 'u-2',
        username: 'ben',
        displayName: 'Ben B',
        avatarUrl: 'https://example.com/b.png',
      );
      const b = UserProfileSeed(
        userId: 'u-2',
        username: 'ben',
        displayName: 'Ben B',
        avatarUrl: 'https://example.com/b.png',
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(const UserProfileSeed(userId: 'u-3')));
      expect(
        a,
        isNot(
          const UserProfileSeed(
            userId: 'u-2',
            username: 'ben',
            displayName: 'Ben B',
          ),
        ),
      );
    });
  });
}
