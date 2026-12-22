import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// An account's attendee as the backend's `ATTENDEE_SUMMARY_SELECT` reads it.
const Map<String, Object?> _account = {
  'id': 'a_1',
  'status': 'Attending',
  'guestName': null,
  'user': {
    'id': 'u_1',
    'username': 'ana',
    'profile': {'displayName': 'Ana A', 'avatarUrl': 'https://x.test/a.png'},
  },
};

const Map<String, Object?> _guest = {
  'id': 'a_1',
  'status': 'Attending',
  'guestName': 'Gus',
  'user': null,
};

/// A check-in as the backend's check-in routes render it.
Map<String, dynamic> _row({
  String id = 'c_1',
  Object? attendee = _account,
  String? checkedInById = 'u_1',
}) => {
  'id': id,
  'occurrenceId': 'o1',
  'attendeeId': 'a_1',
  'checkedInAt': '2026-12-22T18:05:00.000Z',
  'checkedInById': checkedInById,
  'attendee': attendee,
};

String _list(List<Map<String, dynamic>> rows) => jsonEncode({
  'checkIns': rows,
  'pagination': {
    'page': 2,
    'limit': 50,
    'total': 51,
    'totalPages': 2,
    'hasMore': false,
  },
});

String _single(Map<String, dynamic> row) =>
    jsonEncode({'message': 'translated', 'checkIn': row});

/// The API's error envelope, with the coded refusal's own fields.
String _envelope(int status, [Map<String, dynamic> extra = const {}]) =>
    jsonEncode({
      'statusCode': status,
      'message': 'translated',
      'error': 'Error',
      ...extra,
    });

typedef _Sent = ({
  String method,
  String path,
  Map<String, dynamic> query,
  Object? data,
});

/// Answers every request with one canned response, and records what it was
/// sent.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.body, this.status);

  final String body;
  final int status;
  final List<_Sent> sent = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add((
      method: options.method,
      path: options.path,
      query: options.queryParameters,
      data: options.data,
    ));
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _RecordingAdapter adapter;

  EventCheckInRemoteDataSource answering(String body, {int status = 200}) {
    adapter = _RecordingAdapter(body, status);
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    return EventCheckInRemoteDataSourceImpl(dio);
  }

  /// Each of the three routes, by name.
  final routes =
      <String, Future<Object?> Function(EventCheckInRemoteDataSource)>{
        'read': (remote) => remote.fetchCheckIns('e1', 'o1'),
        'check in': (remote) => remote.checkIn('e1', 'o1'),
        'undo': (remote) => remote.undoCheckIn('e1', 'o1', 'c_1'),
      };

  group('fetchCheckIns', () {
    test(
      'asks for the page under the date, and maps rows and paging',
      () async {
        final remote = answering(_list([_row()]));

        final page = await remote.fetchCheckIns(
          'e/1',
          'o1',
          page: 2,
          limit: 50,
        );

        final sent = adapter.sent.single;
        expect(sent.method, 'GET');
        expect(sent.path, '/api/events/e%2F1/occurrences/o1/check-ins');
        expect(sent.query, {'page': 2, 'limit': 50});
        expect(page.meta.hasMore, isFalse);
        expect(page.meta.totalPages, 2);
        final row = page.items.single;
        expect(row.id, 'c_1');
        expect(row.occurrenceId, 'o1');
        expect(row.attendeeId, 'a_1');
        expect(row.checkedInAt, DateTime.utc(2026, 12, 22, 18, 5));
        expect(row.checkedInById, 'u_1');
      },
    );

    test('an attendee the reader may not see is null, and the row still '
        'reads', () async {
      final remote = answering(
        _list([_row(attendee: null, checkedInById: null)]),
      );

      final row = (await remote.fetchCheckIns('e1', 'o1')).items.single;

      expect(row.attendee, isNull);
      expect(row.attendeeId, 'a_1');
      expect(row.checkedInById, isNull);
    });

    test("an account's name and avatar come from its nested profile", () async {
      final remote = answering(_list([_row()]));

      final row = (await remote.fetchCheckIns('e1', 'o1')).items.single;

      expect(
        row.attendee,
        const CheckInAttendee(
          id: 'a_1',
          userId: 'u_1',
          username: 'ana',
          displayName: 'Ana A',
          avatarUrl: 'https://x.test/a.png',
        ),
      );
    });

    test('a guest has a name and no account', () async {
      final remote = answering(_list([_row(attendee: _guest)]));

      final row = (await remote.fetchCheckIns('e1', 'o1')).items.single;

      expect(row.attendee, const CheckInAttendee(id: 'a_1', guestName: 'Gus'));
    });

    test('a page the server would refuse is refused before it is sent', () {
      final remote = answering(_list([]));

      expect(
        () => remote.fetchCheckIns('e1', 'o1', page: 0),
        throwsArgumentError,
      );
      expect(
        () => remote.fetchCheckIns('e1', 'o1', limit: 101),
        throwsArgumentError,
      );
      expect(adapter.sent, isEmpty);
    });

    test('an answer it cannot read is permanent', () async {
      final remote = answering(_list([_row(attendee: 'Ana')]));

      await expectLater(
        remote.fetchCheckIns('e1', 'o1'),
        throwsA(isA<EventRemotePermanentException>()),
      );
    });

    test('a 403 says the caller may not read them', () async {
      final remote = answering(_envelope(403), status: 403);

      await expectLater(
        remote.fetchCheckIns('e1', 'o1'),
        throwsA(isA<EventRemoteForbiddenException>()),
      );
    });
  });

  group('checkIn', () {
    test('checking yourself in sends no attendeeId', () async {
      final remote = answering(_single(_row()), status: 201);

      final row = await remote.checkIn('e1', 'o1');

      final sent = adapter.sent.single;
      expect(sent.method, 'POST');
      expect(sent.path, '/api/events/e1/occurrences/o1/check-ins');
      expect(sent.data, <String, dynamic>{});
      expect(row.id, 'c_1');
      expect(row.attendee?.name, 'Ana A');
    });

    test('checking someone else in names them', () async {
      final remote = answering(_single(_row(attendee: _guest)), status: 201);

      final row = await remote.checkIn('e1', 'o1', attendeeId: 'a_1');

      expect(adapter.sent.single.data, {'attendeeId': 'a_1'});
      expect(row.attendee?.name, 'Gus');
    });

    test('each refusal carries its code', () async {
      for (final (status, code, fields, opensAt, closesAt, state)
          in <
            (
              int,
              String,
              Map<String, Object?>,
              DateTime?,
              DateTime?,
              String?,
            )
          >[
            (
              400,
              EventWriteConflictException.checkInNotOpenYet,
              {'opensAt': '2026-12-22T16:00:00.000Z'},
              DateTime.utc(2026, 12, 22, 16),
              null,
              null,
            ),
            (
              400,
              EventWriteConflictException.checkInNotOpenYet,
              {'opensAt': null},
              null,
              null,
              null,
            ),
            (
              400,
              EventWriteConflictException.checkInTooLate,
              {'closesAt': '2026-12-23T10:00:00.000Z'},
              null,
              DateTime.utc(2026, 12, 23, 10),
              null,
            ),
            (
              400,
              EventWriteConflictException.checkInAttendeeRemoved,
              {},
              null,
              null,
              null,
            ),
            (
              400,
              EventWriteConflictException.checkInNotAttending,
              {'state': 'NotAttending'},
              null,
              null,
              'NotAttending',
            ),
            (
              400,
              EventWriteConflictException.occurrenceEnded,
              {},
              null,
              null,
              null,
            ),
            (
              400,
              EventWriteConflictException.occurrenceNotConfirmed,
              {'state': 'Cancelled'},
              null,
              null,
              'Cancelled',
            ),
            (
              400,
              EventWriteConflictException.eventArchived,
              {},
              null,
              null,
              null,
            ),
            (
              409,
              EventWriteConflictException.checkInAlreadyExists,
              {},
              null,
              null,
              null,
            ),
          ]) {
        final remote = answering(
          _envelope(status, {'code': code, ...fields}),
          status: status,
        );

        await expectLater(
          remote.checkIn('e1', 'o1'),
          throwsA(
            isA<EventWriteConflictException>()
                .having((e) => e.statusCode, 'statusCode', status)
                .having((e) => e.code, 'code', code)
                .having((e) => e.opensAt, 'opensAt', opensAt)
                .having((e) => e.closesAt, 'closesAt', closesAt)
                .having((e) => e.state, 'state', state),
          ),
          reason: code,
        );
      }
    });

    test('the codes are the ones the server sends', () {
      expect(
        EventWriteConflictException.checkInNotOpenYet,
        'CHECK_IN_NOT_OPEN_YET',
      );
      expect(EventWriteConflictException.checkInTooLate, 'CHECK_IN_TOO_LATE');
      expect(
        EventWriteConflictException.checkInAttendeeRemoved,
        'CHECK_IN_ATTENDEE_REMOVED',
      );
      expect(
        EventWriteConflictException.checkInNotAttending,
        'CHECK_IN_NOT_ATTENDING',
      );
      expect(
        EventWriteConflictException.checkInAlreadyExists,
        'CHECK_IN_ALREADY_EXISTS',
      );
      expect(EventWriteConflictException.checkInNotFound, 'CHECK_IN_NOT_FOUND');
    });

    test("the validation pipe's 400 is permanent", () async {
      final remote = answering(
        jsonEncode({
          'statusCode': 400,
          'message': ['attendeeId must be a string'],
          'error': 'Bad Request',
        }),
        status: 400,
      );

      await expectLater(
        remote.checkIn('e1', 'o1', attendeeId: 'a_1'),
        throwsA(isA<EventRemotePermanentException>()),
      );
    });

    test('a 409 that asks for a retry is transient', () async {
      final remote = answering(
        _envelope(409, {'retryable': true}),
        status: 409,
      );

      await expectLater(
        remote.checkIn('e1', 'o1'),
        throwsA(isA<EventRemoteTransientException>()),
      );
    });
  });

  group('undoCheckIn', () {
    test('deletes the check-in, whatever a 2xx body says', () async {
      final remote = answering('');

      await remote.undoCheckIn('e1', 'o1', 'c/1');

      final sent = adapter.sent.single;
      expect(sent.method, 'DELETE');
      expect(sent.path, '/api/events/e1/occurrences/o1/check-ins/c%2F1');
    });

    test('of an ended date carries the code', () async {
      final remote = answering(
        _envelope(400, {'code': 'OCCURRENCE_ENDED'}),
        status: 400,
      );

      await expectLater(
        remote.undoCheckIn('e1', 'o1', 'c_1'),
        throwsA(
          isA<EventWriteConflictException>().having(
            (e) => e.code,
            'code',
            EventWriteConflictException.occurrenceEnded,
          ),
        ),
      );
    });
  });

  test('an undo of a check-in that is gone carries its code, and any other '
      "404 doesn't", () async {
    await expectLater(
      answering(
        _envelope(404, {'code': 'CHECK_IN_NOT_FOUND'}),
        status: 404,
      ).undoCheckIn('e1', 'o1', 'c_1'),
      throwsA(
        isA<EventWriteConflictException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having(
              (e) => e.code,
              'code',
              EventWriteConflictException.checkInNotFound,
            ),
      ),
    );

    for (final MapEntry(key: name, value: send) in routes.entries) {
      await expectLater(
        send(answering(_envelope(404), status: 404)),
        throwsA(isA<EventRemoteNotFoundException>()),
        reason: name,
      );
    }
  });

  test('a write that is refused with 403 is a refused write', () async {
    for (final name in ['check in', 'undo']) {
      await expectLater(
        routes[name]!(answering(_envelope(403), status: 403)),
        throwsA(isA<EventWriteRefusedException>()),
        reason: name,
      );
    }
  });

  test(
    'a 404 or 403 without the envelope is not the API, so transient',
    () async {
      for (final status in [403, 404]) {
        for (final MapEntry(key: name, value: send) in routes.entries) {
          await expectLater(
            send(answering('<html></html>', status: status)),
            throwsA(isA<EventRemoteTransientException>()),
            reason: '$name $status',
          );
        }
      }
    },
  );

  test('an empty id is refused before anything is sent', () {
    final remote = answering(_list([]));

    expect(() => remote.fetchCheckIns('', 'o1'), throwsArgumentError);
    expect(() => remote.checkIn('e1', ''), throwsArgumentError);
    expect(
      () => remote.checkIn('e1', 'o1', attendeeId: ''),
      throwsArgumentError,
    );
    expect(() => remote.undoCheckIn('e1', 'o1', ''), throwsArgumentError);
    expect(adapter.sent, isEmpty);
  });
}
