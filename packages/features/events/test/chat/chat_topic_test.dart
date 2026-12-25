import 'package:events/src/chat/chat_topic.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// The state the chat's live topic gives a subscriber, as the server sends
/// it on a join and in `topic:state`.
Map<String, dynamic> _state({
  Map<String, dynamic> post = const {'allowed': true},
  Map<String, dynamic> edit = const {'allowed': true},
  bool mayDeleteOwn = true,
  bool moderates = false,
}) => {
  'post': post,
  'edit': edit,
  'mayDeleteOwn': mayDeleteOwn,
  'moderates': moderates,
};

/// A frame's `data`: the message, as `LiveTopics` hands it over once it has
/// read the body's `topic`.
Map<String, dynamic> _message({String eventId = 'e1'}) => {
  'id': 'm_1',
  'eventId': eventId,
  'sequence': 3,
  'revision': 2,
  'body': 'SECRET',
  'author': null,
  'replyTo': null,
  'occurrence': null,
  'mentions': <Object>[],
  'clientRequestId': null,
  'createdAt': '2026-12-20T10:00:00.000Z',
  'editedAt': '2026-12-20T11:00:00.000Z',
  'deletedAt': null,
};

void main() {
  test("names an event chat's live topic", () {
    expect(eventChatTopic('e1'), 'event:e1:chat');
  });

  group('ChatTopicState.tryParse', () {
    test('reads a full state', () {
      final state = ChatTopicState.tryParse(
        _state(moderates: true, mayDeleteOwn: false),
      )!;

      expect(state.post, const ChatPermission(allowed: true));
      expect(state.edit, const ChatPermission(allowed: true));
      expect(state.mayDeleteOwn, isFalse);
      expect(state.moderates, isTrue);
    });

    test('reads a muted state, with when it ends', () {
      final state = ChatTopicState.tryParse(
        _state(
          post: {
            'allowed': false,
            'refusal': 'EVENT_CHAT_MUTED',
            'mutedUntil': '2027-01-01T12:00:00.000Z',
          },
          edit: {
            'allowed': false,
            'refusal': 'EVENT_CHAT_EDIT_NOT_ALLOWED',
            'mutedUntil': null,
          },
        ),
      )!;

      expect(state.post.allowed, isFalse);
      expect(state.post.refusal, 'EVENT_CHAT_MUTED');
      expect(state.post.mutedUntil, DateTime.utc(2027, 1, 1, 12));
      expect(state.edit.refusal, 'EVENT_CHAT_EDIT_NOT_ALLOWED');
      expect(state.edit.mutedUntil, isNull);
    });

    test('gives null for no state, or one that does not read', () {
      for (final raw in <Object?>[
        null,
        'state',
        <String, dynamic>{},
        _state()..remove('moderates'),
        _state()..['mayDeleteOwn'] = 'yes',
        _state()..['post'] = null,
        _state(post: {'allowed': 'no'}),
        _state(post: {'allowed': false}),
        _state(
          post: {
            'allowed': false,
            'refusal': 'EVENT_CHAT_MUTED',
            'mutedUntil': 'soon',
          },
        ),
        _state(
          edit: {
            'allowed': false,
            'refusal': 'EVENT_CHAT_MUTED',
            'mutedUntil': 7,
          },
        ),
      ]) {
        expect(ChatTopicState.tryParse(raw), isNull, reason: '$raw');
      }
    });
  });

  group('chatTypingUser', () {
    String? read(String event, Object? data) =>
        chatTypingUser(LiveTopicFrame(event: event, data: data));

    test('reads who is typing', () {
      expect(read('chat:typing', {'userId': 'u1'}), 'u1');
    });

    test('gives null for another frame name', () {
      expect(read('chat:message_created', {'userId': 'u1'}), isNull);
    });

    test('gives null for one that does not read', () {
      for (final data in <Object?>[
        null,
        'u1',
        <String, dynamic>{},
        {'userId': 1},
        {'userId': ''},
        {
          'data': {'userId': 'u1'},
        },
      ]) {
        expect(read('chat:typing', data), isNull, reason: '$data');
      }
    });
  });

  group('chatFrameMessage', () {
    ChatMessage? read(String event, Object? data) => chatFrameMessage(
      LiveTopicFrame(event: event, data: data),
      eventId: 'e1',
    );

    test('reads the message of a created, edited, deleted or reacted-to '
        'frame', () {
      for (final event in [
        'chat:message_created',
        'chat:message_edited',
        'chat:message_deleted',
        'chat:reaction_changed',
      ]) {
        final message = read(event, _message())!;

        expect(message.id, 'm_1', reason: event);
        expect(message.revision, 2);
        expect(message.body, 'SECRET');
      }
    });

    test('gives null for another frame name', () {
      expect(read('chat:typing', _message()), isNull);
    });

    test("gives null for another event's message", () {
      expect(read('chat:message_created', _message(eventId: 'e2')), isNull);
    });

    test('gives null for one that does not read, and does not throw', () {
      for (final data in <Object?>[
        null,
        'data',
        <String, dynamic>{},
        {'topic': 'event:e1:chat', 'data': _message()},
        _message()..['sequence'] = '3',
      ]) {
        expect(read('chat:message_created', data), isNull, reason: '$data');
      }
    });
  });
}
