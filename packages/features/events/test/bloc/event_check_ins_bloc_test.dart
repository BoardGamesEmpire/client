import 'dart:async';

import 'package:events/events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_event_check_in_server.dart';

const _gone = EventRemoteNotFoundException('gone', statusCode: 404);
const _forbidden = EventRemoteForbiddenException('hidden', statusCode: 403);
const _refused = EventWriteRefusedException('refused', statusCode: 403);
const _offline = EventRemoteTransientException('offline');

/// A date's check-ins, read online and never cached (#1302).
void main() {
  final one = checkInRow('c-1', name: 'Ada');
  final two = checkInRow('c-2', name: 'Bo');
  final three = checkInRow('c-3', guest: 'Cy');

  late FakeEventCheckInServer server;

  setUp(() => server = FakeEventCheckInServer.listing([one]));

  EventCheckInsBloc build({Future<bool> Function()? confirmSession}) {
    final bloc = EventCheckInsBloc(
      eventId: 'e-1',
      occurrenceId: 'o-1',
      remote: server,
      confirmSession: confirmSession,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<EventCheckInsBloc> loaded({
    Future<bool> Function()? confirmSession,
  }) async {
    final bloc = build(confirmSession: confirmSession)
      ..add(const CheckInsLoadRequested());
    await pumpEventQueue();
    expect(bloc.state.load, CheckInsLoad.ready);
    return bloc;
  }

  group('reading', () {
    test('every page is read before the rows show', () async {
      final last = Completer<PaginatedResult<EventCheckIn>>();
      server.onFetch = (page) async =>
          page == 1 ? checkInPage([one, two], pages: 2, total: 3) : last.future;
      final bloc = build()..add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(server.reads, ['fetch(e-1, o-1, 1)', 'fetch(e-1, o-1, 2)']);
      expect(bloc.state.rows, isNull);
      expect(bloc.state.load, CheckInsLoad.loading);
      expect(bloc.state.reading, isTrue);

      last.complete(checkInPage([three], page: 2, pages: 2, total: 3));
      await pumpEventQueue();

      expect(bloc.state.rows, [one, two, three]);
      expect(bloc.state.load, CheckInsLoad.ready);
      expect(bloc.state.reading, isFalse);
    });

    test('a page that fails leaves the rows as they were, as failed', () async {
      final bloc = await loaded();
      server.onFetch = (page) async =>
          page == 1 ? checkInPage([two], pages: 2) : throw _offline;
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.rows, [one]);
      expect(bloc.state.load, CheckInsLoad.failed);
      expect(bloc.state.reading, isFalse);
    });

    test('a first read that fails on a later page shows no rows', () async {
      server.onFetch = (page) async =>
          page == 1 ? checkInPage([one], pages: 2) : throw _offline;
      final bloc = build()..add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.rows, isNull);
      expect(bloc.state.load, CheckInsLoad.failed);
    });

    test('a row repeated on a later page shows once', () async {
      server.onFetch = (page) async => page == 1
          ? checkInPage([one, two], pages: 2, total: 3)
          : checkInPage([two, three], page: 2, pages: 2, total: 3);
      final bloc = build()..add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.rows, [one, two, three]);
      expect(server.reads, hasLength(2));
    });

    // An undo moves every later row up, so the first row of the next page is
    // on one already read, and is never seen.
    for (final (what, second, total) in [
      (
        'undone and made again',
        [checkInRow('c-9', attendeeId: 'att-c-1', name: 'Ada')],
        3,
      ),
      ('undone', <EventCheckIn>[], 2),
    ]) {
      test(
        'a check-in $what between two pages has the list read again',
        () async {
          final after = [two, three, ...second];
          var fetches = 0;
          server.onFetch = (page) async => switch (++fetches) {
            1 => checkInPage([one, two], pages: 2, total: 3),
            2 => checkInPage(second, page: 2, pages: 2, total: total),
            _ => checkInPage(after),
          };
          final bloc = build();
          final shown = <List<EventCheckIn>?>[];
          final subscription = bloc.stream.listen((s) => shown.add(s.rows));
          addTearDown(subscription.cancel);
          bloc.add(const CheckInsLoadRequested());
          await pumpEventQueue();

          expect(shown.nonNulls, [after]);
          expect(bloc.state.load, CheckInsLoad.ready);
          expect(server.reads, hasLength(3));
        },
      );
    }

    test('a list that never holds still is not shown in part, and is not read '
        'for ever', () async {
      final bloc = await loaded();
      server
        ..calls.clear()
        ..onFetch = (page) async => checkInPage(
          [if (page == 1) two else three],
          page: page,
          pages: 2,
          total: 3,
        );
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.rows, [one]);
      expect(bloc.state.load, CheckInsLoad.failed);
      expect(bloc.state.reading, isFalse);
      expect(server.reads, hasLength(6));
    });

    test('a refused read drops the rows', () async {
      final bloc = await loaded();
      server.onFetch = (_) async => throw _forbidden;
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.rows, isNull);
      expect(bloc.state.load, CheckInsLoad.forbidden);
    });

    test("the list's own 404 says the date is gone", () async {
      final bloc = await loaded();
      server.onFetch = (_) async => throw _gone;
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.rows, isNull);
      expect(bloc.state.load, CheckInsLoad.gone);
    });

    test('a refusal keeps its load while it is read again', () async {
      server.onFetch = (_) async => throw _forbidden;
      final bloc = build()..add(const CheckInsLoadRequested());
      await pumpEventQueue();

      final again = Completer<PaginatedResult<EventCheckIn>>();
      server.onFetch = (_) => again.future;
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();

      expect(bloc.state.load, CheckInsLoad.forbidden);
      expect(bloc.state.reading, isTrue);

      again.complete(checkInPage([one]));
      await pumpEventQueue();
      expect(bloc.state.load, CheckInsLoad.ready);
      expect(bloc.state.rows, [one]);
    });

    test("a session that is no longer this user's reads nothing, and an "
        'answer that came back to one is dropped', () async {
      var mine = true;
      final bloc = await loaded(confirmSession: () async => mine);
      final answer = Completer<PaginatedResult<EventCheckIn>>();
      server.onFetch = (_) => answer.future;
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();
      mine = false;
      answer.complete(checkInPage([one, two]));
      await pumpEventQueue();

      expect(bloc.state.rows, [one]);
      expect(bloc.state.load, CheckInsLoad.failed);

      server.calls.clear();
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();
      expect(server.calls, isEmpty);
      expect(bloc.state.load, CheckInsLoad.failed);
    });
  });

  group('writing', () {
    test('a check-in shows at once from its own answer, and an undo takes its '
        'row out', () async {
      final bloc = await loaded();
      // Held, so only the write's own answer can have changed the rows.
      server
        ..onFetch = ((_) => Completer<PaginatedResult<EventCheckIn>>().future)
        ..onCheckIn = ((_) async => two)
        ..onUndo = (_) async {};
      bloc.add(const CheckInRequested(attendeeId: 'att-c-2', name: 'Bo'));
      await pumpEventQueue();

      expect(bloc.state.rows, [one, two]);
      expect(
        bloc.state.outcome,
        const CheckInOutcome(
          write: CheckInWrite.checkIn,
          result: EventActionResult.done,
          name: 'Bo',
        ),
      );

      bloc.add(CheckInUndoRequested(two));
      await pumpEventQueue();

      expect(bloc.state.rows, [one]);
      expect(
        bloc.state.outcome,
        const CheckInOutcome(
          write: CheckInWrite.undo,
          result: EventActionResult.done,
          name: 'Bo',
        ),
      );
    });

    test('a write that lands reads the list again, for what others did '
        'meanwhile', () async {
      final bloc = await loaded();
      server
        ..calls.clear()
        ..listing([one, two, three])
        ..onCheckIn = ((_) async => two)
        ..onUndo = (_) async {};
      bloc.add(const CheckInRequested(attendeeId: 'att-c-2', name: 'Bo'));
      await pumpEventQueue();

      expect(server.reads, hasLength(1));
      expect(bloc.state.rows, [one, two, three]);
      expect(bloc.state.outcome?.result, EventActionResult.done);

      server.listing([three]);
      bloc.add(CheckInUndoRequested(two));
      await pumpEventQueue();

      expect(server.reads, hasLength(2));
      expect(bloc.state.rows, [three]);
    });

    test('a read asked for while one is out is still running when that one '
        'ends', () async {
      final bloc = await loaded();
      final reads = [
        for (var i = 0; i < 2; i++) Completer<PaginatedResult<EventCheckIn>>(),
      ];
      var sent = 0;
      server.onFetch = (_) => reads[sent++].future;
      bloc
        ..add(const CheckInsLoadRequested())
        ..add(const CheckInsLoadRequested());
      await pumpEventQueue();
      final states = <EventCheckInsState>[];
      final subscription = bloc.stream.listen(states.add);
      addTearDown(subscription.cancel);

      reads[0].complete(checkInPage([one]));
      await pumpEventQueue();
      expect(sent, 2);
      expect(states.map((state) => state.reading), isNot(contains(false)));

      reads[1].complete(checkInPage([one, two]));
      await pumpEventQueue();
      expect(bloc.state.reading, isFalse);
      expect(bloc.state.rows, [one, two]);
    });

    test("your own check-in names nobody, and is busy as 'self'", () async {
      final bloc = await loaded();
      final answer = Completer<EventCheckIn>();
      server
        ..calls.clear()
        ..onCheckIn = (_) => answer.future;
      bloc.add(const CheckInRequested());
      await pumpEventQueue();

      expect(bloc.state.busy, {EventCheckInsState.self});
      expect(server.calls, ['checkIn(e-1, o-1, self)']);

      answer.complete(two);
      await pumpEventQueue();
      expect(bloc.state.busy, isEmpty);
      expect(bloc.state.outcome?.name, isNull);
    });

    test('a read that began before a write is thrown away, and one is run '
        'after it', () async {
      final bloc = await loaded();
      final stale = Completer<PaginatedResult<EventCheckIn>>();
      server
        ..calls.clear()
        ..onFetch = ((_) => stale.future)
        ..onUndo = (_) async {};
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();
      bloc.add(CheckInUndoRequested(one));
      await pumpEventQueue();
      expect(bloc.state.rows, isEmpty);

      // From before the undo, so it still holds the row.
      server.listing([two]);
      final states = <EventCheckInsState>[];
      final subscription = bloc.stream.listen(states.add);
      addTearDown(subscription.cancel);
      stale.complete(checkInPage([one]));
      await pumpEventQueue();

      expect(states.map((state) => state.rows), isNot(contains([one])));
      expect(bloc.state.rows, [two]);
      expect(bloc.state.load, CheckInsLoad.ready);
      expect(server.reads, hasLength(2));
    });

    test('a read that began before a check-in does not drop its row', () async {
      final bloc = await loaded();
      final stale = Completer<PaginatedResult<EventCheckIn>>();
      server
        ..onFetch = ((_) => stale.future)
        ..onCheckIn = (_) async => two;
      bloc.add(const CheckInsLoadRequested());
      await pumpEventQueue();
      bloc.add(const CheckInRequested());
      await pumpEventQueue();

      final after = Completer<PaginatedResult<EventCheckIn>>();
      server.onFetch = (_) => after.future;
      stale.complete(checkInPage([one]));
      await pumpEventQueue();

      expect(bloc.state.rows, [one, two]);
      expect(bloc.state.reading, isTrue);
      after.complete(checkInPage([one, two]));
      await pumpEventQueue();
      expect(bloc.state.rows, [one, two]);
    });

    test('a check-in made before the list was read shows no list of one, and '
        'reads the whole of it', () async {
      server.onFetch = (_) async => throw _offline;
      final bloc = build()..add(const CheckInsLoadRequested());
      await pumpEventQueue();

      final list = Completer<PaginatedResult<EventCheckIn>>();
      server
        ..onFetch = ((_) => list.future)
        ..onCheckIn = (_) async => two;
      bloc.add(const CheckInRequested());
      await pumpEventQueue();
      expect(bloc.state.rows, isNull);
      expect(bloc.state.outcome?.result, EventActionResult.done);

      list.complete(checkInPage([one, two]));
      await pumpEventQueue();
      expect(bloc.state.rows, [one, two]);
    });

    test(
      'already checked in counts as done and reads the list again',
      () async {
        final bloc = await loaded();
        server
          ..calls.clear()
          ..listing([one, two])
          ..onCheckIn = (_) async => throw checkInRefused(
            EventWriteConflictException.checkInAlreadyExists,
            status: 409,
          );
        bloc.add(const CheckInRequested());
        await pumpEventQueue();

        expect(bloc.state.outcome?.result, EventActionResult.done);
        expect(bloc.state.outcome?.rereadsEvent, isTrue);
        expect(server.reads, hasLength(1));
        expect(bloc.state.rows, [one, two]);
      },
    );

    test('an undo of a check-in that is gone counts as done, takes its row '
        'out and reads the list again', () async {
      final bloc = await loaded();
      final list = Completer<PaginatedResult<EventCheckIn>>();
      server
        ..calls.clear()
        ..onFetch = ((_) => list.future)
        ..onUndo = (_) async => throw checkInRefused(
          EventWriteConflictException.checkInNotFound,
          status: 404,
        );
      bloc.add(CheckInUndoRequested(one));
      await pumpEventQueue();

      expect(bloc.state.outcome?.result, EventActionResult.done);
      expect(bloc.state.outcome?.rereadsEvent, isTrue);
      expect(bloc.state.rows, isEmpty);
      expect(server.reads, hasLength(1));

      // The server answers the same where the date is gone, which only the
      // list says.
      list.completeError(_gone);
      await pumpEventQueue();
      expect(bloc.state.load, CheckInsLoad.gone);
    });

    test('a plain 404 on a write is never done', () async {
      for (final (write, request) in [
        (CheckInWrite.checkIn, const CheckInRequested()),
        (CheckInWrite.undo, CheckInUndoRequested(one)),
      ]) {
        final bloc = await loaded();
        server
          ..calls.clear()
          ..onCheckIn = ((_) async => throw _gone)
          ..onUndo = (_) async => throw _gone;
        bloc.add(request);
        await pumpEventQueue();

        expect(
          bloc.state.outcome,
          CheckInOutcome(
            write: write,
            result: EventActionResult.failed,
            error: _gone,
            name: write == CheckInWrite.undo ? 'Ada' : null,
          ),
        );
        expect(bloc.state.outcome?.rereadsEvent, isTrue);
        expect(bloc.state.rows, [one]);
        expect(bloc.state.load, CheckInsLoad.ready);
        expect(server.reads, hasLength(1));
      }
    });

    test('writes run one after another, and a second press for the same '
        'person sends nothing', () async {
      final bloc = await loaded();
      final answers = [Completer<EventCheckIn>(), Completer<EventCheckIn>()];
      var sent = 0;
      server
        ..calls.clear()
        ..onCheckIn = (_) => answers[sent++].future;
      bloc
        ..add(const CheckInRequested(attendeeId: 'att-c-2'))
        ..add(const CheckInRequested(attendeeId: 'att-c-2'))
        ..add(const CheckInRequested(attendeeId: 'att-c-3'));
      await pumpEventQueue();

      expect(server.writes, ['checkIn(e-1, o-1, att-c-2)']);
      expect(bloc.state.busy, {'att-c-2', 'att-c-3'});

      server.listing([one, two]);
      answers[0].complete(two);
      await pumpEventQueue();
      expect(server.writes, [
        'checkIn(e-1, o-1, att-c-2)',
        'checkIn(e-1, o-1, att-c-3)',
      ]);
      expect(bloc.state.busy, {'att-c-3'});
      expect(bloc.state.rows, [one, two]);

      server.listing([one, two, three]);
      answers[1].complete(three);
      await pumpEventQueue();
      expect(server.writes, hasLength(2));
      expect(bloc.state.busy, isEmpty);
      expect(bloc.state.rows, [one, two, three]);
    });

    test(
      'a check-in that waited its turn is asked about then (#1502)',
      () async {
        final bloc = await loaded();
        final answer = Completer<EventCheckIn>();
        var ended = false;
        server
          ..calls.clear()
          ..onCheckIn = (_) => answer.future;
        CheckInDropped? recheck() => ended
            ? const CheckInDropped(
                CheckInWrite.checkIn,
                name: 'Cy',
                reason: EventDropReason.dateEnded,
              )
            : null;
        bloc
          ..add(CheckInRequested(attendeeId: 'att-c-2', recheck: recheck))
          ..add(
            CheckInRequested(
              attendeeId: 'att-c-3',
              name: 'Cy',
              recheck: recheck,
            ),
          );
        await pumpEventQueue();
        expect(server.writes, ['checkIn(e-1, o-1, att-c-2)']);

        ended = true;
        server.listing([one, two]);
        answer.complete(two);
        await pumpEventQueue();

        expect(server.writes, ['checkIn(e-1, o-1, att-c-2)']);
        // Read after the one that went, not after the one that didn't.
        expect(server.reads, hasLength(1));
        expect(bloc.state.busy, isEmpty);
        expect(
          bloc.state.outcome,
          const CheckInOutcome(
            write: CheckInWrite.checkIn,
            result: EventActionResult.changed,
            name: 'Cy',
            dropped: true,
            dropReason: EventDropReason.dateEnded,
          ),
        );
      },
    );

    test(
      'an undo its check drops is not sent, and reads nothing (#1502)',
      () async {
        final bloc = await loaded(confirmSession: () async => true);
        server.calls.clear();

        bloc.add(
          CheckInUndoRequested(
            one,
            recheck: () => const CheckInDropped(CheckInWrite.undo, name: 'Ada'),
          ),
        );
        await pumpEventQueue();

        expect(server.calls, isEmpty);
        expect(bloc.state.rows, [one]);
        expect(bloc.state.outcome?.dropped, isTrue);
        expect(bloc.state.outcome?.rereadsEvent, isFalse);
      },
    );

    test('an undo waits for the check-in that is out', () async {
      final bloc = await loaded();
      final answer = Completer<EventCheckIn>();
      server
        ..onCheckIn = ((_) => answer.future)
        ..onUndo = (_) async {};
      bloc
        ..add(const CheckInRequested(attendeeId: 'att-c-2'))
        ..add(CheckInUndoRequested(one));
      await pumpEventQueue();
      expect(server.writes, ['checkIn(e-1, o-1, att-c-2)']);

      server.listing([two]);
      answer.complete(two);
      await pumpEventQueue();
      expect(server.writes.last, 'undo(e-1, o-1, c-1)');
      expect(bloc.state.rows, [two]);
    });

    test("a session that is no longer this user's sends nothing", () async {
      var mine = true;
      final bloc = await loaded(confirmSession: () async => mine);
      mine = false;
      server.calls.clear();
      for (final request in [
        const CheckInRequested(),
        CheckInUndoRequested(one),
      ]) {
        bloc.add(request);
        await pumpEventQueue();

        expect(bloc.state.outcome?.result, EventActionResult.failed);
        expect(bloc.state.outcome?.error, isNull);
        expect(bloc.state.outcome?.rereadsEvent, isFalse);
        expect(bloc.state.busy, isEmpty);
      }
      expect(server.calls, isEmpty);
      expect(bloc.state.rows, [one]);
    });

    test('each write that lands, and each coded refusal, asks for the event '
        'to be read again', () async {
      for (final code in [
        EventWriteConflictException.checkInNotOpenYet,
        EventWriteConflictException.checkInTooLate,
        EventWriteConflictException.checkInAttendeeRemoved,
        EventWriteConflictException.checkInNotAttending,
        EventWriteConflictException.occurrenceEnded,
        EventWriteConflictException.occurrenceNotConfirmed,
        EventWriteConflictException.eventArchived,
      ]) {
        final bloc = await loaded();
        final error = checkInRefused(code);
        server.onCheckIn = (_) async => throw error;
        bloc.add(const CheckInRequested());
        await pumpEventQueue();

        expect(
          bloc.state.outcome,
          CheckInOutcome(
            write: CheckInWrite.checkIn,
            result: EventActionResult.changed,
            error: error,
          ),
          reason: code,
        );
        expect(bloc.state.outcome?.rereadsEvent, isTrue, reason: code);
        expect(bloc.state.rows, [one], reason: code);
      }

      final bloc = await loaded();
      server.onCheckIn = (_) async => throw _refused;
      bloc.add(const CheckInRequested());
      await pumpEventQueue();
      expect(bloc.state.outcome?.result, EventActionResult.refused);
      expect(bloc.state.outcome?.rereadsEvent, isTrue);

      server.onCheckIn = (_) async => two;
      bloc.add(const CheckInRequested());
      await pumpEventQueue();
      expect(bloc.state.outcome?.result, EventActionResult.done);
      expect(bloc.state.outcome?.rereadsEvent, isTrue);

      server.onUndo = (_) async {};
      bloc.add(CheckInUndoRequested(two));
      await pumpEventQueue();
      expect(bloc.state.outcome?.result, EventActionResult.done);
      expect(bloc.state.outcome?.rereadsEvent, isTrue);
    });

    test('a write whose answer was lost reads both again, since it may have '
        'landed', () async {
      final bloc = await loaded();
      server
        ..calls.clear()
        ..listing([one, two])
        ..onCheckIn = (_) async => throw _offline;
      bloc.add(const CheckInRequested());
      await pumpEventQueue();

      expect(bloc.state.outcome?.result, EventActionResult.failed);
      expect(bloc.state.outcome?.error, _offline);
      expect(bloc.state.outcome?.rereadsEvent, isTrue);
      expect(server.reads, hasLength(1));
      expect(bloc.state.rows, [one, two]);
    });

    test('a dropped write says why, and reads nothing', () async {
      final bloc = await loaded();
      server.calls.clear();
      bloc.add(
        const CheckInDropped(
          CheckInWrite.undo,
          name: 'Ada',
          reason: EventDropReason.dateEnded,
        ),
      );
      await pumpEventQueue();

      expect(
        bloc.state.outcome,
        const CheckInOutcome(
          write: CheckInWrite.undo,
          result: EventActionResult.changed,
          name: 'Ada',
          dropped: true,
          dropReason: EventDropReason.dateEnded,
        ),
      );
      expect(bloc.state.outcome?.rereadsEvent, isFalse);
      expect(server.calls, isEmpty);

      bloc.add(const CheckInsOutcomeDismissed());
      await pumpEventQueue();
      expect(bloc.state.outcome, isNull);
    });

    test('an outcome like the last is a new one', () async {
      final bloc = await loaded();
      final outcomes = <CheckInOutcome?>[];
      final subscription = bloc.stream.listen((s) => outcomes.add(s.outcome));
      addTearDown(subscription.cancel);
      const drop = CheckInDropped(CheckInWrite.checkIn);
      bloc
        ..add(drop)
        ..add(drop);
      await pumpEventQueue();

      expect(outcomes, [isNotNull, isNull, isNotNull]);
    });

    test('closing with a write out emits nothing after', () async {
      final bloc = await loaded();
      final answer = Completer<EventCheckIn>();
      server
        ..calls.clear()
        ..onCheckIn = (_) => answer.future;
      bloc
        ..add(const CheckInRequested())
        ..add(CheckInUndoRequested(one));
      await pumpEventQueue();
      final closing = bloc.close();
      answer.complete(two);
      await closing;
      await pumpEventQueue();

      expect(bloc.state.rows, [one]);
      // The undo hadn't gone out, and never does.
      expect(server.calls, ['checkIn(e-1, o-1, self)']);
    });
  });
}
