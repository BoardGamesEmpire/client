import 'dart:async';

import 'package:analytics/analytics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:invites/src/bloc/invite_inbox_event.dart';
import 'package:invites/src/bloc/invite_inbox_state.dart';
import 'package:invites/src/bloc/invite_pages.dart';
import 'package:invites/src/invite_answer.dart';
import 'package:invites/src/invite_answer_outcome.dart';
import 'package:invites/src/send_invite_answer.dart';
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
/// The answer itself is [sendInviteAnswer]'s. After an accept, `onAccepted`
/// brings what was joined onto the device, and after one that may have gone
/// through, what would have been (#560). It is not awaited: the inbox has
/// its answer, and that pass reports through its own status.
///
/// An accept refused as already accepted settles as a done one. It still
/// reads the inbox again, as any 409 does: the server dropped the row before
/// the inbox knew, so a More read since may have skipped one.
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
    on<InviteInboxLoadRequested>(_load);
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
  InviteAnswerOutcome? _outcome;

  Future<void> _load(
    InviteInboxLoadRequested event,
    Emitter<InviteInboxState> emit,
  ) async {
    if (_pages.rows == null) emit(const InviteInboxLoading());
    try {
      final answered = await _pages.load(
        keepsRowsOn: event.keepsRows
            ? (error) => error is InviteTransientException
            : null,
      );
      if (!answered) return;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Invite inbox read failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_pages.rows == null) {
        emit(const InviteInboxFailed());
        return;
      }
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

    final sent = await sendInviteAnswer(
      remote: _remote,
      invite: row,
      answer: event.action,
      logger: _logger,
    );
    final outcome = sent.outcome;

    // Not one the server had already accepted (#976): that may have been
    // counted on the device that accepted it. Where that was this one, and the
    // answer was lost, it goes uncounted rather than risk counting it twice.
    if (outcome.accepted case final JoinedHousehold joined
        when !sent.alreadyAccepted) {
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
    if (rows != null && outcome.result == InviteAnswerResult.done) {
      _pages.rows = [
        for (final invite in rows)
          if (invite.id != id) invite,
      ];
    }
    _outcome = outcome;
    _emitReady(emit);

    final onAccepted = _onAccepted;
    final joined = sent.joined;
    if (joined != null && onAccepted != null) {
      unawaited(onAccepted(joined));
    }

    // An answered invite leaves the server's inbox too, so a More out
    // meanwhile may have skipped a row.
    final skipped =
        outcome.result == InviteAnswerResult.done && _pages.moreSince(more);
    // An invite already accepted left the server's inbox at some earlier
    // point the inbox never saw, so any More since may have skipped a row.
    if ((_pages.reading || sent.outOfDate || skipped) && !isClosed) {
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
