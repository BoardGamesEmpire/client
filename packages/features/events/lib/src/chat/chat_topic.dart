import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// The live topic of [eventId]'s chat (#1128).
String eventChatTopic(String eventId) => 'event:$eventId:chat';

/// Whether the reader may post, or edit their own message, and why not
/// (#1128).
final class ChatPermission extends Equatable {
  const ChatPermission({required this.allowed, this.refusal, this.mutedUntil});

  final bool allowed;

  /// The server's code for why not. Null while allowed.
  final String? refusal;

  /// When a host mute ends. Null while one holds until lifted, and for every
  /// other refusal.
  final DateTime? mutedUntil;

  static ChatPermission? _tryParse(Object? raw) {
    if (raw case {'allowed': true}) return const ChatPermission(allowed: true);
    if (raw case {'allowed': false, 'refusal': final String refusal}) {
      final until = raw['mutedUntil'];
      if (until == null) {
        return ChatPermission(allowed: false, refusal: refusal);
      }
      final mutedUntil = until is String ? DateTime.tryParse(until) : null;
      return mutedUntil == null
          ? null
          : ChatPermission(
              allowed: false,
              refusal: refusal,
              mutedUntil: mutedUntil,
            );
    }
    return null;
  }

  @override
  List<Object?> get props => [allowed, refusal, mutedUntil];
}

/// What the chat's live topic says the reader may do (#1128). No REST route
/// reports it.
final class ChatTopicState extends Equatable {
  const ChatTopicState({
    required this.post,
    required this.edit,
    required this.mayDeleteOwn,
    required this.moderates,
  });

  final ChatPermission post;
  final ChatPermission edit;
  final bool mayDeleteOwn;

  /// Whether to offer deleting other people's messages, and muting them.
  final bool moderates;

  /// The state of a join or of `topic:state`, or null when [raw] doesn't
  /// read.
  static ChatTopicState? tryParse(Object? raw) {
    if (raw case {
      'post': final Object? rawPost,
      'edit': final Object? rawEdit,
      'mayDeleteOwn': final bool mayDeleteOwn,
      'moderates': final bool moderates,
    }) {
      final post = ChatPermission._tryParse(rawPost);
      final edit = ChatPermission._tryParse(rawEdit);
      if (post != null && edit != null) {
        return ChatTopicState(
          post: post,
          edit: edit,
          mayDeleteOwn: mayDeleteOwn,
          moderates: moderates,
        );
      }
    }
    return null;
  }

  @override
  List<Object?> get props => [post, edit, mayDeleteOwn, moderates];
}

const Set<String> _messageFrames = {
  'chat:message_created',
  'chat:message_edited',
  'chat:message_deleted',
  'chat:reaction_changed',
};

/// The message in a `chat:message_created|edited|deleted` frame or a
/// `chat:reaction_changed` one, or null for any other frame, another event's
/// message, or one that doesn't read.
///
/// The frame's `data` is the message as REST serves it.
ChatMessage? chatFrameMessage(LiveTopicFrame frame, {required String eventId}) {
  if (!_messageFrames.contains(frame.event)) return null;
  try {
    final message = mapChatMessage(frame.data);
    return message.eventId == eventId ? message : null;
  } on FormatException {
    return null;
  }
}

/// Who a `chat:typing` frame says is typing (#1438), by user id, or null for
/// any other frame and for one that doesn't read.
String? chatTypingUser(LiveTopicFrame frame) {
  if (frame.event != 'chat:typing') return null;
  return switch (frame.data) {
    {'userId': final String userId} when userId.isNotEmpty => userId,
    _ => null,
  };
}
