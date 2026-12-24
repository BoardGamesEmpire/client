import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// The server a date's check-ins are read, made and undone on (#1302), whose
/// every answer the test scripts.
///
/// Each method records its call in [calls] and then runs the matching
/// handler. An unscripted call throws [StateError], so a test can't pass by
/// reaching a route it never meant to.
class FakeEventCheckInServer implements EventCheckInRemoteDataSource {
  FakeEventCheckInServer();

  /// One that answers every list read with [rows], on one page.
  FakeEventCheckInServer.listing(List<EventCheckIn> rows) {
    listing(rows);
  }

  /// Every request, in the order it was sent.
  final List<String> calls = [];

  Future<PaginatedResult<EventCheckIn>> Function(int page)? onFetch;
  Future<EventCheckIn> Function(String? attendeeId)? onCheckIn;
  Future<void> Function(String checkInId)? onUndo;

  /// Answers every list read from now on with [rows], on one page.
  void listing(List<EventCheckIn> rows) =>
      onFetch = (page) async => checkInPage(rows, page: page);

  /// The list reads sent, as their `calls` entries.
  List<String> get reads =>
      calls.where((call) => call.startsWith('fetch')).toList();

  /// Every call but the list reads.
  List<String> get writes =>
      calls.where((call) => !call.startsWith('fetch')).toList();

  @override
  Future<PaginatedResult<EventCheckIn>> fetchCheckIns(
    String eventId,
    String occurrenceId, {
    int page = 1,
    int limit = 100,
  }) {
    calls.add('fetch($eventId, $occurrenceId, $page)');
    return _run(onFetch, 'fetchCheckIns')(page);
  }

  @override
  Future<EventCheckIn> checkIn(
    String eventId,
    String occurrenceId, {
    String? attendeeId,
  }) {
    calls.add('checkIn($eventId, $occurrenceId, ${attendeeId ?? 'self'})');
    return _run(onCheckIn, 'checkIn')(attendeeId);
  }

  @override
  Future<void> undoCheckIn(
    String eventId,
    String occurrenceId,
    String checkInId,
  ) {
    calls.add('undo($eventId, $occurrenceId, $checkInId)');
    return _run(onUndo, 'undoCheckIn')(checkInId);
  }

  static T _run<T extends Function>(T? handler, String name) =>
      handler ?? (throw StateError('$name was not scripted'));
}

/// One page of a date's check-ins, holding [rows] of [pages] pages, on a list
/// of [total]: by default, of these rows alone.
PaginatedResult<EventCheckIn> checkInPage(
  List<EventCheckIn> rows, {
  int page = 1,
  int pages = 1,
  int? total,
}) => PaginatedResult(
  items: rows,
  meta: PaginationMeta(
    page: page,
    limit: 100,
    total: total ?? rows.length,
    totalPages: pages,
    hasMore: page < pages,
  ),
);

/// The check-in [id] of the attendee `att-<id>`, at [at], or 18:00 on 10
/// November 2026. [name] is an account's display name, and [guest] a guest's.
/// With neither, the attendee has no name.
EventCheckIn checkInRow(
  String id, {
  String? attendeeId,
  String? name,
  String? guest,
  DateTime? at,
}) {
  final attendee = attendeeId ?? 'att-$id';
  return EventCheckIn(
    id: id,
    occurrenceId: 'o-1',
    attendeeId: attendee,
    checkedInAt: at ?? DateTime.utc(2026, 11, 10, 18),
    attendee: CheckInAttendee(
      id: attendee,
      userId: guest == null ? 'user-$id' : null,
      displayName: name,
      guestName: guest,
    ),
  );
}

/// The server's refusal of a write by [code], as the client reads it.
EventWriteConflictException checkInRefused(
  String code, {
  int status = 400,
  DateTime? opensAt,
  DateTime? closesAt,
  String? state,
}) => EventWriteConflictException(
  'refused',
  statusCode: status,
  code: code,
  opensAt: opensAt,
  closesAt: closesAt,
  state: state,
);
