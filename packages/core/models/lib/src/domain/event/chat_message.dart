import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/user/person_name.dart';

part 'chat_message.freezed.dart';

/// Who wrote a chat message, as every reader of the event chat is served them
/// (#1128).
@freezed
abstract class ChatAuthor with _$ChatAuthor {
  const factory ChatAuthor({
    required String id,
    required String username,
    String? displayName,
    String? avatarUrl,
  }) = _ChatAuthor;
  const ChatAuthor._();

  /// The name to show: [displayName], else [username].
  String get name =>
      personName(displayName: displayName, username: username) ?? username;
}

/// The message another one replies to, as the reply carries it (#1128).
///
/// Its text is Markdown in which a mention is a bare `<@userId>`.
@freezed
abstract class ChatQuote with _$ChatQuote {
  const factory ChatQuote({
    required String id,
    required int sequence,

    /// The quoted message's revision, not the reply's.
    required int revision,

    /// Null once the message is deleted, or where this reader may not read it.
    String? body,

    /// Null once the account is deleted, or where this reader may not read
    /// the message.
    ChatAuthor? author,
    DateTime? deletedAt,
  }) = _ChatQuote;
  const ChatQuote._();

  /// True when this reader can't see the quoted message. A deleted one is
  /// deleted, whoever may read it, so it has a [deletedAt].
  bool get isUnavailable => body == null && author == null && deletedAt == null;

  /// Names the quoted message, and never its text.
  @override
  String toString() =>
      'ChatQuote(id: $id, sequence: $sequence, revision: $revision)';
}

/// The date a chat message was sent from, as it read then (#1128).
@freezed
abstract class ChatOccurrenceTag with _$ChatOccurrenceTag {
  const factory ChatOccurrenceTag({
    /// True once the date is removed from the event, which also nulls [id].
    required bool removed,
    String? id,
    String? label,

    /// Null while the date was undecided.
    DateTime? startDate,
  }) = _ChatOccurrenceTag;
}

/// A person a chat message mentions, by the names to show for them (#1128).
@freezed
abstract class ChatMention with _$ChatMention {
  const factory ChatMention({
    required String userId,
    required String username,
    String? displayName,
  }) = _ChatMention;
  const ChatMention._();

  /// The name to show: [displayName], else [username].
  String get name =>
      personName(displayName: displayName, username: username) ?? username;
}

/// One emoji on a chat message, and who reacted with it (#1437).
@freezed
abstract class ChatReaction with _$ChatReaction {
  const factory ChatReaction({
    /// As the server stores it, which can differ from the one sent.
    required String emoji,

    /// Whoever reacted with it, in the order they did.
    required List<String> userIds,
  }) = _ChatReaction;
  const ChatReaction._();

  /// Says how many reacted, and neither who nor with what.
  @override
  String toString() => 'ChatReaction(count: ${userIds.length})';
}

/// One message of an event chat (#1128).
///
/// Its [sequence] is its place in the chat. Its [revision] rises with every
/// edit, reaction and delete, but not when an account is deleted, its
/// author's or that of someone who reacted, or when its date is removed. So of
/// two copies with the same revision the later one holds.
@freezed
abstract class ChatMessage with _$ChatMessage {
  const factory ChatMessage({
    required String id,
    required String eventId,
    required int sequence,
    required int revision,
    required List<ChatMention> mentions,
    required DateTime createdAt,

    /// Markdown, in which a mention is `<@userId>`. Null once deleted.
    String? body,

    /// Null once the account is deleted.
    ChatAuthor? author,
    ChatQuote? replyTo,
    ChatOccurrenceTag? occurrence,

    /// One entry for each emoji, in the order the server gives them. Empty for
    /// a deleted message, and null where the server serves no reactions.
    List<ChatReaction>? reactions,

    /// The key it was sent with, which tells the sender their own.
    String? clientRequestId,
    DateTime? editedAt,
    DateTime? deletedAt,
  }) = _ChatMessage;
  const ChatMessage._();

  bool get isDeleted => deletedAt != null;

  /// Names the message, and never its text: it can reach a log or a crash
  /// report through a printed object.
  @override
  String toString() =>
      'ChatMessage(id: $id, eventId: $eventId, sequence: $sequence, '
      'revision: $revision, isDeleted: $isDeleted)';
}
