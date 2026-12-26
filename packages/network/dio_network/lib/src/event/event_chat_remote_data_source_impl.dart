import 'package:dio/dio.dart';
import 'package:dio_network/src/network/api_error_envelope.dart';
import 'package:dio_network/src/network/json_reads.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [EventChatRemoteDataSource] over a **per-server** Dio instance (#1128),
/// built as `EventInviteRemoteDataSourceImpl` is. It does not build or own its
/// Dio.
///
/// Failure taxonomy per the [EventChatRemoteDataSource] contract.
class EventChatRemoteDataSourceImpl implements EventChatRemoteDataSource {
  const EventChatRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  /// The server's bound on `clientRequestId`.
  static const int _maxClientRequestIdLength = 128;

  /// See `DataGatewayRemoteDataSourceImpl._plainBody`.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  static const _failures = _ChatFailures();

  @override
  Future<ChatPage> fetchMessages(
    String eventId, {
    int? before,
    int? after,
    String? occurrenceId,
    int limit = 50,
  }) {
    checkPathId(eventId, name: 'eventId');
    if (occurrenceId != null) {
      checkIdNotEmpty(occurrenceId, name: 'occurrenceId');
    }
    if (before != null && after != null) {
      throw ArgumentError.value(after, 'after', 'not together with before');
    }
    if (before != null && before < 1) {
      throw ArgumentError.value(before, 'before', 'must be at least 1');
    }
    if (after != null && after < 0) {
      throw ArgumentError.value(after, 'after', 'must not be negative');
    }
    if (limit < 1 || limit > EventChatRemoteDataSource.maxPageSize) {
      throw ArgumentError.value(
        limit,
        'limit',
        'must be between 1 and ${EventChatRemoteDataSource.maxPageSize}',
      );
    }
    return sendForParsed(
      () => _dio.get<String>(
        _messages(eventId),
        options: _plainBody,
        queryParameters: {
          'before': ?before,
          'after': ?after,
          'occurrenceId': ?occurrenceId,
          'limit': limit,
        },
      ),
      action: 'Event chat messages',
      family: _failures,
      map: _page,
    );
  }

  @override
  Future<ChatMessage> send(
    String eventId, {
    required String body,
    required String clientRequestId,
    String? replyToId,
    String? occurrenceId,
  }) {
    checkPathId(eventId, name: 'eventId');
    checkClientRequestId(clientRequestId, maxLength: _maxClientRequestIdLength);
    if (replyToId != null) checkIdNotEmpty(replyToId, name: 'replyToId');
    if (occurrenceId != null) {
      checkIdNotEmpty(occurrenceId, name: 'occurrenceId');
    }
    _checkBody(body);
    return sendForParsed(
      () => _dio.post<String>(
        _messages(eventId),
        options: _plainBody,
        data: {
          'body': body,
          'clientRequestId': clientRequestId,
          'replyToId': ?replyToId,
          'occurrenceId': ?occurrenceId,
        },
      ),
      action: 'Event chat send',
      family: _failures,
      map: _written,
    );
  }

  @override
  Future<ChatMessage> edit(
    String eventId,
    String messageId, {
    required String body,
  }) {
    checkPathId(eventId, name: 'eventId');
    checkPathId(messageId, name: 'messageId');
    _checkBody(body);
    return sendForParsed(
      () => _dio.patch<String>(
        _message(eventId, messageId),
        options: _plainBody,
        data: {'body': body},
      ),
      action: 'Event chat edit',
      family: _failures,
      map: _written,
    );
  }

  @override
  Future<ChatMessage> delete(String eventId, String messageId) {
    checkPathId(eventId, name: 'eventId');
    checkPathId(messageId, name: 'messageId');
    return sendForParsed(
      () => _dio.delete<String>(
        _message(eventId, messageId),
        options: _plainBody,
      ),
      action: 'Event chat delete',
      family: _failures,
      map: _written,
    );
  }

  @override
  Future<ChatMessage> react(String eventId, String messageId, String emoji) {
    final path = _reaction(eventId, messageId, emoji);
    return sendForParsed(
      () => _dio.put<String>(path, options: _plainBody),
      action: 'Event chat reaction',
      family: _failures,
      map: _written,
    );
  }

  @override
  Future<ChatMessage> unreact(String eventId, String messageId, String emoji) {
    final path = _reaction(eventId, messageId, emoji);
    return sendForParsed(
      () => _dio.delete<String>(path, options: _plainBody),
      action: 'Event chat reaction removal',
      family: _failures,
      map: _written,
    );
  }

  @override
  Future<ChatStanding> markRead(String eventId, int sequence) {
    checkPathId(eventId, name: 'eventId');
    if (sequence < 1) {
      throw ArgumentError.value(sequence, 'sequence', 'must be at least 1');
    }
    return sendForParsed(
      () => _dio.put<String>(
        '${_chat(eventId)}/read-position',
        options: _plainBody,
        data: {'sequence': sequence},
      ),
      action: 'Event chat read position',
      family: _failures,
      map: (body) => mapChatStanding(body['chat']),
    );
  }

  @override
  Future<List<ChatMute>> fetchMutes(String eventId) {
    checkPathId(eventId, name: 'eventId');
    return sendForParsed(
      () => _dio.get<String>(_mutes(eventId), options: _plainBody),
      action: 'Event chat mutes',
      family: _failures,
      map: (body) => switch (body['mutes']) {
        final List<Object?> mutes => [
          for (final mute in mutes) mapChatMute(mute),
        ],
        _ => throw const FormatException('"mutes" is not a list'),
      },
    );
  }

  @override
  Future<ChatMute> mute(String eventId, String attendeeId, {DateTime? until}) {
    checkPathId(eventId, name: 'eventId');
    checkPathId(attendeeId, name: 'attendeeId');
    return sendForParsed(
      () => _dio.put<String>(
        _muteOf(eventId, attendeeId),
        options: _plainBody,
        data: {'until': ?until?.toUtc().toIso8601String()},
      ),
      action: 'Event chat mute',
      family: _failures,
      map: (body) => mapChatMute(body['mute']),
    );
  }

  @override
  Future<void> unmute(String eventId, String attendeeId) {
    checkPathId(eventId, name: 'eventId');
    checkPathId(attendeeId, name: 'attendeeId');
    return sendForJson(
      () => _dio.delete<String>(
        _muteOf(eventId, attendeeId),
        options: _plainBody,
      ),
      action: 'Event chat unmute',
      family: _failures,
      readBody: false,
    );
  }

  @override
  Future<PaginatedResult<ChatListEntry>> fetchChats({
    int page = 1,
    int limit = 25,
    bool includeArchived = false,
  }) {
    checkPage(
      page: page,
      limit: limit,
      maxSize: EventChatRemoteDataSource.maxPageSize,
      maxDepth: serverMaxPageDepth,
    );
    return sendForParsed(
      () => _dio.get<String>(
        '/api/event-chats',
        options: _plainBody,
        queryParameters: {
          'page': page,
          'limit': limit,
          if (includeArchived) 'includeArchived': true,
        },
      ),
      action: 'Event chat list',
      family: _failures,
      map: (body) => PaginatedResult.fromEnvelope(
        body,
        key: 'chats',
        item: mapChatListEntry,
      ),
    );
  }

  static void _checkBody(String body) {
    final length = serverStringLength(body);
    if (length > EventChatRemoteDataSource.maxBodyLength) {
      // The length, never the text: the error prints its value.
      throw ArgumentError.value(
        length,
        'body',
        'longer than ${EventChatRemoteDataSource.maxBodyLength} characters',
      );
    }
  }

  /// The message a write answers with.
  static ChatMessage _written(Map<String, dynamic> json) =>
      mapChatMessage(json['chatMessage']);

  static String _message(String eventId, String messageId) =>
      '${_messages(eventId)}/${Uri.encodeComponent(messageId)}';

  static String _reaction(String eventId, String messageId, String emoji) {
    checkPathId(eventId, name: 'eventId');
    checkPathId(messageId, name: 'messageId');
    checkPathEmoji(emoji);
    return '${_message(eventId, messageId)}/reactions/'
        '${Uri.encodeComponent(emoji)}';
  }

  static String _messages(String eventId) => '${_chat(eventId)}/messages';

  static String _muteOf(String eventId, String attendeeId) =>
      '${_mutes(eventId)}/${Uri.encodeComponent(attendeeId)}';

  static String _mutes(String eventId) => '${_chat(eventId)}/mutes';

  static String _chat(String eventId) =>
      '/api/events/${Uri.encodeComponent(eventId)}/chat';

  static ChatPage _page(Map<String, dynamic> body) {
    final messages = body['messages'];
    if (messages is! List) {
      throw const FormatException('"messages" is not a list');
    }
    final hasMore = requireObject(body['pagination'], 'pagination')['hasMore'];
    if (hasMore is! bool) {
      throw const FormatException('"pagination.hasMore" is not a boolean');
    }
    return (
      messages: [for (final message in messages) mapChatMessage(message)],
      hasMore: hasMore,
    );
  }
}

/// A refusal is one the chat coded: an envelope with a `code` of its own. A
/// 404 without one is left to the shared reading, which keeps it transient, as
/// a server without these routes answers it.
class _ChatFailures extends RemoteFailureFamily<EventChatException> {
  const _ChatFailures()
    : super(
        transient: EventChatTransientException.new,
        permanent: EventChatPermanentException.new,
      );

  @override
  EventChatException? refused(RemoteRefusal refusal) {
    final code = apiErrorField(refusal.body, 'code');
    if (!refusal.fromApi || code == null || !code.startsWith('EVENT_CHAT_')) {
      return null;
    }
    // The refusal's own fields sit beside `code`, at the top of the body.
    final body = probeJsonBody(refusal.body);
    final max = body is Map ? body['max'] : null;
    return EventChatRefusedException(
      refusal.message,
      statusCode: refusal.status,
      code: code,
      mutedUntil: DateTime.tryParse(
        apiErrorField(refusal.body, 'mutedUntil') ?? '',
      ),
      max: max is int ? max : null,
      cause: refusal.cause,
    );
  }
}
