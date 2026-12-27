import 'package:freezed_annotation/freezed_annotation.dart';

part 'chat_standing.freezed.dart';

/// Where the current user stands in one event's chat: how far they have read,
/// and how much is past that (#1439). The server gives it to that user alone.
@freezed
abstract class ChatStanding with _$ChatStanding {
  const factory ChatStanding({
    /// The sequence of the last message that counts as read.
    required int lastReadSequence,

    /// The messages past it, deleted ones and the user's own left out.
    required int unreadCount,
  }) = _ChatStanding;
  const ChatStanding._();

  /// Whether this takes the place of [held]. The read position never moves
  /// back, so the higher one stands, and an answer to a read sent before the
  /// chat was read can't bring its count back. At the same position this one
  /// does, as its count is the later.
  bool replaces(ChatStanding? held) =>
      held == null || lastReadSequence >= held.lastReadSequence;

  /// The one of this and [other] to keep where nothing says which was made
  /// first, as where a mark was answered while a read was out: the higher read
  /// position, and at the same one the higher count. New messages raise a
  /// count, and only a deletion lowers it, which the next read tells.
  ChatStanding mergedWith(ChatStanding? other) {
    if (other == null || other.lastReadSequence < lastReadSequence) return this;
    if (other.lastReadSequence > lastReadSequence) return other;
    return other.unreadCount > unreadCount ? other : this;
  }
}
