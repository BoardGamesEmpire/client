import 'package:equatable/equatable.dart';
import 'package:events/src/detail/date_end.dart';
import 'package:events/src/detail/event_live_date.dart';
import 'package:events/src/detail/event_status_now.dart';
import 'package:models/domain.dart';

/// The overview's groups (#497), in the order it shows them. Each one's
/// [name] is the route segment of its own page.
///
/// [archived] holds the events the host has archived (#502), whatever their
/// dates; no other group does.
enum EventGroup { upcoming, planning, past, archived }

/// One event as the overview shows it (#497): the group it falls in, the
/// date it shows, and the rest of its row.
final class EventRow extends Equatable {
  const EventRow({
    required this.event,
    required this.group,
    this.date,
    this.dateBeingChosen = false,
    this.needsNewDate = false,
    this.cancelled = false,
    this.venue,
    this.householdName,
    this.rsvp,
    this.unread = 0,
  });

  final Event event;
  final EventGroup group;

  /// The date the row shows, out of the dates its event counts: for an
  /// upcoming event a live date (#1302), else the soonest that hasn't ended.
  /// For a past or archived one, the latest. Those are its confirmed dates,
  /// or for a cancelled event the dates its cancel took away, so a cancelled
  /// row shows a cancelled date (#502). Null in planning, where the event has
  /// none, and for an archived event with none.
  final EventOccurrence? date;

  /// Whether a planning row's date is being chosen, which is true of a Poll
  /// event only, and not of a cancelled one: its cancel declined every
  /// proposed date. Nor of one with no date left to choose ([needsNewDate]).
  /// Any other event with no date has no date yet: nobody is choosing one.
  /// Always false outside planning.
  final bool dateBeingChosen;

  /// Whether a planning row's poll has stalled (#656): it has dates, and every
  /// one is declined, cancelled, or a proposed one that has passed, so nobody
  /// can choose any until the host adds a date or moves one later. Never true
  /// with [dateBeingChosen], and always false outside planning.
  final bool needsNewDate;

  /// Whether the event is cancelled (#502), in any group, or was cancelled
  /// before it was archived, as its detail says too. A cancelled event keeps
  /// the place it had, and the row says so.
  final bool cancelled;

  /// The shown date's location, else the event's. Null when neither has one
  /// that isn't blank.
  final String? venue;

  /// The name of the event's household, when the household is cached. Null
  /// for an event outside any household, and for one whose household this
  /// user doesn't belong to.
  final String? householdName;

  /// The user's answer, when their attendee row is cached. Null when it
  /// isn't, which is not known rather than unanswered, and for an answer
  /// this client can't read.
  final EventParticipationStatus? rsvp;

  /// How many of its chat's messages the user hasn't read (#1439): zero too
  /// where they can't read the chat, and where nothing says.
  final int unread;

  @override
  List<Object?> get props => [
    event,
    group,
    date,
    dateBeingChosen,
    needsNewDate,
    cancelled,
    venue,
    householdName,
    rsvp,
    unread,
  ];
}

/// The user's events, grouped (#497). A group with no events is empty, not
/// absent.
final class EventGroups extends Equatable {
  const EventGroups({
    this.upcoming = const [],
    this.planning = const [],
    this.past = const [],
    this.archived = const [],
  });

  /// Soonest first.
  final List<EventRow> upcoming;

  /// Newest created first, the list's own order.
  final List<EventRow> planning;

  /// Most recent first.
  final List<EventRow> past;

  /// Most recent date first, then the events with none (#502).
  final List<EventRow> archived;

  /// The rows of [group].
  List<EventRow> of(EventGroup group) => switch (group) {
    EventGroup.upcoming => upcoming,
    EventGroup.planning => planning,
    EventGroup.past => past,
    EventGroup.archived => archived,
  };

  /// Whether every group is empty.
  bool get isEmpty =>
      upcoming.isEmpty && planning.isEmpty && past.isEmpty && archived.isEmpty;

  /// The [upcoming] rows still happening: a cancelled event is not. Home's
  /// shelf and a household's section show these and no others (#502, #503).
  List<EventRow> get stillHappening =>
      upcoming.where((row) => !row.cancelled).toList();

  @override
  List<Object?> get props => [upcoming, planning, past, archived];
}

/// Groups [items], the list's events in its order, against [now] (#497).
///
/// Only a date with a start counts, or one that is live. An event with one
/// that hasn't ended is upcoming; one whose every such date has ended is
/// past; one with none is planning. A date has ended once its end
/// ([dateEndOf]) is at or before [now], as the server and the event's own
/// screen have it, so a date ending at [now] is past (#654).
///
/// A live date (#1302, [isLiveAt]) hasn't ended whatever its times, and one
/// with no start counts only while it is live, as starting at [now]. A
/// cancelled or archived event's dates are placed by their times alone.
///
/// A Poll event in planning says that its date is being chosen, or that it
/// needs a new one where none of its dates can be chosen any more (#656).
///
/// Status decides only for an archived event, which is in the archived group
/// and no other (#502). Otherwise the dates decide: a Poll event is created
/// `planning` and nothing on the server changes its status once a date is
/// confirmed (backend#795), so the status would leave it in planning. The
/// dates an event counts are its confirmed ones, except while it has a
/// `cancelledAt`: then they are the dates its cancel took away, or the
/// confirmed ones while its cached dates predate the cancel, so a cancelled
/// event stays where it was and its row is marked cancelled.
///
/// [now] is a parameter because the groups move as time passes without any
/// write to the cache: an event that ends while the overview is open moves to
/// past at the next grouping, which [nextRegroupAt] says when to run.
/// Instants compare as instants, whatever zone they were read in.
///
/// [householdNames] maps a household's id to its name, for the households
/// the user belongs to.
EventGroups groupEvents(
  List<EventListItem> items, {
  required DateTime now,
  Map<String, String> householdNames = const {},
}) {
  final upcoming = <(_Date, EventRow)>[];
  final planning = <EventRow>[];
  final past = <(_Date, EventRow)>[];
  final archived = <(_Date?, EventRow)>[];

  for (final item in items) {
    final event = item.event;
    final choosing = _choosesDate(event);
    final stalled = choosing && _pollStalled(item, now: now);
    EventRow row(EventGroup group, {EventOccurrence? date}) => EventRow(
      event: event,
      group: group,
      date: date,
      dateBeingChosen: group == EventGroup.planning && choosing && !stalled,
      needsNewDate: group == EventGroup.planning && stalled,
      cancelled: wasCancelled(event),
      venue: _venue(date, event),
      householdName: householdNames[event.householdId],
      rsvp: switch (item.attendance?.status) {
        null || EventParticipationStatus.unknown => null,
        final status => status,
      },
      unread: item.attendance?.chat?.unreadCount ?? 0,
    );

    final dates = _datesOf(item, now: now);
    if (event.status == EventStatus.archived) {
      final latest = dates.isEmpty
          ? null
          : dates.reduce((a, b) => _latestFirst(a, b) <= 0 ? a : b);
      archived.add((
        latest,
        row(EventGroup.archived, date: latest?.occurrence),
      ));
      continue;
    }

    if (dates.isEmpty) {
      planning.add(row(EventGroup.planning));
      continue;
    }

    final notEnded = dates.where((d) => d.live || d.end.isAfter(now)).toList();
    if (notEnded.isNotEmpty) {
      final soonest = notEnded.reduce(
        (a, b) => _liveFirst(a, b) <= 0 ? a : b,
      );
      upcoming.add((
        soonest,
        row(EventGroup.upcoming, date: soonest.occurrence),
      ));
    } else {
      final latest = dates.reduce((a, b) => _latestFirst(a, b) <= 0 ? a : b);
      past.add((latest, row(EventGroup.past, date: latest.occurrence)));
    }
  }

  // Ties between events go to the event id, so the order never depends on
  // the order the cache happened to return.
  upcoming.sort((a, b) {
    final byStart = a.$1.start.compareTo(b.$1.start);
    return byStart != 0 ? byStart : a.$2.event.id.compareTo(b.$2.event.id);
  });
  past.sort((a, b) {
    final byStart = b.$1.start.compareTo(a.$1.start);
    return byStart != 0 ? byStart : a.$2.event.id.compareTo(b.$2.event.id);
  });

  // Dated rows first, latest first; the dateless keep the list's order.
  final dated = archived.where((a) => a.$1 != null).toList()
    ..sort((a, b) {
      final byStart = b.$1!.start.compareTo(a.$1!.start);
      return byStart != 0 ? byStart : a.$2.event.id.compareTo(b.$2.event.id);
    });

  return EventGroups(
    upcoming: [for (final (_, row) in upcoming) row],
    planning: planning,
    past: [for (final (_, row) in past) row],
    archived: [
      for (final (_, row) in dated) row,
      for (final (date, row) in archived)
        if (date == null) row,
    ],
  );
}

/// The first instant after [now] at which [groupEvents] over [items] answers
/// differently (#497): the earliest end among the dates that haven't ended,
/// or a live date's `endsAt` (#1302). At that instant an event moves to past
/// or back to planning, or shows its next date. Or the moment the last open
/// date of a poll in planning passes, and its row says it needs a new one
/// (#656). Null when none of them lies ahead, so nothing will change.
DateTime? nextRegroupAt(List<EventListItem> items, {required DateTime now}) {
  DateTime? earliest;
  void consider(DateTime at) {
    if (earliest == null || at.isBefore(earliest!)) earliest = at;
  }

  for (final item in items) {
    // An archived event's place never moves with time.
    if (item.event.status == EventStatus.archived) continue;
    final dates = _datesOf(item, now: now);
    if (dates.isEmpty) {
      if (_pollStallsAt(item, now: now) case final stalls?) consider(stalls);
      continue;
    }
    for (final date in dates) {
      final DateTime moves;
      if (date.live) {
        // It is over at its `endsAt` itself, and nothing about it moves
        // before then.
        final endsAt = date.occurrence.endsAt;
        if (endsAt == null) continue;
        moves = endsAt;
      } else {
        // One ending now has ended. Answered, it would have the overview
        // group again with no wait, over and over.
        if (!date.end.isAfter(now)) continue;
        moves = date.end;
      }
      consider(moves);
    }
  }
  return earliest;
}

/// Whether [event]'s date is chosen by a poll that can still go on: a Poll
/// event that is neither cancelled nor archived.
bool _choosesDate(Event event) =>
    event.schedulingMode == EventSchedulingMode.poll &&
    event.status != EventStatus.cancelled &&
    event.status != EventStatus.archived;

/// Whether [item]'s poll has dates and none of them can be chosen any more
/// as of [now] (#656).
bool _pollStalled(EventListItem item, {required DateTime now}) =>
    item.occurrences.isNotEmpty &&
    item.occurrences.every((date) => _choiceClosed(date, now));

/// When [item]'s poll stalls ([_pollStalled]) as time passes: when the last
/// of its open dates passes. Null for an event with no poll going on, for
/// one that has stalled or has no dates, and where a date keeps it from
/// stalling: an open one with no start, which never passes, or one that
/// passing doesn't close.
DateTime? _pollStallsAt(EventListItem item, {required DateTime now}) {
  if (!_choosesDate(item.event)) return null;

  DateTime? last;
  for (final date in item.occurrences) {
    if (_choiceClosed(date, now)) continue;
    final end = proposalIsOpen(date, now) ? dateEndOf(date) : null;
    if (end == null) return null;
    if (last == null || end.isAfter(last)) last = end;
  }
  return last;
}

/// Whether a poll can no longer choose [date] as of [now]: it was declined or
/// cancelled, or it is a proposed one that has passed. Not a confirmed one,
/// which was chosen, nor one whose status this client can't read.
bool _choiceClosed(EventOccurrence date, DateTime now) => switch (date.status) {
  OccurrenceStatus.declined || OccurrenceStatus.cancelled => true,
  OccurrenceStatus.proposed => dateHasPassed(date, now),
  OccurrenceStatus.confirmed || OccurrenceStatus.unknown => false,
};

/// A date that counts: an occurrence, its start, its end by its times
/// ([dateEndOf]), and whether it is live, which keeps it from having ended
/// whatever those times say.
typedef _Date = ({
  EventOccurrence occurrence,
  DateTime start,
  DateTime end,
  bool live,
});

/// [item]'s dates that count as of [now], in the occurrences' order (#502).
///
/// An event with a `cancelledAt` counts the cancelled dates whose own
/// `cancelledAt` is that same moment: the dates its cancel took away. A date
/// cancelled on its own earlier doesn't count. Archiving leaves `cancelledAt`
/// set, so a cancelled-then-archived event keeps the dates it lost, and a
/// reopen clears it. Every other event counts its confirmed dates.
///
/// An event with a `cancelledAt` that lost no dates counts its confirmed ones
/// instead. The server's cancel turns every confirmed date into a cancelled
/// one, so confirmed dates on a cancelled event were cached before the
/// cancel: its answer carries the event alone, and the dates stay as they
/// were until the re-read lands, or for good if that read fails. Counting
/// nothing would move the event to planning meanwhile.
List<_Date> _datesOf(EventListItem item, {required DateTime now}) {
  if (item.event.cancelledAt case final lostAt?) {
    final lost = _datesWhere(
      item,
      (o) =>
          o.status == OccurrenceStatus.cancelled &&
          (o.cancelledAt?.isAtSameMomentAs(lostAt) ?? false),
      now: now,
    );
    if (lost.isNotEmpty) return lost;
  }
  return _datesWhere(
    item,
    (o) => o.status == OccurrenceStatus.confirmed,
    now: now,
  );
}

/// [item]'s occurrences that [counts] takes and that have a start or are live
/// as of [now], in their order.
List<_Date> _datesWhere(
  EventListItem item,
  bool Function(EventOccurrence) counts, {
  required DateTime now,
}) {
  // Cached dates can still read live after the event was cancelled, and a
  // cancelled event stays where it was.
  final takesLive =
      item.event.cancelledAt == null &&
      item.event.status != EventStatus.cancelled &&
      item.event.status != EventStatus.archived;

  final dates = <_Date>[];
  for (final o in item.occurrences) {
    if (!counts(o)) continue;
    final live = takesLive && isLiveAt(o, now);
    final start = o.startDate ?? (live ? now : null);
    if (start == null) continue;

    // A live date with no start has no end by its times either.
    final end = dateEndOf(o) ?? start;
    dates.add((occurrence: o, start: start, end: end, live: live));
  }
  return dates;
}

/// Orders dates a row could show: a live one first (#1302), then as
/// [_soonestFirst] orders them.
int _liveFirst(_Date a, _Date b) {
  if (a.live != b.live) return a.live ? -1 : 1;
  return _soonestFirst(a, b);
}

/// Orders dates by start, earliest first. Two that start at the same instant
/// keep the server's order, sortOrder then id, as [_latestFirst]'s do.
int _soonestFirst(_Date a, _Date b) {
  final byStart = a.start.compareTo(b.start);
  return byStart != 0 ? byStart : _serverOrder(a.occurrence, b.occurrence);
}

/// Orders dates by start, latest first, ties as [_soonestFirst] breaks them.
int _latestFirst(_Date a, _Date b) {
  final byStart = b.start.compareTo(a.start);
  return byStart != 0 ? byStart : _serverOrder(a.occurrence, b.occurrence);
}

int _serverOrder(EventOccurrence a, EventOccurrence b) {
  final bySortOrder = a.sortOrder.compareTo(b.sortOrder);
  return bySortOrder != 0 ? bySortOrder : a.id.compareTo(b.id);
}

/// The first of [date]'s location and [event]'s that isn't blank.
String? _venue(EventOccurrence? date, Event event) {
  for (final place in [date?.location, event.location]) {
    if (place != null && place.trim().isNotEmpty) return place;
  }
  return null;
}
