import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:models/src/domain/event/chat_standing.dart';

part 'chat_list_entry.freezed.dart';

/// One event chat the current user takes part in, as `GET /event-chats` lists
/// it (#1441). It carries no text from the chat.
@freezed
abstract class ChatListEntry with _$ChatListEntry {
  const factory ChatListEntry({
    /// What the event chat's routes take.
    required String eventId,

    /// The event's title.
    required String title,

    /// When the latest message was sent. It stands after that message is
    /// deleted, so a listed chat can have nothing left to read.
    required DateTime lastMessageAt,

    /// Where the user stands in this chat.
    required ChatStanding standing,
    String? image,
    DateTime? cancelledAt,
    DateTime? archivedAt,
  }) = _ChatListEntry;
}
