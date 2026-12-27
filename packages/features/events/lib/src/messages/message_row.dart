import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:events/src/widgets/event_unread_line.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

/// One event's chat on the Messages page (#1441): the event's title, when its
/// latest message was sent, whether it is cancelled or archived, and how much
/// of it is unread, as one button.
///
/// It carries no text from the chat, and no picture, as event rows have none.
class MessageRow extends StatelessWidget {
  const MessageRow({
    required this.chat,
    required this.now,
    required this.onOpen,
    required this.focusNode,
    super.key,
  });

  final ChatListEntry chat;

  /// The time a message's date is said at, which decides whether it names the
  /// year.
  final DateTime now;

  /// Opens the chat.
  final VoidCallback onOpen;

  /// The row's own node, for the page to hand focus to.
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final unread = chat.standing.unreadCount;
    final statuses = [
      if (chat.cancelledAt != null) l10n.eventsStatusCancelled,
      if (chat.archivedAt != null) l10n.eventsStatusArchived,
    ];

    return MergeSemantics(
      child: BgeRowFocusRing(
        focusNode: focusNode,
        builder: (context, tile) => ListTile(
          focusNode: tile.focusNode,
          onFocusChange: tile.onFocusChange,
          focusColor: tile.focusColor,
          onTap: tile.onTap(onOpen),
          title: Text(chat.title),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.messagesLastMessage(
                  eventWhenLabel(context, chat.lastMessageAt, now: now),
                ),
              ),
              if (statuses.isNotEmpty)
                // Joined differently for the eye and the ear, as an event
                // row's details are.
                Text(
                  statuses.join(l10n.eventsDetailSeparator),
                  semanticsLabel: statuses.join(
                    l10n.eventsDetailSpokenSeparator,
                  ),
                ),
              if (unread > 0) EventUnreadLine(count: unread),
            ],
          ),
        ),
      ),
    );
  }
}
