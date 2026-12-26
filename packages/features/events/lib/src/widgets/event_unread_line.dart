import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// How many of a chat's messages the user hasn't read (#1439), written out, so
/// that sight and a screen reader get the same thing and nothing is capped.
///
/// The text has no semantics node of its own, so a row that merges its
/// semantics reads it with the rest of the row. A row with nothing unread has
/// no line at all.
class EventUnreadLine extends StatelessWidget {
  const EventUnreadLine({required this.count, super.key})
    : assert(count > 0, 'nothing unread is no line');

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelMedium;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Sized as the text is, and in the accent for what is new: the words
        // beside it say the same, so they keep the plain text colour.
        Icon(
          Icons.mark_chat_unread_outlined,
          size: MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 0),
          color: theme.colorScheme.tertiary,
        ),
        const BgeGap.xs(axis: Axis.horizontal),
        Flexible(
          child: Text(
            EventsLocalizations.of(context).eventsChatUnread(count),
            style: style?.copyWith(color: theme.colorScheme.onSurface),
          ),
        ),
      ],
    );
  }
}
