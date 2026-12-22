import 'package:models/domain.dart';

import 'package:network_interface/src/paginated_result.dart';

/// Remote data source for who has arrived at a date of an event (#1302):
/// reading the check-ins, making one and undoing one.
///
/// Online-only: nothing here is stored on the device.
///
/// Implementations run over a **per-server** authenticated transport: the
/// injected client carries the base URL and the session.
///
/// ## Wire contract
///
/// Backend `libs/api/event/src/lib/check-in`, under the `api` global prefix,
/// all below `/api/events/:eventId/occurrences/:occurrenceId`:
///
/// | Method | Path | Answer |
/// |---|---|---|
/// | [fetchCheckIns] | `GET /check-ins` | `{ checkIns, pagination }` |
/// | [checkIn] | `POST /check-ins` | `{ message, checkIn }` |
/// | [undoCheckIn] | `DELETE /check-ins/:checkInId` | `{ message, checkIn }` |
///
/// The first check-in to a date nobody has opened makes it live, and an undo
/// never takes that back.
///
/// ## Failure classification
///
/// Every transport failure is wrapped as one of the event source's
/// exceptions:
///
/// - `EventWriteConflictException`: a write the server judged against the
///   date, the event or the attendee as they stand now, by its `code`. A 400
///   with one message, a 409 that doesn't ask for a retry (the attendee is
///   checked in already), and a 404 whose code is `CHECK_IN_NOT_FOUND`. The
///   server answers an undo with that last one also where the date itself is
///   gone.
/// - `EventWriteRefusedException`: a 403 from a write.
/// - `EventRemoteForbiddenException`: a 403 from the read.
/// - `EventRemoteNotFoundException`: any other enveloped 404, from any of the
///   three: the event or the date is gone, or for [checkIn] the attendee.
/// - `EventRemoteTransientException` and `EventRemotePermanentException`: the
///   rest, as for every other source.
///
/// A caller words a refusal from its code, and never shows the body's
/// `message`, which the server translates.
///
/// A call that can't produce a valid request throws [ArgumentError]
/// unwrapped: an empty id, or a page or limit the server would refuse.
abstract interface class EventCheckInRemoteDataSource {
  /// One page of the check-ins to the date, in the order they were made.
  ///
  /// [page] is 1-based and [limit] at most 100. Pages are offsets into a
  /// list that moves, so a row can repeat on, or be missed by, a later page.
  Future<PaginatedResult<EventCheckIn>> fetchCheckIns(
    String eventId,
    String occurrenceId, {
    int page = 1,
    int limit = 100,
  });

  /// Checks [attendeeId] in to the date, or the caller themselves when it is
  /// left out. Anyone but the caller takes a host's permission.
  Future<EventCheckIn> checkIn(
    String eventId,
    String occurrenceId, {
    String? attendeeId,
  });

  /// Deletes the check-in [checkInId]. Takes a host's permission, and an
  /// ended date refuses it.
  Future<void> undoCheckIn(
    String eventId,
    String occurrenceId,
    String checkInId,
  );
}
