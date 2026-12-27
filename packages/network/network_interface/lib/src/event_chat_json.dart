import 'package:models/domain.dart';

/// A chat message as the chat's REST routes and live frames serve it (#1128).
///
/// It is here, not beside the Dio remote, because the events feature reads
/// frames with it.
///
/// Throws [FormatException] when [raw] doesn't read. The exception names the
/// field and never its value, which may be a message's text.
ChatMessage mapChatMessage(Object? raw) {
  final json = _object(raw, 'chatMessage');
  return ChatMessage(
    id: _string(json, 'id'),
    eventId: _string(json, 'eventId'),
    sequence: _int(json, 'sequence'),
    revision: _int(json, 'revision'),
    body: _stringOrNull(json, 'body'),
    author: _ifPresent(json, 'author', _author),
    replyTo: _ifPresent(json, 'replyTo', _quote),
    occurrence: _ifPresent(json, 'occurrence', _occurrence),
    mentions: [
      for (final mention in _list(json, 'mentions')) _mention(mention),
    ],
    reactions: json['reactions'] == null
        ? null
        : [
            for (final reaction in _list(json, 'reactions'))
              _reaction(reaction),
          ],
    clientRequestId: _stringOrNull(json, 'clientRequestId'),
    createdAt: _date(json, 'createdAt'),
    editedAt: _dateOrNull(json, 'editedAt'),
    deletedAt: _dateOrNull(json, 'deletedAt'),
  );
}

/// A host mute as the chat's REST routes serve it (#1128). Throws as
/// [mapChatMessage] does.
ChatMute mapChatMute(Object? raw) {
  final json = _object(raw, 'mute');
  return ChatMute(
    attendeeId: _string(json, 'attendeeId'),
    mutedAt: _date(json, 'mutedAt'),
    mutedUntil: _dateOrNull(json, 'mutedUntil'),
    user: _author(json['user']),
  );
}

/// Where the user stands in a chat, as event reads and the answer to marking it
/// read serve it (#1439). Throws as [mapChatMessage] does.
ChatStanding mapChatStanding(Object? raw) {
  final json = _object(raw, 'chat');
  return ChatStanding(
    lastReadSequence: _int(json, 'lastReadSequence'),
    unreadCount: _int(json, 'unreadCount'),
  );
}

/// One row of the list of chats the user takes part in (#1441). Throws as
/// [mapChatMessage] does.
ChatListEntry mapChatListEntry(Object? raw) {
  final json = _object(raw, 'chats');
  final event = _object(json['event'], 'event');
  return ChatListEntry(
    eventId: _string(event, 'id'),
    title: _string(event, 'title'),
    image: _stringOrNull(event, 'image'),
    cancelledAt: _dateOrNull(event, 'cancelledAt'),
    archivedAt: _dateOrNull(event, 'archivedAt'),
    lastMessageAt: _date(json, 'lastMessageAt'),
    standing: mapChatStanding(json['chat']),
  );
}

ChatAuthor _author(Object? raw) {
  final json = _object(raw, 'author');
  return ChatAuthor(
    id: _string(json, 'id'),
    username: _string(json, 'username'),
    displayName: _stringOrNull(json, 'displayName'),
    avatarUrl: _stringOrNull(json, 'avatarUrl'),
  );
}

ChatQuote _quote(Object? raw) {
  final json = _object(raw, 'replyTo');
  return ChatQuote(
    id: _string(json, 'id'),
    sequence: _int(json, 'sequence'),
    revision: _int(json, 'revision'),
    body: _stringOrNull(json, 'body'),
    author: _ifPresent(json, 'author', _author),
    deletedAt: _dateOrNull(json, 'deletedAt'),
  );
}

ChatOccurrenceTag _occurrence(Object? raw) {
  final json = _object(raw, 'occurrence');
  return ChatOccurrenceTag(
    id: _stringOrNull(json, 'id'),
    label: _stringOrNull(json, 'label'),
    startDate: _dateOrNull(json, 'startDate'),
    removed: _bool(json, 'removed'),
  );
}

ChatMention _mention(Object? raw) {
  final json = _object(raw, 'mentions');
  return ChatMention(
    userId: _string(json, 'userId'),
    username: _string(json, 'username'),
    displayName: _stringOrNull(json, 'displayName'),
  );
}

ChatReaction _reaction(Object? raw) {
  final json = _object(raw, 'reactions');
  return ChatReaction(
    emoji: _string(json, 'emoji'),
    userIds: [
      for (final id in _list(json, 'userIds'))
        if (id is String) id else _refuse('userIds', 'a list of strings'),
    ],
  );
}

Map<Object?, Object?> _object(Object? raw, String field) =>
    raw is Map<Object?, Object?> ? raw : _refuse(field, 'an object');

T? _ifPresent<T>(
  Map<Object?, Object?> json,
  String field,
  T Function(Object?) map,
) => switch (json[field]) {
  null => null,
  final value => map(value),
};

List<Object?> _list(Map<Object?, Object?> json, String field) =>
    switch (json[field]) {
      final List<Object?> value => value,
      _ => _refuse(field, 'a list'),
    };

String _string(Map<Object?, Object?> json, String field) =>
    switch (json[field]) {
      final String value => value,
      _ => _refuse(field, 'a string'),
    };

String? _stringOrNull(Map<Object?, Object?> json, String field) =>
    json[field] == null ? null : _string(json, field);

int _int(Map<Object?, Object?> json, String field) => switch (json[field]) {
  final int value => value,
  _ => _refuse(field, 'a whole number'),
};

bool _bool(Map<Object?, Object?> json, String field) => switch (json[field]) {
  final bool value => value,
  _ => _refuse(field, 'a boolean'),
};

// `DateTime.parse` would put the value in its exception.
DateTime _date(Map<Object?, Object?> json, String field) =>
    DateTime.tryParse(_string(json, field)) ?? _refuse(field, 'a timestamp');

DateTime? _dateOrNull(Map<Object?, Object?> json, String field) =>
    json[field] == null ? null : _date(json, field);

Never _refuse(String field, String expected) =>
    throw FormatException('"$field" is not $expected');
