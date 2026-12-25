import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

/// The names of the people and the dates an event's chat mentions (#1128).
final class ChatNames {
  ChatNames({
    required ChatTimeline timeline,
    required List<EventAttendee> roster,
    required this.dates,
    required this.now,
  }) : _people = {
         for (final attendee in roster)
           if ((attendee.userId, attendee.name) case (
             final id?,
             final name?,
           ))
             id: name,
         // A message says it as it stands now.
         for (final message in timeline.messages) ...{
           if (message.replyTo?.author case final author?)
             author.id: author.name,
           for (final mention in message.mentions) mention.userId: mention.name,
           if (message.author case final author?) author.id: author.name,
         },
       };

  final Map<String, String> _people;

  /// The event's dates, as far as this device knows them.
  final List<EventOccurrence> dates;

  final DateTime now;

  /// The name for a mention of [userId], or the id for someone unknown.
  String mention(String userId) => _people[userId] ?? userId;

  /// The name of [userId], or null for someone unknown.
  String? person(String userId) => _people[userId];

  /// The name of a message's [author], who may have deleted their account.
  static String author(EventsLocalizations l10n, ChatAuthor? author) =>
      author?.name ?? l10n.eventsChatDeletedUser;

  /// The name of the date with [occurrenceId].
  String date(BuildContext context, String occurrenceId) {
    for (final date in dates) {
      if (date.id == occurrenceId) {
        return eventDateName(context, date, now: now);
      }
    }
    return EventsLocalizations.of(context).eventsChatUnknownDate;
  }

  /// The words that tag a message with a date.
  String tag(BuildContext context, ChatOccurrenceTag tag) {
    final l10n = EventsLocalizations.of(context);
    final label = tag.label?.trim();
    if (label != null && label.isNotEmpty) return l10n.eventsChatDateTag(label);
    if (tag.startDate case final start?) {
      return l10n.eventsChatDateTag(eventWhenLabel(context, start, now: now));
    }
    final id = tag.id;
    if (tag.removed || id == null) return l10n.eventsChatDateTagRemoved;
    return l10n.eventsChatDateTag(date(context, id));
  }

  /// When a message was sent: the time alone for one of today's.
  String when(BuildContext context, DateTime instant) {
    final local = instant.toLocal();
    return DateUtils.isSameDay(local, now.toLocal())
        ? eventTimeOfDayLabel(context, local)
        : eventWhenLabel(context, local, now: now);
  }

  /// [body], Markdown, as one line of plain words.
  String plain(EventsLocalizations l10n, String body) => BgeMarkdown.plainText(
    body,
    imageAltLabel: l10n.eventsChatImage,
    mentionName: mention,
  );

  /// What stands for [quote]'s text in a line that quotes it.
  String quoted(EventsLocalizations l10n, ChatQuote quote) {
    if (quote.isUnavailable) return l10n.eventsChatUnavailable;
    if (quote.body case final body?) return plain(l10n, body);
    return l10n.eventsChatDeleted;
  }
}
