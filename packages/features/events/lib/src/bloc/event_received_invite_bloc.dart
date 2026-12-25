import 'dart:async';

import 'package:events/src/bloc/event_received_invite_event.dart';
import 'package:events/src/bloc/event_received_invite_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:invites/invites.dart'
    show
        InviteAnswer,
        InviteAnswerOutcome,
        InviteAnswerResult,
        sendInviteAnswer;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// The viewer's own open invite to an event, on the event's screen (#1229):
/// finding it, and accepting or declining it.
///
/// Nothing is cached or queued. The event's read doesn't say that the viewer
/// is invited, so the invite is looked for in their inbox, as the screen asks
/// once a read says they don't attend. One page of a hundred event invites
/// is read: past that the inbox still lists the invite. A lookup that fails
/// is logged and shows nothing, since most people it would interrupt have no
/// invite.
///
/// ## Lookups and answers
///
/// Of lookups that overlap, the last asked for wins. One that is out as an
/// answer starts is dropped when it lands: the server may have read it before
/// the answer, and it would put a settled invite back. For the same reason
/// none is sent until the answer is over, whose end has the event read again
/// where the invite may be out of date, and that read's end looks again.
///
/// ## What an answer leaves
///
/// [sendInviteAnswer] sends it and says how it ended. After an accept,
/// `onAccepted` brings the event onto the device, and after one that may have
/// gone through too (#560). It isn't awaited, and runs even where the bloc
/// has closed meanwhile. The invite goes with an accept that is done. One
/// refused or failed keeps it. After every answer that was sent, however it
/// went, `onAnswered` is told, closed or not, for another list of the
/// viewer's invites to read itself again.
///
/// The viewer's open invite can be all that lets them read the event. A
/// decline that is done takes it away, and an answer refused because the
/// invite is out of date says that something else had. So either stops in
/// [EventReceivedInvitePhase.ended], with its outcome held back, until the
/// screen has read the event again and says it stays
/// ([EventReceivedInviteEventStays]). Where it leaves, the phase stands, and
/// the screen says what was held.
///
/// An outcome otherwise stays until it is dismissed or another answer is
/// sent, even once the invite is gone. The one exception is an answer that
/// failed, which goes when the viewer turns out to attend: an accept may
/// only have lost its answer, and "Try again" would stand over an event with
/// nothing left to try.
///
/// ## Whose session
///
/// On web a sign-in in another tab moves the session to another user under
/// this screen (#432), so `confirmSession` is asked before an answer goes
/// out, as the event's other invite writes ask it (`EventInvitesBloc`). A no
/// fails the answer with no error, and nothing is read again: nothing
/// reached the server.
///
/// An accept is asked about once more after that check
/// ([EventReceivedInviteAnswerRequested.stillTakesAccept]). One the event no
/// longer takes is dropped: it ends refused, with no error, and nothing is
/// read again, since what said so is already on the screen.
class EventReceivedInviteBloc
    extends Bloc<EventReceivedInviteEvent, EventReceivedInviteState> {
  EventReceivedInviteBloc({
    required this._invites,
    this._confirmSession,
    this._onAccepted,
    this._onAnswered,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.received_invite'),
       super(const EventReceivedInviteState()) {
    on<EventReceivedInviteLookupRequested>(_onLookupRequested);
    on<EventReceivedInviteAnswerRequested>(_onAnswerRequested);
    on<EventReceivedInviteEventStays>(_onEventStays);
    on<EventReceivedInviteCleared>(_onCleared);
    on<EventReceivedInviteOutcomeDismissed>(_onOutcomeDismissed);
  }

  final PartyInviteRemoteDataSource _invites;
  final Future<bool> Function()? _confirmSession;
  final Future<void> Function()? _onAccepted;
  final void Function()? _onAnswered;
  final BgeLogger _logger;

  final StreamController<void> _rereads = StreamController<void>.broadcast();

  /// Counts lookups, and what makes the ones out stale, so that one landing
  /// can tell whether it is still wanted.
  int _lookup = 0;

  /// Whether the invite was cleared while an answer to it was out, for that
  /// answer's end to take it away.
  bool _clearedMeanwhile = false;

  /// Whether that was because the viewer attends.
  bool _attendingMeanwhile = false;

  /// Asks the screen to read the event again, after an accept that is done or
  /// may be. What can take the event away asks through
  /// [EventReceivedInvitePhase.ended] instead, since the screen owes it an
  /// answer.
  Stream<void> get rereads => _rereads.stream;

  Future<void> _onLookupRequested(
    EventReceivedInviteLookupRequested event,
    Emitter<EventReceivedInviteState> emit,
  ) async {
    if (state.phase != EventReceivedInvitePhase.idle) return;
    final lookup = ++_lookup;
    final List<PartyInvite> page;
    try {
      page = (await _invites.fetchInbox(
        kind: PartyInviteKind.event,
        limit: PartyInviteRemoteDataSource.maxPageSize,
      )).items;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Event invite lookup failed',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    // Overtaken by a later one, by an answer, or by the invite going.
    if (lookup != _lookup) return;

    final invite = page
        .where(
          (invite) => switch (invite.context) {
            EventInviteContext(:final eventId) => eventId == event.eventId,
            _ => false,
          },
        )
        .firstOrNull;
    emit(EventReceivedInviteState(invite: invite, outcome: state.outcome));
  }

  Future<void> _onAnswerRequested(
    EventReceivedInviteAnswerRequested event,
    Emitter<EventReceivedInviteState> emit,
  ) async {
    if (state.phase != EventReceivedInvitePhase.idle) return;
    final invite = state.invite;
    final answer = event.answer;
    if (invite == null || invite.id != event.invite.id) {
      // An accept has no dialog for the invite to go under, only the frame
      // that is about to take its button away.
      if (answer == InviteAnswer.decline) _dropDecline(event.invite, emit);
      return;
    }
    _lookup++;
    _clearedMeanwhile = false;
    _attendingMeanwhile = false;
    emit(
      EventReceivedInviteState(
        invite: invite,
        answering: answer,
        phase: EventReceivedInvitePhase.sending,
      ),
    );

    final confirmed = await sessionConfirmed(
      _confirmSession,
      logger: _logger,
      stopped: 'Event invite ${answer.name} not sent',
    );
    final dropped =
        confirmed &&
        answer == InviteAnswer.accept &&
        event.stillTakesAccept?.call() == false;
    if (!confirmed || dropped) {
      _settle(
        invite,
        InviteAnswerOutcome(
          action: answer,
          result: dropped
              ? InviteAnswerResult.refused
              : InviteAnswerResult.failed,
          context: invite.context,
        ),
        emit,
      );
      return;
    }

    final sent = await sendInviteAnswer(
      remote: _invites,
      invite: invite,
      answer: answer,
      logger: _logger,
    );
    final joined = sent.joined != null;
    // Before anything that needs the screen: it may have gone meanwhile, and
    // the invite is answered all the same.
    final onAccepted = _onAccepted;
    if (joined && onAccepted != null) unawaited(onAccepted());
    _onAnswered?.call();

    final mayTakeEvent = switch (sent.outcome.result) {
      InviteAnswerResult.done => answer == InviteAnswer.decline,
      InviteAnswerResult.refused => sent.outOfDate,
      InviteAnswerResult.failed => false,
    };
    if (mayTakeEvent) {
      emit(
        EventReceivedInviteState(
          invite: invite,
          answering: answer,
          phase: EventReceivedInvitePhase.ended,
          held: sent.outcome,
        ),
      );
      return;
    }

    _settle(_left(invite, sent.outcome), sent.outcome, emit);
    if (joined && !_rereads.isClosed) _rereads.add(null);
  }

  /// Ends a decline of [gone], which went before it was confirmed, without
  /// sending it. As the refusal the server would have answered with: silent,
  /// the person would hear nothing happen (#655).
  void _dropDecline(PartyInvite gone, Emitter<EventReceivedInviteState> emit) {
    emit(
      EventReceivedInviteState(
        invite: state.invite,
        outcome: InviteAnswerOutcome(
          action: InviteAnswer.decline,
          result: InviteAnswerResult.refused,
          context: gone.context,
          error: const InviteRefusedException(
            'The invite went before its decline was sent',
            statusCode: 409,
            code: InviteRefusedException.inviteNotOutstanding,
          ),
        ),
      ),
    );
  }

  void _onEventStays(
    EventReceivedInviteEventStays event,
    Emitter<EventReceivedInviteState> emit,
  ) {
    if (state.phase != EventReceivedInvitePhase.ended) return;
    _settle(_left(state.invite, state.held), state.held, emit);
  }

  /// What [outcome] leaves of [invite]: nothing, once it is answered.
  static PartyInvite? _left(
    PartyInvite? invite,
    InviteAnswerOutcome? outcome,
  ) => outcome?.result == InviteAnswerResult.done ? null : invite;

  /// Ends an answer with [outcome], leaving [invite] in hand unless it was
  /// cleared while the answer was out, which can retire [outcome] too.
  void _settle(
    PartyInvite? invite,
    InviteAnswerOutcome? outcome,
    Emitter<EventReceivedInviteState> emit,
  ) {
    emit(
      EventReceivedInviteState(
        invite: _clearedMeanwhile ? null : invite,
        outcome: _attendingMeanwhile ? _whileAttending(outcome) : outcome,
      ),
    );
  }

  /// What is left of [outcome] once the viewer attends: not a failure.
  static InviteAnswerOutcome? _whileAttending(InviteAnswerOutcome? outcome) =>
      outcome?.result == InviteAnswerResult.failed ? null : outcome;

  void _onCleared(
    EventReceivedInviteCleared event,
    Emitter<EventReceivedInviteState> emit,
  ) {
    // Read before whatever cleared it.
    _lookup++;
    if (state.phase != EventReceivedInvitePhase.idle) {
      _clearedMeanwhile = true;
      if (event.attending) _attendingMeanwhile = true;
      return;
    }
    emit(
      EventReceivedInviteState(
        outcome: event.attending
            ? _whileAttending(state.outcome)
            : state.outcome,
      ),
    );
  }

  void _onOutcomeDismissed(
    EventReceivedInviteOutcomeDismissed event,
    Emitter<EventReceivedInviteState> emit,
  ) {
    if (state.outcome == null) return;
    emit(EventReceivedInviteState(invite: state.invite));
  }

  @override
  Future<void> close() {
    unawaited(_rereads.close());
    return super.close();
  }
}
