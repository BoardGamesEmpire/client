import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('ChatStanding.replaces', () {
    const held = ChatStanding(lastReadSequence: 4, unreadCount: 2);

    test('takes the place of none', () {
      expect(held.replaces(null), isTrue);
    });

    test('takes the place of a lower read position', () {
      const next = ChatStanding(lastReadSequence: 5, unreadCount: 6);

      expect(next.replaces(held), isTrue);
    });

    test('takes the place of the same position, with a different count', () {
      const next = ChatStanding(lastReadSequence: 4, unreadCount: 3);

      expect(next.replaces(held), isTrue);
    });

    test('leaves a higher read position standing', () {
      const next = ChatStanding(lastReadSequence: 3, unreadCount: 0);

      expect(next.replaces(held), isFalse);
    });
  });
}
