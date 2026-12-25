import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  test('a printed message or reaction names no emoji and no person', () {
    const reaction = ChatReaction(emoji: '\u{1F44D}', userIds: ['user-ada']);
    final message = ChatMessage(
      id: 'm1',
      eventId: 'e1',
      sequence: 1,
      revision: 1,
      mentions: const [],
      createdAt: DateTime.utc(2026, 12, 20),
      reactions: const [reaction],
    );

    for (final printed in ['$reaction', '$message']) {
      expect(printed, isNot(contains('\u{1F44D}')));
      expect(printed, isNot(contains('user-ada')));
    }
  });
}
