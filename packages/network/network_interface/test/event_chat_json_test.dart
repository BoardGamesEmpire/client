import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:test/test.dart';

Map<String, Object?> _message(Map<String, Object?> fields) => {
  'id': 'm1',
  'eventId': 'e1',
  'sequence': 1,
  'revision': 1,
  'mentions': <Object?>[],
  'createdAt': '2026-12-20T10:00:00.000Z',
  ...fields,
};

void main() {
  group('mapChatStanding', () {
    test('reads the read position and the unread count', () {
      expect(
        mapChatStanding({'lastReadSequence': 4, 'unreadCount': 2}),
        const ChatStanding(lastReadSequence: 4, unreadCount: 2),
      );
    });

    test('refuses a missing or non-integer field, naming it', () {
      for (final (standing, field) in <(Object?, String)>[
        ({'unreadCount': 2}, 'lastReadSequence'),
        ({'lastReadSequence': '4', 'unreadCount': 2}, 'lastReadSequence'),
        ({'lastReadSequence': 4}, 'unreadCount'),
        ({'lastReadSequence': 4, 'unreadCount': 2.5}, 'unreadCount'),
        ('x', 'chat'),
        (null, 'chat'),
      ]) {
        expect(
          () => mapChatStanding(standing),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('"$field"'),
            ),
          ),
          reason: '$standing',
        );
      }
    });
  });

  group("mapChatMessage reads a message's reactions", () {
    test("in the server's order", () {
      final message = mapChatMessage(
        _message({
          'reactions': [
            {
              'emoji': '\u{1F44D}',
              'userIds': ['a', 'b'],
            },
            {
              'emoji': '\u{2764}\u{FE0F}',
              'userIds': ['b'],
            },
          ],
        }),
      );

      expect(message.reactions, const [
        ChatReaction(emoji: '\u{1F44D}', userIds: ['a', 'b']),
        ChatReaction(emoji: '\u{2764}\u{FE0F}', userIds: ['b']),
      ]);
    });

    test('as null from a server that serves none', () {
      expect(mapChatMessage(_message({})).reactions, isNull);
      expect(mapChatMessage(_message({'reactions': null})).reactions, isNull);
      expect(
        mapChatMessage(_message({'reactions': <Object?>[]})).reactions,
        <ChatReaction>[],
      );
    });

    test('and refuses one that does not read, naming the field alone', () {
      for (final (reactions, field) in <(Object, String)>[
        (3, 'reactions'),
        (['SECRET'], 'reactions'),
        (
          [
            {'emoji': 'SECRET'},
          ],
          'userIds',
        ),
        (
          [
            {
              'emoji': 'SECRET',
              'userIds': ['SECRET', 3],
            },
          ],
          'userIds',
        ),
      ]) {
        expect(
          () => mapChatMessage(_message({'reactions': reactions})),
          throwsA(
            isA<FormatException>()
                .having((e) => e.message, 'message', contains('"$field"'))
                .having((e) => '$e', 'printed', isNot(contains('SECRET')))
                .having((e) => '$e', 'printed', isNot(contains('3'))),
          ),
          reason: field,
        );
      }
    });
  });
}
