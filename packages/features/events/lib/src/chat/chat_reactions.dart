import 'package:models/domain.dart';

/// One emoji on one message (#1437).
typedef ReactionKey = ({String messageId, String emoji});

/// [message]'s reactions, with the viewer's own in flight laid over them
/// (#1437): each in [reacting] is shown as the viewer last wished it.
///
/// A new emoji goes last, and one left by its last user goes. Null stays null,
/// as nothing can be laid over a message from a server without reactions. A
/// deleted message has none.
List<ChatReaction>? shownReactions(
  ChatMessage message, {
  required String? viewerId,
  required Map<ReactionKey, bool> reacting,
}) {
  final served = message.reactions;
  if (served == null) return null;
  if (message.isDeleted) return const [];
  if (viewerId == null) return served;

  var shown = served;
  for (final MapEntry(key: (:messageId, :emoji), value: on)
      in reacting.entries) {
    if (messageId != message.id) continue;
    final held = shown.where((each) => each.emoji == emoji).firstOrNull;
    if ((held?.userIds.contains(viewerId) ?? false) == on) continue;
    shown = [
      for (final each in shown)
        if (each.emoji != emoji)
          each
        else if (on)
          each.copyWith(userIds: [...each.userIds, viewerId])
        else if (each.userIds.length > 1)
          each.copyWith(
            userIds: [
              for (final id in each.userIds)
                if (id != viewerId) id,
            ],
          ),
      if (on && held == null) ChatReaction(emoji: emoji, userIds: [viewerId]),
    ];
  }
  return shown;
}
