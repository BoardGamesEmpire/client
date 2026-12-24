/// When a check-in to a date is offered, and who checks others in (#1302).
///
/// The server checks each write again, and its refusal is the last word.
library;

import 'package:events/src/detail/event_live_date.dart';
import 'package:models/domain.dart';

/// Whether the viewer may check someone in to [date] as of [now]:
/// themselves, with [self], or as a host somebody else, whose answer is
/// [status].
///
/// - Themselves: from 12 hours before the start until 12 hours after the
///   end, or while the date is live. With no start, only while it is live.
///   Never while their answer is that they aren't attending.
/// - Anybody else, whatever their answer: while a host may open the date
///   ([mayOpenAt]), or while it is live.
///
/// The 12 hours for themselves are the widest a server allows, not this
/// server's setting (2 by default), which no read of a date carries yet.
/// Inside the gap the server refuses with `CHECK_IN_NOT_OPEN_YET`, and the
/// page says when check-in opens. Narrow this once a date says so itself
/// (backend#1876).
bool mayCheckIn(
  EventOccurrence date, {
  required bool self,
  required EventParticipationStatus status,
  required DateTime now,
}) {
  if (self && status == EventParticipationStatus.notAttending) return false;
  if (isLiveAt(date, now)) return true;
  if (self && date.startDate == null) return false;
  return mayOpenAt(date, now);
}

/// Whether [role] checks in anyone and undoes a check-in: a host, a co-host
/// and an organizer. The server's grants, which a moderator doesn't hold.
bool runsCheckIn(EventRole? role) => switch (role) {
  EventRole.host || EventRole.coHost || EventRole.organizer => true,
  EventRole.moderator ||
  EventRole.participant ||
  EventRole.guest ||
  EventRole.spectator ||
  EventRole.unknown ||
  null => false,
};

/// Whether a check-in to [date] can be undone as of [now]: until the date
/// ends. The server refuses it on an ended date, which a host reopens first.
bool mayUndoCheckIn(EventOccurrence date, DateTime now) =>
    date.status == OccurrenceStatus.confirmed &&
    liveStateAt(date, now) != OccurrenceLiveState.ended;
