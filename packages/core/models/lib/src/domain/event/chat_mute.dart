import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/event/chat_message.dart';

part 'chat_mute.freezed.dart';

/// A host mute on someone in an event's chat, as those who run the event are
/// served it (#1128).
@freezed
abstract class ChatMute with _$ChatMute {
  const factory ChatMute({
    /// The person's row on the event, which the mute is set on.
    required String attendeeId,
    required DateTime mutedAt,
    required ChatAuthor user,

    /// Null while it holds until a host lifts it.
    DateTime? mutedUntil,
  }) = _ChatMute;
  const ChatMute._();

  /// Leaves out the person's name.
  @override
  String toString() =>
      'ChatMute(attendeeId: $attendeeId, mutedAt: $mutedAt, '
      'mutedUntil: $mutedUntil)';
}
