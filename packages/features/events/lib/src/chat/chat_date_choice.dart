import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';

/// Narrows an event's chat to one of the event's dates, or shows all of it
/// (#1128). For an event with two dates or more.
class ChatDateChoice extends StatelessWidget {
  const ChatDateChoice({
    required this.names,
    required this.occurrenceId,
    required this.onChosen,
    super.key,
  });

  /// Key on the button.
  static const Key buttonKey = Key('event_chat.dates');

  /// Key on a date's item, by its id, or the whole chat's, by null.
  static Key itemKey(String? occurrenceId) =>
      Key('event_chat.date_${occurrenceId ?? 'all'}');

  final ChatNames names;

  /// The date shown, or null for the whole chat.
  final String? occurrenceId;

  final ValueChanged<String?> onChosen;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    String label(String? id) =>
        id == null ? l10n.eventsChatAllDates : names.date(context, id);

    return BgeChoiceMenu<String?>.icon(
      choices: [null, for (final date in names.dates) date.id],
      chosen: occurrenceId,
      labelOf: label,
      icon: occurrenceId == null ? Icons.event_note : Icons.event_available,
      tooltip: l10n.eventsChatDates(label(occurrenceId)),
      onChosen: onChosen,
      buttonKey: buttonKey,
      itemKey: itemKey,
    );
  }
}
