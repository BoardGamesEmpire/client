import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:models/src/domain/user/person_name.dart';

part 'event_check_in.freezed.dart';

/// One person's recorded arrival at a date of an event (#1302).
///
/// A record of its own: it never changes the person's RSVP. It is kept in
/// memory only, so it has no form in the cache.
@freezed
abstract class EventCheckIn with _$EventCheckIn {
  const factory EventCheckIn({
    required String id,
    required String occurrenceId,

    /// The attendee who arrived.
    required String attendeeId,
    required DateTime checkedInAt,

    /// The user who made the check-in: the attendee themselves, or a host.
    /// Null when their account is gone.
    String? checkedInById,

    /// Who [attendeeId] is, or null for a reader who may not see the event's
    /// attendees. Someone since removed from the event is still named.
    CheckInAttendee? attendee,
  }) = _EventCheckIn;
}

/// Who a check-in is of, as the check-in carries them (#1302): an account
/// holder, or a guest who has none.
@freezed
abstract class CheckInAttendee with _$CheckInAttendee {
  const factory CheckInAttendee({
    /// The attendee's id, not their account's.
    required String id,

    /// The attendee's account. Null for a guest, who has none.
    String? userId,

    /// The account's name, display name and avatar. All three are null for a
    /// guest, and the last two for an account that hasn't set them.
    String? username,
    String? displayName,
    String? avatarUrl,

    /// A guest's name, as it was given when they were added.
    String? guestName,
  }) = _CheckInAttendee;
  const CheckInAttendee._();

  /// The name to show, chosen as `EventAttendee.name` is: [displayName], else
  /// [username], else [guestName]. Null where none holds anything.
  String? get name =>
      personName(displayName: displayName, username: username) ??
      personName(username: guestName);
}
