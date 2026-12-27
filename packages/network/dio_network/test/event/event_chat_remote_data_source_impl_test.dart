import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A message as the backend's chat routes and live frames serve it.
Map<String, dynamic> _message({
  String id = 'm_1',
  int sequence = 3,
  int revision = 1,
  String? body = 'hello',
  Map<String, dynamic>? author = const {
    'id': 'u_1',
    'username': 'bo',
    'displayName': 'Bo B',
    'avatarUrl': null,
  },
  Map<String, dynamic>? replyTo,
  Map<String, dynamic>? occurrence,
  List<Map<String, dynamic>> mentions = const [],
  String? clientRequestId = 'key_1',
  String? editedAt,
  String? deletedAt,
}) => {
  'id': id,
  'eventId': 'e1',
  'sequence': sequence,
  'revision': revision,
  'body': body,
  'author': author,
  'replyTo': replyTo,
  'occurrence': occurrence,
  'mentions': mentions,
  'clientRequestId': clientRequestId,
  'createdAt': '2026-12-20T10:00:00.000Z',
  'editedAt': editedAt,
  'deletedAt': deletedAt,
};

String _page(List<Map<String, dynamic>> messages, {bool hasMore = false}) =>
    jsonEncode({
      'messages': messages,
      'pagination': {'hasMore': hasMore, 'limit': 50},
    });

String _sent(Map<String, dynamic> message) =>
    jsonEncode({'message': 'translated', 'chatMessage': message});

/// A coded refusal, as the backend renders one: its fields sit beside `code`.
String _refusal(int status, String code, [Map<String, dynamic>? fields]) =>
    jsonEncode({
      'statusCode': status,
      'error': 'Error',
      'message': 'translated',
      'code': code,
      ...?fields,
    });

typedef _Sent = ({
  String method,
  String path,
  Map<String, dynamic> query,
  Object? data,
});

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.body, this.status);

  final String body;
  final int status;
  final List<_Sent> sent = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add((
      method: options.method,
      path: options.path,
      query: options.queryParameters,
      data: options.data,
    ));
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _RecordingAdapter adapter;

  EventChatRemoteDataSource answering(String body, {int status = 200}) {
    adapter = _RecordingAdapter(body, status);
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    return EventChatRemoteDataSourceImpl(dio);
  }

  Future<Object?> failureOf(Future<Object?> call) =>
      call.then<Object?>((_) => null, onError: (Object e) => e);

  Future<ChatMessage> read(Map<String, dynamic> message) async {
    final page = await answering(_page([message])).fetchMessages('e1');
    return page.messages.single;
  }

  group('fetchMessages', () {
    test(
      'with no cursor asks for the newest page, and reads hasMore',
      () async {
        final remote = answering(_page([_message()], hasMore: true));

        final page = await remote.fetchMessages('e1');

        expect(adapter.sent.single.method, 'GET');
        expect(adapter.sent.single.path, '/api/events/e1/chat/messages');
        expect(adapter.sent.single.query, {'limit': 50});
        expect(page.hasMore, isTrue);
        expect(page.messages.single.id, 'm_1');
      },
    );

    test('sends before, after and the occurrence it is given', () async {
      final older = answering(_page([]));
      await older.fetchMessages('e1', before: 12, occurrenceId: 'o_1');
      expect(adapter.sent.single.query, {
        'before': 12,
        'occurrenceId': 'o_1',
        'limit': 50,
      });

      final newer = answering(_page([]));
      await newer.fetchMessages('e1', after: 0, limit: 100);
      expect(adapter.sent.single.query, {'after': 0, 'limit': 100});
    });

    test('a page asks for before, or after, never both', () {
      final remote = answering(_page([]));

      expect(
        () => remote.fetchMessages('e1', before: 5, after: 2),
        throwsArgumentError,
      );
      expect(adapter.sent, isEmpty);
    });

    test('refuses a request the server would, before sending it', () {
      final remote = answering(_page([]));

      for (final call in [
        () => remote.fetchMessages(''),
        () => remote.fetchMessages('..'),
        () => remote.fetchMessages('e1', limit: 0),
        () => remote.fetchMessages('e1', limit: 101),
        () => remote.fetchMessages('e1', before: 0),
        () => remote.fetchMessages('e1', after: -1),
        () => remote.fetchMessages('e1', occurrenceId: ''),
      ]) {
        expect(call, throwsArgumentError);
      }
      expect(adapter.sent, isEmpty);
    });

    test('encodes the event id into the path', () async {
      final remote = answering(_page([]));

      await remote.fetchMessages('a/b');

      expect(adapter.sent.single.path, '/api/events/a%2Fb/chat/messages');
    });

    test('reads every part of a message', () async {
      final message = await read(
        _message(
          revision: 4,
          body: 'hi <@u_2>',
          editedAt: '2026-12-20T11:00:00.000Z',
          replyTo: {
            'id': 'm_0',
            'sequence': 1,
            'revision': 2,
            'body': 'first',
            'author': {
              'id': 'u_2',
              'username': 'ana',
              'displayName': '  ',
              'avatarUrl': 'https://example.com/a.png',
            },
            'deletedAt': null,
          },
          occurrence: {
            'id': null,
            'label': 'Week 1',
            'startDate': '2026-12-24T18:00:00.000Z',
            'removed': true,
          },
          mentions: [
            {'userId': 'u_2', 'username': 'ana', 'displayName': 'Ana A'},
          ],
        ),
      );

      expect(message.eventId, 'e1');
      expect(message.sequence, 3);
      expect(message.revision, 4);
      expect(message.body, 'hi <@u_2>');
      expect(message.author!.name, 'Bo B');
      expect(message.clientRequestId, 'key_1');
      expect(message.createdAt, DateTime.utc(2026, 12, 20, 10));
      expect(message.editedAt, DateTime.utc(2026, 12, 20, 11));
      expect(message.isDeleted, isFalse);
      expect(message.replyTo!.id, 'm_0');
      expect(message.replyTo!.sequence, 1);
      expect(message.replyTo!.revision, 2);
      expect(message.replyTo!.body, 'first');
      expect(message.replyTo!.author!.name, 'ana');
      expect(message.replyTo!.author!.avatarUrl, 'https://example.com/a.png');
      expect(message.replyTo!.isUnavailable, isFalse);
      expect(message.occurrence!.id, isNull);
      expect(message.occurrence!.label, 'Week 1');
      expect(message.occurrence!.startDate, DateTime.utc(2026, 12, 24, 18));
      expect(message.occurrence!.removed, isTrue);
      expect(message.mentions.single.userId, 'u_2');
      expect(message.mentions.single.name, 'Ana A');
    });

    test('a message from a deleted account has no author', () async {
      final message = await read(_message(author: null));

      expect(message.author, isNull);
      expect(message.body, 'hello');
    });

    test('a deleted message has no text', () async {
      final message = await read(
        _message(body: null, deletedAt: '2026-12-20T12:00:00.000Z'),
      );

      expect(message.isDeleted, isTrue);
      expect(message.body, isNull);
    });

    test("a quote the reader can't see is unavailable", () async {
      Map<String, dynamic> quote({String? deletedAt}) => {
        'id': 'm_0',
        'sequence': 1,
        'revision': 1,
        'body': null,
        'author': null,
        'deletedAt': deletedAt,
      };

      final hidden = await read(_message(replyTo: quote()));
      expect(hidden.replyTo!.isUnavailable, isTrue);

      final deleted = await read(
        _message(replyTo: quote(deletedAt: '2026-12-20T12:00:00.000Z')),
      );
      expect(deleted.replyTo!.isUnavailable, isFalse);
    });

    test('an unreadable page is permanent, and names no text', () async {
      for (final message in [
        _message(body: 'SECRET')..['sequence'] = 'SECRET',
        _message()..['createdAt'] = 'SECRET',
        _message()..['body'] = {'SECRET': 1},
        _message()..['author'] = 'SECRET',
        _message()..['mentions'] = 'SECRET',
        _message()..remove('revision'),
      ]) {
        final error = await failureOf(
          answering(_page([message])).fetchMessages('e1'),
        );

        expect(error, isA<EventChatPermanentException>());
        expect('$error', isNot(contains('SECRET')));
      }
    });

    test('a body that is not JSON names no text', () async {
      final error = await failureOf(
        answering('SECRET <html>').fetchMessages('e1'),
      );

      expect(error, isA<EventChatPermanentException>());
      expect('$error', isNot(contains('SECRET')));
    });
  });

  group('send', () {
    test('a send carries its key, and leaves out a reply and a date it has '
        'none of', () async {
      final remote = answering(_sent(_message()), status: 201);

      final message = await remote.send(
        'e1',
        body: 'hello',
        clientRequestId: 'key_1',
      );

      expect(adapter.sent.single.method, 'POST');
      expect(adapter.sent.single.path, '/api/events/e1/chat/messages');
      expect(adapter.sent.single.data, {
        'body': 'hello',
        'clientRequestId': 'key_1',
      });
      expect(message.id, 'm_1');
    });

    test('a send carries its reply and its date', () async {
      final remote = answering(_sent(_message()), status: 201);

      await remote.send(
        'e1',
        body: 'hello',
        clientRequestId: 'key_1',
        replyToId: 'm_0',
        occurrenceId: 'o_1',
      );

      expect(adapter.sent.single.data, {
        'body': 'hello',
        'clientRequestId': 'key_1',
        'replyToId': 'm_0',
        'occurrenceId': 'o_1',
      });
    });

    test('refuses a send the server would, without printing the text', () {
      final remote = answering(_sent(_message()), status: 201);
      final long = 'SECRET${'a' * 4000}';

      expect(
        () => remote.send('e1', body: long, clientRequestId: 'key_1'),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '$e',
            'text',
            isNot(contains('SECRET')),
          ),
        ),
      );
      for (final call in [
        () => remote.send('', body: 'a', clientRequestId: 'k'),
        () => remote.send('e1', body: 'a', clientRequestId: ' '),
        () => remote.send('e1', body: 'a', clientRequestId: 'k', replyToId: ''),
        () => remote.send(
          'e1',
          body: 'a',
          clientRequestId: 'k',
          occurrenceId: '',
        ),
      ]) {
        expect(call, throwsArgumentError);
      }
      expect(adapter.sent, isEmpty);
    });

    test("measures the text's length the server's way", () async {
      final remote = answering(_sent(_message()), status: 201);

      // 4,000 to the server, 8,000 to `String.length`.
      await remote.send('e1', body: '😀' * 4000, clientRequestId: 'key_1');

      expect(adapter.sent, hasLength(1));
    });
  });

  group('edit', () {
    test('patches the message, and answers it as it then stands', () async {
      final remote = answering(
        _sent(
          _message(
            revision: 2,
            body: 'hello all',
            editedAt: '2026-12-20T11:00:00.000Z',
          ),
        ),
      );

      final message = await remote.edit('a/b', 'm/1', body: 'hello all');

      expect(adapter.sent.single.method, 'PATCH');
      expect(
        adapter.sent.single.path,
        '/api/events/a%2Fb/chat/messages/m%2F1',
      );
      expect(adapter.sent.single.data, {'body': 'hello all'});
      expect(message.revision, 2);
      expect(message.body, 'hello all');
    });

    test('refuses one the server would, without printing the text', () {
      final remote = answering(_sent(_message()));

      expect(
        () => remote.edit('e1', 'm_1', body: 'SECRET${'a' * 4000}'),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '$e',
            'text',
            isNot(contains('SECRET')),
          ),
        ),
      );
      expect(() => remote.edit('', 'm_1', body: 'a'), throwsArgumentError);
      expect(() => remote.edit('e1', '..', body: 'a'), throwsArgumentError);
      expect(adapter.sent, isEmpty);
    });

    test('keeps the code of a refusal, and prints no text', () async {
      for (final (status, code) in [
        (403, EventChatRefusedException.editNotAllowed),
        (403, EventChatRefusedException.notAuthor),
        (404, EventChatRefusedException.messageNotFound),
        (409, EventChatRefusedException.messageDeleted),
      ]) {
        final error = await failureOf(
          answering(
            _refusal(status, code),
            status: status,
          ).edit('e1', 'm_1', body: 'SECRET'),
        );

        expect((error! as EventChatRefusedException).code, code);
        expect('$error', isNot(contains('SECRET')));
      }
    });
  });

  group('delete', () {
    test('answers what is left of the message', () async {
      final remote = answering(
        _sent(
          _message(
            revision: 2,
            body: null,
            deletedAt: '2026-12-20T12:00:00.000Z',
          ),
        ),
      );

      final message = await remote.delete('a/b', 'm/1');

      expect(adapter.sent.single.method, 'DELETE');
      expect(
        adapter.sent.single.path,
        '/api/events/a%2Fb/chat/messages/m%2F1',
      );
      expect(adapter.sent.single.data, isNull);
      expect(message.isDeleted, isTrue);
    });

    test('refuses an id that would name another route', () {
      final remote = answering(_sent(_message()));

      expect(() => remote.delete('..', 'm_1'), throwsArgumentError);
      expect(() => remote.delete('e1', '.'), throwsArgumentError);
      expect(adapter.sent, isEmpty);
    });

    test('keeps the code of a refusal', () async {
      final error = await failureOf(
        answering(
          _refusal(403, EventChatRefusedException.deleteNotAllowed),
          status: 403,
        ).delete('e1', 'm_1'),
      );

      expect(
        (error! as EventChatRefusedException).code,
        EventChatRefusedException.deleteNotAllowed,
      );
    });
  });

  group('reactions', () {
    final reacted = _message(revision: 2)
      ..['reactions'] = [
        {
          'emoji': '\u{2764}\u{FE0F}',
          'userIds': ['u_1'],
        },
      ];

    test(
      'one is put with its emoji encoded, and answers the message',
      () async {
        final remote = answering(_sent(reacted));

        final message = await remote.react('e1', 'm1', '\u{2764}\u{FE0F}');

        expect(adapter.sent.single.method, 'PUT');
        expect(
          adapter.sent.single.path,
          '/api/events/e1/chat/messages/m1/reactions/%E2%9D%A4%EF%B8%8F',
        );
        expect(adapter.sent.single.data, isNull);
        expect(message.revision, 2);
        expect(message.reactions, const [
          ChatReaction(emoji: '\u{2764}\u{FE0F}', userIds: ['u_1']),
        ]);
      },
    );

    test('one is taken back the same way', () async {
      final remote = answering(_sent(_message()..['reactions'] = <Object?>[]));

      final message = await remote.unreact('a/b', 'm/1', '\u{1F44D}');

      expect(adapter.sent.single.method, 'DELETE');
      expect(
        adapter.sent.single.path,
        '/api/events/a%2Fb/chat/messages/m%2F1/reactions/%F0%9F%91%8D',
      );
      expect(adapter.sent.single.data, isNull);
      expect(message.reactions, isEmpty);
    });

    test('refuse an emoji or an id that would name another route', () {
      final remote = answering(_sent(_message()));

      for (final send in [remote.react, remote.unreact]) {
        for (final emoji in ['', '.', '..']) {
          expect(() => send('e1', 'm1', emoji), throwsArgumentError);
        }
        expect(() => send('..', 'm1', '\u{1F44D}'), throwsArgumentError);
        expect(() => send('e1', '..', '\u{1F44D}'), throwsArgumentError);
      }
      expect(adapter.sent, isEmpty);
    });

    test('too many different ones is a refusal that says how many', () async {
      final error = await failureOf(
        answering(
          _refusal(409, EventChatRefusedException.tooManyReactions, {
            'max': 20,
          }),
          status: 409,
        ).react('e1', 'm1', '\u{1F44D}'),
      );

      expect(
        error,
        isA<EventChatRefusedException>()
            .having(
              (e) => e.code,
              'code',
              'EVENT_CHAT_TOO_MANY_REACTIONS',
            )
            .having((e) => e.max, 'max', 20),
      );
      expect('$error', isNot(contains('\u{1F44D}')));
    });
  });

  group('marking as read (#1439)', () {
    test('puts the sequence, and reads the standing from chat', () async {
      final remote = answering(
        jsonEncode({
          'message': 'translated',
          'chat': {'lastReadSequence': 7, 'unreadCount': 0},
        }),
      );

      final standing = await remote.markRead('e1', 7);

      expect(adapter.sent.single.method, 'PUT');
      expect(adapter.sent.single.path, '/api/events/e1/chat/read-position');
      expect(adapter.sent.single.data, {'sequence': 7});
      expect(
        standing,
        const ChatStanding(lastReadSequence: 7, unreadCount: 0),
      );
    });

    test('refuses a request with nothing to mark, before sending it', () {
      final remote = answering('{}');

      expect(() => remote.markRead('e1', 0), throwsArgumentError);
      expect(() => remote.markRead('', 7), throwsArgumentError);
      expect(() => remote.markRead('..', 7), throwsArgumentError);
      expect(adapter.sent, isEmpty);
    });

    test('a chat that is off is a refusal', () async {
      final remote = answering(
        _refusal(403, 'EVENT_CHAT_OFF'),
        status: 403,
      );

      final failure = await failureOf(remote.markRead('e1', 7));

      expect(
        failure,
        isA<EventChatRefusedException>().having(
          (e) => e.code,
          'code',
          EventChatRefusedException.off,
        ),
      );
    });

    test('a 429 is transient', () async {
      final remote = answering(
        _refusal(429, 'EVENT_CHAT_OFF'),
        status: 429,
      );

      expect(
        await failureOf(remote.markRead('e1', 7)),
        isA<EventChatTransientException>(),
      );
    });

    test('an answer with no standing is permanent', () async {
      final remote = answering(jsonEncode({'message': 'translated'}));

      expect(
        await failureOf(remote.markRead('e1', 7)),
        isA<EventChatPermanentException>(),
      );
    });
  });

  group('the list of chats (#1441)', () {
    Map<String, dynamic> row({
      String id = 'e1',
      String? image,
      String? cancelledAt,
      String? archivedAt,
    }) => {
      'event': {
        'id': id,
        'title': 'Game night',
        'image': image,
        'cancelledAt': cancelledAt,
        'archivedAt': archivedAt,
      },
      'lastMessageAt': '2026-12-20T10:00:00.000Z',
      'chat': {'lastReadSequence': 3, 'unreadCount': 2},
    };

    String body(List<Map<String, dynamic>> rows, {bool hasMore = false}) =>
        jsonEncode({
          'chats': rows,
          'pagination': {
            'page': 1,
            'limit': 25,
            'total': rows.length,
            'totalPages': 1,
            'hasMore': hasMore,
          },
        });

    test('gets a page, and leaves archived events out unless asked', () async {
      final remote = answering(body([]));

      await remote.fetchChats();
      await remote.fetchChats(page: 3, limit: 100, includeArchived: true);

      expect(adapter.sent.map((s) => s.method), ['GET', 'GET']);
      expect(adapter.sent.map((s) => s.path), [
        '/api/event-chats',
        '/api/event-chats',
      ]);
      expect(adapter.sent.first.query, {'page': 1, 'limit': 25});
      expect(adapter.sent.last.query, {
        'page': 3,
        'limit': 100,
        'includeArchived': true,
      });
    });

    test('reads each row, and the pagination', () async {
      final remote = answering(
        body([
          row(),
          row(
            id: 'e2',
            image: 'https://example.com/a.png',
            cancelledAt: '2026-12-21T10:00:00.000Z',
            archivedAt: '2026-12-22T10:00:00.000Z',
          ),
        ], hasMore: true),
      );

      final page = await remote.fetchChats();

      expect(page.items, [
        ChatListEntry(
          eventId: 'e1',
          title: 'Game night',
          lastMessageAt: DateTime.utc(2026, 12, 20, 10),
          standing: const ChatStanding(lastReadSequence: 3, unreadCount: 2),
        ),
        ChatListEntry(
          eventId: 'e2',
          title: 'Game night',
          image: 'https://example.com/a.png',
          cancelledAt: DateTime.utc(2026, 12, 21, 10),
          archivedAt: DateTime.utc(2026, 12, 22, 10),
          lastMessageAt: DateTime.utc(2026, 12, 20, 10),
          standing: const ChatStanding(lastReadSequence: 3, unreadCount: 2),
        ),
      ]);
      expect(page.meta.hasMore, isTrue);
    });

    test('one row that does not read fails the page', () async {
      final remote = answering(
        body([
          row(),
          {...row(id: 'e2'), 'chat': null},
        ]),
      );

      expect(
        await failureOf(remote.fetchChats()),
        isA<EventChatPermanentException>(),
      );
    });

    test('refuses a page the server would, before sending it', () {
      final remote = answering('{}');

      expect(() => remote.fetchChats(page: 0), throwsArgumentError);
      expect(() => remote.fetchChats(limit: 0), throwsArgumentError);
      expect(() => remote.fetchChats(limit: 101), throwsArgumentError);
      expect(adapter.sent, isEmpty);
    });

    test('a caller who is no user is a refusal', () async {
      final remote = answering(
        _refusal(403, EventChatRefusedException.userRequired),
        status: 403,
      );

      expect(
        await failureOf(remote.fetchChats()),
        isA<EventChatRefusedException>().having(
          (e) => e.code,
          'code',
          EventChatRefusedException.userRequired,
        ),
      );
    });

    test('a server without the route is transient, and says 404', () async {
      final remote = answering(
        jsonEncode({
          'statusCode': 404,
          'error': 'Not Found',
          'message': 'Cannot GET /api/event-chats',
        }),
        status: 404,
      );

      expect(
        await failureOf(remote.fetchChats()),
        isA<EventChatTransientException>().having(
          (e) => e.statusCode,
          'statusCode',
          404,
        ),
      );
    });
  });

  group('the host mutes', () {
    Map<String, dynamic> mute({String? until}) => {
      'attendeeId': 'att_1',
      'mutedAt': '2026-12-20T10:00:00.000Z',
      'mutedUntil': until,
      'user': {
        'id': 'u_1',
        'username': 'bo',
        'displayName': 'Bo B',
        'avatarUrl': null,
      },
    };

    test('are read as they are served', () async {
      final remote = answering(
        jsonEncode({
          'mutes': [mute(), mute(until: '2026-12-20T11:00:00.000Z')],
        }),
      );

      final mutes = await remote.fetchMutes('a/b');

      expect(adapter.sent.single.method, 'GET');
      expect(adapter.sent.single.path, '/api/events/a%2Fb/chat/mutes');
      expect(mutes, [
        ChatMute(
          attendeeId: 'att_1',
          mutedAt: DateTime.utc(2026, 12, 20, 10),
          user: const ChatAuthor(
            id: 'u_1',
            username: 'bo',
            displayName: 'Bo B',
          ),
        ),
        mutes.first.copyWith(mutedUntil: DateTime.utc(2026, 12, 20, 11)),
      ]);
    });

    test('that do not read are a permanent failure', () async {
      for (final body in [
        <String, dynamic>{},
        {
          'mutes': [mute()..['user'] = null],
        },
      ]) {
        expect(
          await failureOf(answering(jsonEncode(body)).fetchMutes('e1')),
          isA<EventChatPermanentException>(),
        );
      }
    });

    test('the end goes as UTC', () async {
      final remote = answering(
        jsonEncode({
          'message': 'translated',
          'mute': mute(until: '2026-12-20T11:00:00.000Z'),
        }),
      );
      final end = DateTime.utc(2026, 12, 20, 11);

      final made = await remote.mute('a/b', 'att/1', until: end.toLocal());

      expect(adapter.sent.single.method, 'PUT');
      expect(
        adapter.sent.single.path,
        '/api/events/a%2Fb/chat/mutes/att%2F1',
      );
      expect(adapter.sent.single.data, {'until': '2026-12-20T11:00:00.000Z'});
      expect(made.mutedUntil, end);
    });

    test('with no end it says none', () async {
      final remote = answering(
        jsonEncode({'message': 'translated', 'mute': mute()}),
      );

      expect((await remote.mute('e1', 'att_1')).mutedUntil, isNull);
      expect(adapter.sent.single.data, <String, dynamic>{});
    });

    test('one is lifted', () async {
      await answering(
        jsonEncode({'message': 'translated'}),
      ).unmute('a/b', 'att/1');

      expect(adapter.sent.single.method, 'DELETE');
      expect(
        adapter.sent.single.path,
        '/api/events/a%2Fb/chat/mutes/att%2F1',
      );
    });

    test('refuse an id that would name another route', () {
      final remote = answering('{}');

      expect(() => remote.fetchMutes('..'), throwsArgumentError);
      expect(() => remote.mute('e1', ''), throwsArgumentError);
      expect(() => remote.unmute('e1', '.'), throwsArgumentError);
      expect(adapter.sent, isEmpty);
    });

    test('keep the code of a refusal', () async {
      for (final (code, status) in [
        (EventChatRefusedException.muteNotAllowed, 403),
        (EventChatRefusedException.attendeeNotFound, 404),
        (EventChatRefusedException.attendeeNotMutable, 409),
        (EventChatRefusedException.muteEndPast, 400),
      ]) {
        final body = _refusal(status, code);
        for (final error in [
          await failureOf(answering(body, status: status).mute('e1', 'a')),
          await failureOf(answering(body, status: status).unmute('e1', 'a')),
          await failureOf(answering(body, status: status).fetchMutes('e1')),
        ]) {
          expect((error! as EventChatRefusedException).code, code);
        }
      }
    });
  });

  group('failures', () {
    Future<Object?> sending(String body, int status) => failureOf(
      answering(
        body,
        status: status,
      ).send('e1', body: 'SECRET', clientRequestId: 'key_1'),
    );

    test('each refusal keeps its code', () async {
      final table = <(int, String, Map<String, dynamic>?)>[
        (403, EventChatRefusedException.off, null),
        (
          403,
          EventChatRefusedException.muted,
          {'mutedUntil': '2027-01-01T00:00:00.000Z'},
        ),
        (404, EventChatRefusedException.notFound, null),
        (400, EventChatRefusedException.tooManyMentions, {'max': 20}),
      ];

      for (final (status, code, fields) in table) {
        final error = await sending(_refusal(status, code, fields), status);

        expect(error, isA<EventChatRefusedException>(), reason: code);
        final refused = error! as EventChatRefusedException;
        expect(refused.code, code);
        expect(refused.statusCode, status);
        expect(refused.kind, RemoteFailureKind.refused);
        expect(
          refused.mutedUntil,
          code == EventChatRefusedException.muted ? DateTime.utc(2027) : null,
        );
        expect(
          refused.max,
          code == EventChatRefusedException.tooManyMentions ? 20 : null,
        );
      }
    });

    test('a host mute with no end has no mutedUntil', () async {
      final error = await sending(
        _refusal(403, EventChatRefusedException.muted, {'mutedUntil': null}),
        403,
      );

      expect((error! as EventChatRefusedException).mutedUntil, isNull);
    });

    test('a 404 with no code is transient', () async {
      // A server without the route answers Nest's enveloped 404.
      final error = await sending(
        jsonEncode({
          'statusCode': 404,
          'error': 'Not Found',
          'message': 'Cannot POST /api/events/e1/chat/messages',
        }),
        404,
      );

      expect(error, isA<EventChatTransientException>());
      expect(
        (error! as EventChatException).kind,
        RemoteFailureKind.notTheApi,
      );
    });

    test('a code without the envelope is not a refusal', () async {
      final error = await sending(
        jsonEncode({'code': EventChatRefusedException.off}),
        403,
      );

      expect(error, isA<EventChatTransientException>());
    });

    test('a code from elsewhere is not a refusal of the chat', () async {
      final error = await sending(_refusal(403, 'QUOTA_EXCEEDED'), 403);

      expect(error, isA<EventChatPermanentException>());
    });

    test('a 429 and a 500 are transient', () async {
      for (final status in [429, 500]) {
        expect(
          await sending(_refusal(status, 'EVENT_CHAT_OFF'), status),
          isA<EventChatTransientException>(),
        );
      }
    });

    test('no failure prints the text sent', () async {
      for (final (body, status) in [
        (_refusal(400, EventChatRefusedException.messageEmpty), 400),
        (_sent(_message()..['revision'] = 'SECRET'), 201),
        ('SECRET', 500),
      ]) {
        expect('${await sending(body, status)}', isNot(contains('SECRET')));
      }
    });
  });

  group('toString names ids, and no text', () {
    test('for a message, its quote and a page', () async {
      final page = await answering(
        _page([
          _message(
            body: 'SECRET',
            replyTo: {
              'id': 'm_0',
              'sequence': 1,
              'revision': 1,
              'body': 'SECRET',
              'author': null,
              'deletedAt': null,
            },
          ),
        ]),
      ).fetchMessages('e1');
      final message = page.messages.single;

      expect('$message', contains('m_1'));
      expect('${message.replyTo}', contains('m_0'));
      for (final printed in ['$message', '${message.replyTo}', '$page']) {
        expect(printed, isNot(contains('SECRET')));
      }
    });
  });
}
