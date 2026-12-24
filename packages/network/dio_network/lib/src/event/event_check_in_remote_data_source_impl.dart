import 'package:dio/dio.dart';
import 'package:dio_network/src/network/api_error_envelope.dart';
import 'package:dio_network/src/network/json_reads.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:dio_network/src/network/user_projection.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [EventCheckInRemoteDataSource] over a **per-server** Dio instance (#1302).
///
/// Built as `EventInviteRemoteDataSourceImpl` is: the body is asked for as a
/// `String` with the response type pinned on every request, and
/// `sendForParsed` decodes and classifies it. It does not build or own its
/// Dio; the network installer constructs it from the per-server container.
///
/// Failure taxonomy per the [EventCheckInRemoteDataSource] contract.
class EventCheckInRemoteDataSourceImpl implements EventCheckInRemoteDataSource {
  const EventCheckInRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  /// See `DataGatewayRemoteDataSourceImpl._plainBody`.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  @override
  Future<PaginatedResult<EventCheckIn>> fetchCheckIns(
    String eventId,
    String occurrenceId, {
    int page = 1,
    int limit = EventRemoteDataSource.maxPageSize,
  }) {
    final path = _pathOf(eventId, occurrenceId);
    checkPage(
      page: page,
      limit: limit,
      maxSize: EventRemoteDataSource.maxPageSize,
      maxDepth: serverMaxPageDepth,
    );
    return sendForParsed(
      () => _dio.get<String>(
        path,
        options: _plainBody,
        queryParameters: {'page': page, 'limit': limit},
      ),
      action: 'Check-ins',
      family: const _CheckInFailures(write: false),
      map: (body) => PaginatedResult.fromEnvelope(
        body,
        key: 'checkIns',
        item: _mapCheckIn,
      ),
    );
  }

  @override
  Future<EventCheckIn> checkIn(
    String eventId,
    String occurrenceId, {
    String? attendeeId,
  }) {
    final path = _pathOf(eventId, occurrenceId);
    if (attendeeId != null) checkIdNotEmpty(attendeeId, name: 'attendeeId');
    return sendForParsed(
      () => _dio.post<String>(
        path,
        options: _plainBody,
        // Left out for the caller themselves: the server refuses a null.
        data: <String, dynamic>{'attendeeId': ?attendeeId},
      ),
      action: 'Check-in',
      family: const _CheckInFailures(write: true),
      map: (body) => _mapCheckIn(requireObject(body['checkIn'], 'checkIn')),
    );
  }

  @override
  Future<void> undoCheckIn(
    String eventId,
    String occurrenceId,
    String checkInId,
  ) async {
    final path = _pathOf(eventId, occurrenceId);
    checkPathId(checkInId, name: 'checkInId');
    await sendForJson(
      () => _dio.delete<String>(
        '$path/${Uri.encodeComponent(checkInId)}',
        options: _plainBody,
      ),
      action: 'Check-in undo',
      family: const _CheckInFailures(write: true),
      // A 2xx is an undo that happened, whatever the body says.
      readBody: false,
    );
  }

  static String _pathOf(String eventId, String occurrenceId) {
    checkPathId(eventId, name: 'eventId');
    checkPathId(occurrenceId, name: 'occurrenceId');
    return '/api/events/${Uri.encodeComponent(eventId)}'
        '/occurrences/${Uri.encodeComponent(occurrenceId)}/check-ins';
  }
}

EventCheckIn _mapCheckIn(Map<String, dynamic> json) {
  final attendee = json['attendee'];
  return EventCheckIn(
    id: json['id'] as String,
    occurrenceId: json['occurrenceId'] as String,
    attendeeId: json['attendeeId'] as String,
    checkedInAt: DateTime.parse(json['checkedInAt'] as String),
    checkedInById: json['checkedInById'] as String?,
    attendee: attendee == null
        ? null
        : _mapAttendee(requireObject(attendee, 'attendee')),
  );
}

/// The attendee a check-in names, `{ id, status, guestName, user }`. Their
/// answer isn't read: a check-in stands whatever it is.
CheckInAttendee _mapAttendee(Map<String, dynamic> json) {
  final account = json['user'];
  final user = readUserProjection(account, row: 'check-in attendee');
  return CheckInAttendee(
    id: json['id'] as String,
    userId: account == null
        ? null
        : requireObject(account, 'attendee.user')['id'] as String,
    username: user.username,
    displayName: user.displayName,
    avatarUrl: user.avatarUrl,
    guestName: json['guestName'] as String?,
  );
}

/// How the check-in routes' refusals read, for the shared classifier.
final class _CheckInFailures extends RemoteFailureFamily<EventRemoteException> {
  const _CheckInFailures({required this.write})
    : super(
        transient: EventRemoteTransientException.new,
        permanent: EventRemotePermanentException.new,
      );

  /// Whether the request is a write, whose 403 refuses that write and whose
  /// 400 and 409 judge it against the date as it stands.
  final bool write;

  @override
  EventRemoteException? refused(RemoteRefusal refusal) {
    // A code is read only from the API's own envelope.
    if (!refusal.fromApi) return null;
    final RemoteRefusal(:status, :body, :message, :cause) = refusal;
    final apiMessage = apiErrorField(body, 'message');

    if (status == 403) {
      return write
          ? EventWriteRefusedException(
              message,
              cause: cause,
              statusCode: status,
              apiMessage: apiMessage,
            )
          : EventRemoteForbiddenException(
              message,
              cause: cause,
              statusCode: status,
            );
    }

    final code = apiErrorField(body, 'code');
    if (status == 404 &&
        !(write && code == EventWriteConflictException.checkInNotFound)) {
      return EventRemoteNotFoundException(
        message,
        cause: cause,
        statusCode: status,
      );
    }

    // The validation pipe's 400 lists its messages, and falls to permanent.
    final judged =
        status == 404 || status == 409 || status == 400 && apiMessage != null;
    if (!write || !judged) return null;
    return EventWriteConflictException(
      message,
      cause: cause,
      statusCode: status,
      apiMessage: apiMessage,
      code: code,
      opensAt: _timeOf(body, 'opensAt'),
      closesAt: _timeOf(body, 'closesAt'),
      state: apiErrorField(body, 'state'),
    );
  }

  /// The instant a refusal names in [field], or null where it names none that
  /// can be read: the refusal itself still stands.
  static DateTime? _timeOf(Object? body, String field) =>
      DateTime.tryParse(apiErrorField(body, field) ?? '');
}
