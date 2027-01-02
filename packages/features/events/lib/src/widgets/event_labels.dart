import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:events/src/detail/date_end.dart';
import 'package:events/src/detail/event_live_date.dart';
import 'package:events/src/overview/event_groups.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

// The words for an event's values, where the overview and the detail screen
// show them (#497, #498).
//
// Each enum label is null for `unknown`, a value a newer server sent: the
// caller leaves its line out rather than guess at what it means.

/// The kind of event the host chose.
String? eventTypeLabel(EventsLocalizations l10n, EventType type) =>
    switch (type) {
      EventType.adultsOnly => l10n.eventsTypeAdultsOnly,
      EventType.casualGathering => l10n.eventsTypeCasualGathering,
      EventType.competitivePlay => l10n.eventsTypeCompetitivePlay,
      EventType.familyNight => l10n.eventsTypeFamilyNight,
      EventType.kidFriendly => l10n.eventsTypeKidFriendly,
      EventType.learningSession => l10n.eventsTypeLearningSession,
      EventType.longGameDay => l10n.eventsTypeLongGameDay,
      EventType.mixedAges => l10n.eventsTypeMixedAges,
      EventType.partyGames => l10n.eventsTypePartyGames,
      EventType.strategyNight => l10n.eventsTypeStrategyNight,
      EventType.unknown => null,
    };

/// A rule a date sets for itself, as the date's row names it (#1010).
String dateRuleLabel(EventsLocalizations l10n, DateRule rule) => switch (rule) {
  DateRule.gameAdditionMode => l10n.eventsDateRuleGameAddition,
  DateRule.voteThreshold => l10n.eventsDateRuleThreshold,
  DateRule.voteQuorum => l10n.eventsDateRuleQuorum,
  DateRule.votingWindow => l10n.eventsDateRuleWindow,
};

/// Where the event stands in its life.
String? eventStatusLabel(EventsLocalizations l10n, EventStatus status) =>
    switch (status) {
      EventStatus.archived => l10n.eventsStatusArchived,
      EventStatus.cancelled => l10n.eventsStatusCancelled,
      EventStatus.completed => l10n.eventsStatusCompleted,
      EventStatus.ongoing => l10n.eventsStatusOngoing,
      EventStatus.planning => l10n.eventsStatusPlanning,
      EventStatus.scheduled => l10n.eventsStatusScheduled,
      EventStatus.unknown => null,
    };

/// Who may see the event.
String? eventReachLabel(EventsLocalizations l10n, Reach reach) =>
    switch (reach) {
      Reach.extendedNetwork => l10n.eventsReachExtendedNetwork,
      Reach.friends => l10n.eventsReachFriends,
      Reach.friendsOfFriends => l10n.eventsReachFriendsOfFriends,
      Reach.private => l10n.eventsReachPrivate,
      Reach.public => l10n.eventsReachPublic,
      Reach.unknown => null,
    };

/// A role as a noun phrase with its article ("the host", "a guest"), for
/// the viewer's role line, which puts it in a sentence.
String? eventRolePhrase(EventsLocalizations l10n, EventRole role) =>
    switch (role) {
      EventRole.host => l10n.eventsRoleHost,
      EventRole.coHost => l10n.eventsRoleCoHost,
      EventRole.organizer => l10n.eventsRoleOrganizer,
      EventRole.moderator => l10n.eventsRoleModerator,
      EventRole.participant => l10n.eventsRoleParticipant,
      EventRole.guest => l10n.eventsRoleGuest,
      EventRole.spectator => l10n.eventsRoleSpectator,
      EventRole.unknown => null,
    };

/// A role as a label ("Host", "Guest"), beside a name on the roster.
String? eventRoleLabel(EventsLocalizations l10n, EventRole role) =>
    switch (role) {
      EventRole.host => l10n.eventsRoleLabelHost,
      EventRole.coHost => l10n.eventsRoleLabelCoHost,
      EventRole.organizer => l10n.eventsRoleLabelOrganizer,
      EventRole.moderator => l10n.eventsRoleLabelModerator,
      EventRole.participant => l10n.eventsRoleLabelParticipant,
      EventRole.guest => l10n.eventsRoleLabelGuest,
      EventRole.spectator => l10n.eventsRoleLabelSpectator,
      EventRole.unknown => null,
    };

/// Where one of the event's dates stands.
String? occurrenceStatusLabel(
  EventsLocalizations l10n,
  OccurrenceStatus status,
) => switch (status) {
  OccurrenceStatus.proposed => l10n.eventsOccurrenceProposed,
  OccurrenceStatus.confirmed => l10n.eventsOccurrenceConfirmed,
  OccurrenceStatus.declined => l10n.eventsOccurrenceDeclined,
  OccurrenceStatus.cancelled => l10n.eventsOccurrenceCancelled,
  OccurrenceStatus.unknown => null,
};

/// Whether a date is live or has ended, as its row says it (#1302), with
/// [until], the time it ends, already formatted, where a live date has one to
/// say. Null for a date not open yet, and for a state this client can't read:
/// its row says where the date stands instead.
String? liveStateLabel(
  EventsLocalizations l10n,
  OccurrenceLiveState state, {
  String? until,
}) => switch (state) {
  OccurrenceLiveState.live =>
    until == null
        ? l10n.eventsOccurrenceLive
        : l10n.eventsOccurrenceLiveUntil(until),
  OccurrenceLiveState.ended => l10n.eventsOccurrenceEnded,
  OccurrenceLiveState.notOpen || OccurrenceLiveState.unknown => null,
};

/// An answer to the invitation: the user's own on a row, and each
/// attendee's on the roster. Null too where there is no answer to show.
String? eventRsvpLabel(
  EventsLocalizations l10n,
  EventParticipationStatus? status,
) => switch (status) {
  EventParticipationStatus.attending => l10n.eventsRsvpAttending,
  EventParticipationStatus.maybe => l10n.eventsRsvpMaybe,
  EventParticipationStatus.notAttending => l10n.eventsRsvpNotAttending,
  EventParticipationStatus.invited => l10n.eventsRsvpInvited,
  EventParticipationStatus.unknown || null => null,
};

/// An answer to a date's availability poll (#507): the viewer's own on a
/// date's chips, and each person's on who answered. Null too where there is
/// no answer to show.
String? availabilityResponseLabel(
  EventsLocalizations l10n,
  AvailabilityResponse? response,
) => switch (response) {
  AvailabilityResponse.available => l10n.eventsPollAvailable,
  AvailabilityResponse.maybe => l10n.eventsPollMaybe,
  AvailabilityResponse.unavailable => l10n.eventsPollUnavailable,
  AvailabilityResponse.unknown || null => null,
};

/// When [instant] falls, as an event's row says it (#497): the day in
/// device-local time, with the year only when it isn't [now]'s, then the
/// time of day ([eventTimeOfDayLabel]).
///
/// One function for the row and the detail screen's dates (#498), so the
/// two never say the same moment two ways.
String eventWhenLabel(
  BuildContext context,
  DateTime instant, {
  required DateTime now,
}) {
  final l10n = EventsLocalizations.of(context);
  // The server stamps it in UTC; the user goes on their own day.
  final local = instant.toLocal();
  final time = eventTimeOfDayLabel(context, local);
  return local.year == now.toLocal().year
      ? l10n.eventsWhen(local, time)
      : l10n.eventsWhenWithYear(local, time);
}

/// When [row]'s event happens, as its row and its card say it (#497, #669):
/// its date ([eventWhenLabel]), else that it is live, else that a date is
/// being chosen, or that the poll has none left to choose (#656), else that
/// it has none.
String eventRowWhenLabel(
  BuildContext context,
  EventsLocalizations l10n,
  EventRow row, {
  required DateTime now,
}) {
  final date = row.date;
  if (date == null) {
    if (row.needsNewDate) return l10n.eventsNeedsNewDate;
    return row.dateBeingChosen
        ? l10n.eventsDateBeingChosen
        : l10n.eventsNoDateYet;
  }
  final start = date.startDate;
  // `groupEvents` counts a date with no start only while it is live (#1302).
  if (start == null) return l10n.eventsOccurrenceLive;
  return eventWhenLabel(context, start, now: now);
}

/// Whether [row]'s event is cancelled, where it is, whose it is and whether
/// the user is going, in that order, as its row and its card list them
/// (#497, #669). Each is left out when it isn't known, so an empty list means
/// there is no line to draw. A cancelled event says so in words, first, so
/// the status is never colour alone and a screen reader reads it before the
/// rest (#502).
List<String> eventRowDetails(EventsLocalizations l10n, EventRow row) => [
  if (row.cancelled) l10n.eventsStatusCancelled,
  ?row.venue,
  ?row.householdName,
  // An answer this client can't read is not a guess at one.
  ?eventRsvpLabel(l10n, row.rsvp),
];

/// What the dialogs and a date's menu call [occurrence]: its label, else
/// when it starts, as its entry on the detail says it, else that it has no
/// date yet.
String eventDateName(
  BuildContext context,
  EventOccurrence occurrence, {
  required DateTime now,
}) {
  final label = occurrence.label?.trim();
  if (label != null && label.isNotEmpty) return label;
  final start = occurrence.startDate;
  if (start != null) return eventWhenLabel(context, start, now: now);
  return EventsLocalizations.of(context).eventsNoDateYet;
}

/// [instant] as the time of day where it falls on [day]'s local day, and as
/// a full date and time where it doesn't, or there is no [day]: a night past
/// midnight would otherwise seem to end before it starts.
String eventMomentLabel(
  BuildContext context,
  DateTime instant, {
  required DateTime now,
  DateTime? day,
}) {
  final from = day?.toLocal();
  final to = instant.toLocal();
  final sameDay =
      from != null &&
      from.year == to.year &&
      from.month == to.month &&
      from.day == to.day;
  return sameDay
      ? eventTimeOfDayLabel(context, to)
      : eventWhenLabel(context, to, now: now);
}

/// Where [occurrence] stands as of [now], for its entry on the event and for
/// its own page (#498, #1302). A Confirmed date that is live, or has ended,
/// says that in place of Confirmed, and a proposed one gone by says it
/// passed. Null for a status this client can't read.
String? occurrenceStandingLabel(
  BuildContext context,
  EventOccurrence occurrence, {
  required DateTime now,
}) {
  final l10n = EventsLocalizations.of(context);
  final endsAt = occurrence.endsAt;
  final liveState = occurrence.status == OccurrenceStatus.confirmed
      ? liveStateAt(occurrence, now)
      : OccurrenceLiveState.notOpen;
  return liveStateLabel(
        l10n,
        liveState,
        until: endsAt == null
            ? null
            : eventMomentLabel(context, endsAt, day: now, now: now),
      ) ??
      (proposalHasPassed(occurrence, now)
          ? l10n.eventsOccurrencePassed
          : occurrenceStatusLabel(l10n, occurrence.status));
}

/// The device-local time of day of [instant].
///
/// From [MaterialLocalizations.formatTimeOfDay], told the platform's 24-hour
/// setting, rather than from `intl`: `intl` follows the locale alone, so a
/// user who set 24-hour time on a 12-hour locale would get the 12-hour form.
String eventTimeOfDayLabel(BuildContext context, DateTime instant) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(instant.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// The words for an event's or a collection entry's [state] on the shared
/// sync badge (#47).
String eventSyncLabel(EventsLocalizations l10n, BgeSyncState state) =>
    switch (state) {
      BgeSyncState.waiting => l10n.eventsNotSynced,
      BgeSyncState.stuck => l10n.eventsCouldNotSync,
    };
