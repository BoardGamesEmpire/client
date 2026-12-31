import 'package:events/src/bloc/event_actions_state.dart';
import 'package:events/src/bloc/event_check_ins_event.dart';
import 'package:events/src/bloc/event_check_ins_state.dart';
import 'package:events/src/bloc/session_checked_reads.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hydration/hydration.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Who has arrived at one date of an event: reads the list, checks people in
/// and undoes a check-in (#1302). Online only: nothing is cached or queued.
///
/// ## Reading
///
/// A read takes every page before its rows show, since the page says from
/// them whether the viewer is checked in, and part of a list can't say
/// that. A read that fails on any page leaves the rows as they were. One the
/// server refuses, with a 403 or a 404, drops them. One read is out at a
/// time, and a request meanwhile reads once more after it.
///
/// Pages are offsets into a list that moves. An undo between two of them
/// moves every later row up, so one is never read, and the undone one stays.
/// Where the pages' totals show that, the list is read again from its first
/// page, and one that shows it every time is a read that failed. An undo and
/// somebody else's check-in between the same two pages leave the totals as
/// they were, and are seen by the next read.
///
/// ## Writing
///
/// Writes go one after another, in the order they were asked for. One for a
/// person whose last is still waiting or out is ignored, so a second press
/// sends nothing.
///
/// A write's own answer changes the rows at once. A read that began before
/// that answer can hold the list as it was, so it is thrown away, whenever
/// it lands, and one is run after it.
///
/// The list is read again after every write that was sent, whatever its
/// answer: that speaks for one person, and others may have come or been
/// undone meanwhile. The event is the page's to read again
/// (`CheckInOutcome.rereadsEvent`).
///
/// The page checks a write as it asks for it, and it is asked about again
/// just before it goes: in its turn, once the session is confirmed (#1502). One
/// the date or the viewer's role stopped offering meanwhile is not sent, ends
/// as one the page dropped does, and reads nothing.
///
/// ## The session
///
/// On web every tab shares one session cookie, and a sign-in in another tab
/// moves it to another user under this page (#432). So `confirmSession` is
/// asked before each read, again before each of its pages is used, and
/// before each write goes out. A no, or a throw, fails the read, or fails
/// the write with no error and sends nothing. A null `confirmSession`, as on
/// native, is always yes. A write's answer is not asked about again: who
/// arrived is the same for everyone who may read it.
///
/// ## Closing
///
/// A write that is out when the bloc closes still lands on the server, and
/// emits nothing. One still waiting its turn is not sent.
class EventCheckInsBloc extends Bloc<EventCheckInsEvent, EventCheckInsState> {
  EventCheckInsBloc({
    required this._eventId,
    required this._occurrenceId,
    required this._remote,
    this._confirmSession,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.check_ins'),
       super(const EventCheckInsState()) {
    on<CheckInsLoadRequested>((_, emit) => _read(emit));
    on<CheckInRequested>(_onCheckInRequested);
    on<CheckInUndoRequested>(_onUndoRequested);
    on<CheckInDropped>(_onDropped);
    on<CheckInsOutcomeDismissed>(_onOutcomeDismissed);
  }

  final String _eventId;
  final String _occurrenceId;
  final EventCheckInRemoteDataSource _remote;
  final Future<bool> Function()? _confirmSession;
  final BgeLogger _logger;

  late final SessionCheckedReads<String> _reads = SessionCheckedReads(
    confirmSession: _confirmSession,
    logger: _logger,
  );

  /// How many writes have been answered, in any way. A read that sees it
  /// move began before that answer.
  int _answered = 0;

  /// How many times one read walks the list before it gives up on one that
  /// won't hold still.
  static const _maxWalks = 3;

  /// Ends when every write asked for so far has.
  Future<void> _lastWrite = Future.value();

  Future<void> _read(Emitter<EventCheckInsState> emit) =>
      _reads.run(_occurrenceId, (_) => _readOnce(emit));

  /// Reads every page of the list. Never throws.
  Future<void> _readOnce(Emitter<EventCheckInsState> emit) async {
    final answered = _answered;
    bool stale() => answered != _answered;

    emit(state.copyWith(reading: true));
    if (!await _reads.confirmed('Check-ins not read')) {
      _readFailed(emit);
      return;
    }
    if (_reads.closing) return;

    // By the attendee, who is checked in once: a row can repeat on a later
    // page, and somebody undone and checked in again has a new one there.
    final rows = <String, EventCheckIn>{};
    var mine = true;
    late bool moved;
    late PagesEnd<EventCheckIn> end;
    for (var walk = 1; walk <= _maxWalks; walk++) {
      rows.clear();
      moved = false;
      int? total;
      end = await drainPages<EventCheckIn>(
        fetch: (page) =>
            _remote.fetchCheckIns(_eventId, _occurrenceId, page: page),
        take: (result, _) async {
          mine = await _reads.confirmed('Check-ins answer dropped');
          if (!mine || stale() || _reads.closing) return false;
          for (final row in result.items) {
            // Out first, so the newer row takes its own place in the order.
            rows
              ..remove(row.attendeeId)
              ..[row.attendeeId] = row;
          }
          final before = total;
          total = result.meta.total;
          moved |= before != null && result.meta.total < before;
          return true;
        },
      );
      if (_reads.closing) return;
      // The write that made it stale asked for the read that follows this
      // one.
      if (stale()) return;
      if (end is! PagesLast<EventCheckIn>) break;
      moved |= rows.length != total;
      if (!moved) break;
    }

    switch (end) {
      case PagesLast() when moved:
        _logger.warn('Check-ins kept moving while they were read');
        _readFailed(emit);
      case PagesLast():
        emit(
          state.copyWith(
            rows: () => List.unmodifiable(rows.values),
            load: CheckInsLoad.ready,
            reading: _reads.queued,
          ),
        );
      case PagesFetchFailed(:final error, :final stackTrace):
        final refused = switch (error) {
          EventRemoteForbiddenException() => CheckInsLoad.forbidden,
          EventRemoteNotFoundException() => CheckInsLoad.gone,
          _ => null,
        };
        if (refused == null) {
          _logger.warn(
            'Check-ins read failed',
            error: error,
            stackTrace: stackTrace,
          );
          _readFailed(emit);
          return;
        }
        _logger.info('Check-ins read refused', error: error);
        // A refusal can be another user's, once the session has moved.
        if (!await _reads.confirmed('Check-ins refusal dropped')) {
          _readFailed(emit);
          return;
        }
        if (_reads.closing || stale()) return;
        emit(
          state.copyWith(
            rows: () => null,
            load: refused,
            reading: _reads.queued,
          ),
        );
      case PagesOverran():
        _logger.warn('Check-ins read ran past its own last page');
        _readFailed(emit);
      case PagesStopped():
        // Only a session that said no is left: closing and a stale read
        // returned above.
        assert(!mine, 'a walk stopped for no reason');
        _readFailed(emit);
    }
  }

  /// Ends a read as failed, keeping the rows.
  void _readFailed(Emitter<EventCheckInsState> emit) {
    if (_reads.closing) return;
    emit(state.copyWith(load: CheckInsLoad.failed, reading: _reads.queued));
  }

  Future<void> _onCheckInRequested(
    CheckInRequested event,
    Emitter<EventCheckInsState> emit,
  ) => _write(
    CheckInWrite.checkIn,
    emit,
    person: event.attendeeId ?? EventCheckInsState.self,
    name: event.name,
    already: EventWriteConflictException.checkInAlreadyExists,
    recheck: event.recheck,
    send: () async {
      final row = await _remote.checkIn(
        _eventId,
        _occurrenceId,
        attendeeId: event.attendeeId,
      );
      List<EventCheckIn> withRow(List<EventCheckIn> rows) => [
        for (final each in rows)
          if (each.id != row.id && each.attendeeId != row.attendeeId) each,
        row,
      ];
      return withRow;
    },
  );

  Future<void> _onUndoRequested(
    CheckInUndoRequested event,
    Emitter<EventCheckInsState> emit,
  ) {
    final id = event.checkIn.id;
    List<EventCheckIn> without(List<EventCheckIn> rows) => [
      for (final each in rows)
        if (each.id != id) each,
    ];
    return _write(
      CheckInWrite.undo,
      emit,
      person: event.checkIn.attendeeId,
      name: event.checkIn.attendee?.name,
      already: EventWriteConflictException.checkInNotFound,
      onAlready: without,
      recheck: event.recheck,
      send: () async {
        await _remote.undoCheckIn(_eventId, _occurrenceId, id);
        return without;
      },
    );
  }

  /// Sends one write about [person], in its turn, and settles its answer.
  ///
  /// [send] answers with the change it makes to the rows. [already] is the
  /// server's code for a write that was so before it came, which is done,
  /// and [onAlready] the change that makes, if any. [recheck] is asked in its
  /// turn, and what it answers is said in place of sending it.
  Future<void> _write(
    CheckInWrite write,
    Emitter<EventCheckInsState> emit, {
    required String person,
    required String? name,
    required String already,
    required CheckInDropped? Function()? recheck,
    required Future<_RowsChange> Function() send,
    _RowsChange? onAlready,
  }) async {
    if (_reads.closing || state.busy.contains(person)) return;
    // Marked before anything is awaited, so a second press finds it.
    emit(
      state.copyWith(busy: {...state.busy, person}, outcome: () => null),
    );

    final turn = _lastWrite.then(
      (_) => _attempt(
        write,
        send,
        already: already,
        onAlready: onAlready,
        recheck: recheck,
      ),
    );
    _lastWrite = turn;
    final (:result, :error, :change, :sent, :dropped) = await turn;
    if (_reads.closing) return;

    if (sent) _answered++;
    final rows = state.rows;
    _says(
      dropped != null
          ? _droppedOutcome(dropped)
          : CheckInOutcome(
              write: write,
              result: result,
              error: error,
              name: name,
            ),
      emit,
      busy: {...state.busy}..remove(person),
      rows: rows == null || change == null
          ? rows
          : List.unmodifiable(change(rows)),
    );

    // One that is out now is stale, and this marks the read after it.
    if (sent) await _read(emit);
  }

  /// Sends [send] once the session is confirmed and [recheck] says nothing
  /// against it, and answers how it ended. Never throws.
  Future<_Ended> _attempt(
    CheckInWrite write,
    Future<_RowsChange> Function() send, {
    required String already,
    required _RowsChange? onAlready,
    required CheckInDropped? Function()? recheck,
  }) async {
    _Ended ended(
      EventActionResult result, {
      Object? error,
      _RowsChange? change,
      bool sent = true,
      CheckInDropped? dropped,
    }) => (
      result: result,
      error: error,
      change: change,
      sent: sent,
      dropped: dropped,
    );

    final request = switch (write) {
      CheckInWrite.checkIn => 'Check-in',
      CheckInWrite.undo => 'Check-in undo',
    };
    if (_reads.closing || !await _reads.confirmed('$request not sent')) {
      return ended(EventActionResult.failed, sent: false);
    }
    if (_reads.closing) return ended(EventActionResult.failed, sent: false);
    if (recheck?.call() case final dropped?) {
      _logger.info('$request not sent: the date changed meanwhile');
      return ended(EventActionResult.changed, sent: false, dropped: dropped);
    }

    try {
      return ended(EventActionResult.done, change: await send());
    } on EventWriteConflictException catch (error) {
      _logger.info('$request refused as things stand', error: error);
      return error.code == already
          ? ended(EventActionResult.done, change: onAlready)
          : ended(EventActionResult.changed, error: error);
    } on EventWriteRefusedException catch (error) {
      _logger.info('$request refused', error: error);
      return ended(EventActionResult.refused, error: error);
    } on EventRemoteNotFoundException catch (error) {
      _logger.info('$request found something gone', error: error);
      return ended(EventActionResult.failed, error: error);
    } on Object catch (error, stackTrace) {
      _logger.warn('$request failed', error: error, stackTrace: stackTrace);
      return ended(EventActionResult.failed, error: error);
    }
  }

  void _onDropped(CheckInDropped event, Emitter<EventCheckInsState> emit) {
    if (_reads.closing) return;
    _says(_droppedOutcome(event), emit);
  }

  static CheckInOutcome _droppedOutcome(CheckInDropped dropped) =>
      CheckInOutcome(
        write: dropped.write,
        result: EventActionResult.changed,
        name: dropped.name,
        dropped: true,
        dropReason: dropped.reason,
      );

  /// Emits [outcome], with [busy] and [rows] where they changed. The last
  /// outcome is cleared first, so one like it is a new one to the page, and
  /// to a screen reader.
  void _says(
    CheckInOutcome outcome,
    Emitter<EventCheckInsState> emit, {
    Set<String>? busy,
    List<EventCheckIn>? rows,
  }) {
    if (state.outcome != null) emit(state.copyWith(outcome: () => null));
    emit(
      state.copyWith(
        rows: rows == null ? null : () => rows,
        busy: busy,
        outcome: () => outcome,
      ),
    );
  }

  void _onOutcomeDismissed(
    CheckInsOutcomeDismissed event,
    Emitter<EventCheckInsState> emit,
  ) {
    if (state.outcome == null || _reads.closing) return;
    emit(state.copyWith(outcome: () => null));
  }

  @override
  Future<void> close() {
    _reads.startClosing();
    return super.close();
  }
}

/// What a write's answer makes of the rows.
typedef _RowsChange = List<EventCheckIn> Function(List<EventCheckIn> rows);

/// How a write ended: whether it was sent, what its answer makes of the rows,
/// and the drop its check answered, if it did.
typedef _Ended = ({
  EventActionResult result,
  Object? error,
  _RowsChange? change,
  bool sent,
  CheckInDropped? dropped,
});
