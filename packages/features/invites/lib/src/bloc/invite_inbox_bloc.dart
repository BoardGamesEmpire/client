import 'dart:async';

import 'package:analytics/analytics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:invites/src/bloc/invite_inbox_event.dart';
import 'package:invites/src/bloc/invite_inbox_state.dart';
import 'package:invites/src/bloc/invite_pages.dart';
import 'package:invites/src/invite_answer.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Drives the invite inbox (#455, #454, #511): the pending invites sent to
/// the user, to a household or to an event, and accepting or declining
/// them. The server leaves out a household invite awaiting approval until
/// it is approved.
///
/// Nothing is cached; the inbox is read when the screen opens. The rows and
/// their pages follow [InvitePages], and an answer settles against the rows
/// on screen when it ends, as the household invite list's actions do (see
/// `HouseholdInviteListBloc`).
///
/// An invite of a kind this app doesn't know can be declined but not
/// accepted ([inviteAnswersFor]): an accept on it is ignored.
///
/// After an accept, `onAccepted` brings what was joined onto the device. It
/// is not awaited: the inbox has its answer, and that pass reports through
/// its own status.
///
/// It runs after an accept that may have gone through too (#560): one
/// refused 409, one that got no answer, or one answered 2xx with a body the
/// client can't read, since its answer may have been lost or unusable. One
/// the server never processed, such as a throttled one or one a proxy
/// stopped, doesn't run it: the pass reads every page of a list again. The
/// outcome keeps its refusal or failure. The pass is safe when the user
/// didn't join: it finds nothing new. A 409 coded as already accepted
/// settles as a done accept instead, built from the row, since the refusal
/// carries no acceptance. It still reads the inbox again, as any 409 does:
/// the server dropped the row before the inbox knew, so a More read since
/// may have skipped one. A decline never runs it.
class InviteInboxBloc extends Bloc<InviteInboxEvent, InviteInboxState> {
  InviteInboxBloc({
    required this._remote,
    required this._analytics,
    this._onAccepted,
    this._pageSize = PartyInviteRemoteDataSource.defaultPageSize,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.invites.inbox'),
       super(const InviteInboxLoading()) {
    _pages = InvitePages<PartyInvite>(
      fetch: (page, limit) => _remote.fetchInbox(page: page, limit: limit),
      idOf: (invite) => invite.id,
      pageSize: _pageSize,
      logger: _logger,
    );
    on<InviteInboxLoadRequested>((_, emit) => _load(emit));
    on<InviteInboxMoreRequested>(_onMoreRequested);
    on<InviteInboxAnswerRequested>(_onAnswerRequested);
    on<InviteInboxOutcomeDismissed>(_onOutcomeDismissed);
  }

  final PartyInviteRemoteDataSource _remote;
  final AnalyticsRecorder _analytics;
  final Future<void> Function(InviteAcceptance accepted)? _onAccepted;
  final int _pageSize;
  final BgeLogger _logger;

  late final InvitePages<PartyInvite> _pages;
  final Set<String> _busy = {};
  InviteInboxOutcome? _outcome;

  Future<void> _load(Emitter<InviteInboxState> emit) async {
    if (_pages.rows == null) emit(const InviteInboxLoading());
    try {
      if (!await _pages.load()) return;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Invite inbox read failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(const InviteInboxFailed());
      return;
    }
    _emitReady(emit);
    if (_pages.moreWaiting && !isClosed) add(const InviteInboxMoreRequested());
  }

  Future<void> _onMoreRequested(
    InviteInboxMoreRequested event,
    Emitter<InviteInboxState> emit,
  ) => _pages.more(() => _emitReady(emit));

  Future<void> _onAnswerRequested(
    InviteInboxAnswerRequested event,
    Emitter<InviteInboxState> emit,
  ) async {
    final id = event.inviteId;
    final row = _pages.rows?.where((invite) => invite.id == id).firstOrNull;
    if (row == null || _busy.contains(id)) return;
    if (!inviteAnswersFor(row.context).contains(event.action)) return;

    _busy.add(id);
    _outcome = null;
    _emitReady(emit);
    final more = _pages.moreMark;

    InviteAcceptance? accepted;
    InviteAnswerResult result;
    Object? failure;
    var settledUnseen = false;
    try {
      switch (event.action) {
        case InviteAnswer.accept:
          accepted = await _remote.accept(id);
        case InviteAnswer.decline:
          await _remote.decline(id, context: row.context);
      }
      result = InviteAnswerResult.done;
    } on InviteRefusedException catch (error) {
      final settled =
          event.action == InviteAnswer.accept && _alreadyAccepted(error)
          ? _acceptanceOf(row)
          : null;
      if (settled != null) {
        accepted = settled;
        result = InviteAnswerResult.done;
        settledUnseen = true;
      } else {
        result = InviteAnswerResult.refused;
        failure = error;
      }
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Invite ${event.action.name} failed',
        error: error,
        stackTrace: stackTrace,
      );
      result = InviteAnswerResult.failed;
      failure = error;
    }

    // Not one the server had already accepted (#976): that may have been
    // counted on the device that accepted it. Where that was this one, and the
    // answer was lost, it goes uncounted rather than risk counting it twice.
    if (accepted case final JoinedHousehold joined when !settledUnseen) {
      _analytics.record(
        () => HouseholdInviteAccepted(role: _joinedAs(joined, row)),
      );
    }

    _busy.remove(id);
    // An answered invite leaves the inbox whatever its new status: the
    // inbox lists only open invites. A refused one stays until the inbox is
    // read again below, which drops it if the server no longer lists it, as
    // when an event was deleted after the inbox was read.
    final rows = _pages.rows;
    if (rows != null && result == InviteAnswerResult.done) {
      _pages.rows = [
        for (final invite in rows)
          if (invite.id != id) invite,
      ];
    }
    _outcome = InviteInboxOutcome(
      action: event.action,
      result: result,
      context: row.context,
      accepted: accepted,
      error: failure,
    );
    _emitReady(emit);

    final onAccepted = _onAccepted;
    final joined =
        accepted ??
        (event.action == InviteAnswer.accept && _mayHaveGoneThrough(failure)
            ? _acceptanceOf(row)
            : null);
    if (joined != null && onAccepted != null) {
      unawaited(onAccepted(joined));
    }

    // An invite already accepted left the server's inbox at some earlier
    // point the inbox never saw, so any More since may have skipped a row.
    final outOfDate =
        settledUnseen ||
        failure is InviteRefusedException &&
            const {404, 409, 410}.contains(failure.statusCode);
    // An answered invite leaves the server's inbox too, so a More out
    // meanwhile may have skipped a row.
    final skipped = result == InviteAnswerResult.done && _pages.moreSince(more);
    if ((_pages.reading || outOfDate || skipped) && !isClosed) {
      add(const InviteInboxLoadRequested());
    }
  }

  /// The role [joined] gave: the one its invite names, or else [row]'s, the
  /// invite as the inbox read it.
  static HouseholdRole _joinedAs(JoinedHousehold joined, PartyInvite row) {
    for (final context in [joined.invite.context, row.context]) {
      if (context case HouseholdInviteContext(:final role?)) return role;
    }
    return HouseholdRole.unknown;
  }

  /// A 409 saying the invite is no longer outstanding because it was
  /// accepted.
  static bool _alreadyAccepted(InviteRefusedException error) =>
      error.statusCode == 409 &&
      error.code == InviteRefusedException.inviteNotOutstanding &&
      error.state == 'Accepted';

  /// Whether an accept that ended in [failure] may have created the
  /// membership: any 409, no answer from the server, a 5xx, or a 2xx whose
  /// body couldn't be read. A refused session, a throttle and an answer from
  /// something in front of the API each say the accept was not processed.
  static bool _mayHaveGoneThrough(Object? failure) => switch (failure) {
    InviteRefusedException(:final statusCode) => statusCode == 409,
    InviteTransientException(:final statusCode) => switch (remoteFailureKind(
      statusCode: statusCode,
      transient: true,
    )) {
      RemoteFailureKind.sessionRejected ||
      RemoteFailureKind.throttled ||
      RemoteFailureKind.notTheApi ||
      RemoteFailureKind.refused => false,
      RemoteFailureKind.noAnswer ||
      RemoteFailureKind.serverError ||
      RemoteFailureKind.retryableConflict ||
      RemoteFailureKind.unreadableSuccess => true,
    },
    InvitePermanentException(:final statusCode?) =>
      statusCode >= 200 && statusCode < 300,
    _ => false,
  };

  /// What accepting [row] joins, from the row alone, with the invite as an
  /// accept leaves it. Null when the row doesn't say.
  static InviteAcceptance? _acceptanceOf(PartyInvite row) {
    final invite = row.copyWith(status: HouseholdInviteStatus.accepted);
    return switch (row.context) {
      HouseholdInviteContext(:final householdId?) => JoinedHousehold(
        invite,
        householdId,
      ),
      EventInviteContext(:final eventId) => JoinedEvent(invite, eventId),
      _ => null,
    };
  }

  void _onOutcomeDismissed(
    InviteInboxOutcomeDismissed event,
    Emitter<InviteInboxState> emit,
  ) {
    if (_outcome == null) return;
    _outcome = null;
    _emitReady(emit);
  }

  void _emitReady(Emitter<InviteInboxState> emit) {
    final rows = _pages.rows;
    if (rows == null) return;
    emit(
      InviteInboxReady(
        invites: rows,
        hasMore: _pages.hasMore,
        loadingMore: _pages.loadingMore,
        busy: {..._busy},
        outcome: _outcome,
      ),
    );
  }
}
