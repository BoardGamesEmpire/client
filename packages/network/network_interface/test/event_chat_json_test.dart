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

  group('mapChatListEntry (#1441)', () {
    Map<String, Object?> entry({Map<String, Object?>? event}) => {
      'event':
          event ??
          {
            'id': 'e1',
            'title': 'Game night',
            'image': null,
            'cancelledAt': null,
            'archivedAt': null,
          },
      'lastMessageAt': '2026-12-20T10:00:00.000Z',
      'chat': {'lastReadSequence': 3, 'unreadCount': 2},
    };

    test('reads the event, the last message and the standing', () {
      expect(
        mapChatListEntry(entry()),
        ChatListEntry(
          eventId: 'e1',
          title: 'Game night',
          lastMessageAt: DateTime.utc(2026, 12, 20, 10),
          standing: const ChatStanding(lastReadSequence: 3, unreadCount: 2),
        ),
      );
    });

    test('refuses a field that does not read, naming it and no value', () {
      for (final (raw, field) in <(Object?, String)>[
        (null, 'chats'),
        ({...entry(), 'event': 'SECRET'}, 'event'),
        (entry(event: {'title': 'SECRET'}), 'id'),
        (entry(event: {'id': 'e1'}), 'title'),
        (entry(event: {'id': 'e1', 'title': 'SECRET', 'image': 3}), 'image'),
        (
          entry(
            event: {'id': 'e1', 'title': 'SECRET', 'cancelledAt': 'SECRET'},
          ),
          'cancelledAt',
        ),
        (
          entry(event: {'id': 'e1', 'title': 'SECRET', 'archivedAt': 3}),
          'archivedAt',
        ),
        ({...entry(), 'lastMessageAt': null}, 'lastMessageAt'),
        ({...entry(), 'chat': null}, 'chat'),
      ]) {
        expect(
          () => mapChatListEntry(raw),
          throwsA(
            isA<FormatException>()
                .having((e) => e.message, 'message', contains('"$field"'))
                .having((e) => '$e', 'printed', isNot(contains('SECRET'))),
          ),
          reason: field,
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
