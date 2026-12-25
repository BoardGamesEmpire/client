import 'dart:async';

import 'package:events/events.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:invites/invites.dart'
    show
        InviteAnswer,
        InviteAnswerOutcome,
        InviteAnswerResult,
        inviteAnswerOutcomeMessage,
        lookupInvitesLocalizations;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_event_invite_server.dart';

/// The lookup every read of an event the viewer doesn't attend asks for: one
/// page of event invites, as long as the server gives.
const _lookup = 'fetchInbox(event, 1, 100)';

/// Lets every pending microtask and zero-delay timer run.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// An open invite to the event [eventId], sent by the host.
PartyInvite _to(String eventId, {String id = 'i_1'}) =>
    eventInviteRow(id, inviterId: 'u_host').copyWith(
      context: EventInviteContext(
        eventId: eventId,
        eventTitle: 'Game night',
        role: EventRole.participant,
      ),
    );

final PartyInvite _invite = _to(inviteEventId);

/// What the server answers an accept of [_invite] with.
final InviteAcceptance _joined = JoinedEvent(
  _invite.copyWith(status: HouseholdInviteStatus.accepted),
  inviteEventId,
);

InviteAnswerOutcome _outcome(
  InviteAnswer action,
  InviteAnswerResult result, {
  InviteAcceptance? accepted,
  Object? error,
}) => InviteAnswerOutcome(
  action: action,
  result: result,
  context: _invite.context,
  accepted: accepted,
  error: error,
);

final InviteAnswerOutcome _attending = _outcome(
  InviteAnswer.accept,
  InviteAnswerResult.done,
  accepted: _joined,
);

final InviteAnswerOutcome _declined = _outcome(
  InviteAnswer.decline,
  InviteAnswerResult.done,
);

final _accept = EventReceivedInviteAnswerRequested(
  InviteAnswer.accept,
  _invite,
);
final _decline = EventReceivedInviteAnswerRequested(
  InviteAnswer.decline,
  _invite,
);
const _look = EventReceivedInviteLookupRequested(inviteEventId);

/// The viewer's own invite to an event (#1229): finding it, and what each
/// answer to it leaves.
void main() {
  late FakeEventInviteServer server;

  /// How often the bloc asked for the event to be read again.
  late int rereads;

  /// How often what an accept joined was asked onto the device.
  late int accepted;

  /// How often the bloc said that an answer had ended.
  late int answered;

  setUp(() {
    server = FakeEventInviteServer();
    rereads = 0;
    accepted = 0;
    answered = 0;
  });

  /// The server's inbox holds [rows].
  void inbox(List<PartyInvite> rows) =>
      server.onFetchInbox = (_, page, limit) async =>
          invitePageOf(rows, page: page, limit: limit);

  EventReceivedInviteBloc build({Future<bool> Function()? confirmSession}) {
    final bloc = EventReceivedInviteBloc(
      invites: server,
      confirmSession: confirmSession,
      onAccepted: () async => accepted++,
      onAnswered: () => answered++,
    );
    final asked = bloc.rereads.listen((_) => rereads++);
    addTearDown(() async {
      await asked.cancel();
      await bloc.close();
    });
    return bloc;
  }

  /// A bloc that has found [_invite].
  Future<EventReceivedInviteBloc> found({
    Future<bool> Function()? confirmSession,
  }) async {
    inbox([_invite]);
    final bloc = build(confirmSession: confirmSession)..add(_look);
    await _settle();
    expect(bloc.state, EventReceivedInviteState(invite: _invite));
    return bloc;
  }

  group('the lookup', () {
    test("finds the event's invite among others", () async {
      inbox([_to('e2', id: 'i_2'), _invite]);
      final bloc = build()..add(_look);
      await _settle();

      expect(server.calls, [_lookup]);
      expect(bloc.state, EventReceivedInviteState(invite: _invite));
    });

    test('a page with none for the event takes the invite away', () async {
      final bloc = await found();
      inbox([_to('e2', id: 'i_2')]);
      bloc.add(_look);
      await _settle();

      expect(bloc.state, const EventReceivedInviteState());
    });

    test('one that fails leaves the state as it was', () async {
      final bloc = await found();
      server.onFetchInbox = (_, _, _) async => throw inviteOffline();
      bloc.add(_look);
      await _settle();

      expect(server.lookups, hasLength(2));
      expect(bloc.state, EventReceivedInviteState(invite: _invite));
    });

    test('of two that overlap, the last asked for wins', () async {
      final first = Completer<PaginatedResult<PartyInvite>>();
      final second = Completer<PaginatedResult<PartyInvite>>();
      final answers = [first, second];
      server.onFetchInbox = (_, _, _) => answers.removeAt(0).future;
      final bloc = build()
        ..add(_look)
        ..add(_look);
      await _settle();
      expect(server.lookups, hasLength(2));

      second.complete(invitePageOf(const []));
      await _settle();
      first.complete(invitePageOf([_invite]));
      await _settle();

      expect(bloc.state, const EventReceivedInviteState());
    });

    test('one asked for while an answer is out is not sent', () async {
      final bloc = await found();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      bloc.add(_accept);
      await _settle();
      bloc.add(_look);
      await _settle();
      expect(server.lookups, hasLength(1));

      answer.complete(_joined);
      await _settle();
      expect(bloc.state, EventReceivedInviteState(outcome: _attending));
    });

    test('one asked for while an answer is held is not sent', () async {
      final bloc = await found();
      server.onDecline = (_) async => _invite;
      bloc.add(_decline);
      await _settle();
      expect(bloc.state.phase, EventReceivedInvitePhase.ended);
      bloc.add(_look);
      await _settle();

      expect(server.lookups, hasLength(1));
    });

    test('one from before an answer changes nothing when it lands', () async {
      final bloc = await found();
      final late = Completer<PaginatedResult<PartyInvite>>();
      server
        ..onFetchInbox = ((_, _, _) => late.future)
        ..onAccept = (_) async => _joined;
      bloc.add(_look);
      await _settle();
      bloc.add(_accept);
      await _settle();
      expect(bloc.state, EventReceivedInviteState(outcome: _attending));

      late.complete(invitePageOf([_invite]));
      await _settle();

      expect(bloc.state, EventReceivedInviteState(outcome: _attending));
    });
  });

  group('an accept', () {
    test('that is done takes the invite, brings the event in and asks for a '
        're-read', () async {
      final bloc = await found();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      bloc.add(_accept);
      await _settle();

      expect(server.writes, ['accept(i_1)']);
      expect(
        bloc.state,
        EventReceivedInviteState(
          invite: _invite,
          answering: InviteAnswer.accept,
          phase: EventReceivedInvitePhase.sending,
        ),
      );
      expect(accepted, 0);

      answer.complete(_joined);
      await _settle();

      expect(bloc.state, EventReceivedInviteState(outcome: _attending));
      expect(accepted, 1);
      expect(rereads, 1);
    });

    test('that may have gone through keeps the invite, brings the event in '
        'and asks for a re-read', () async {
      final bloc = await found();
      final error = inviteOffline();
      server.onAccept = (_) async => throw error;
      bloc.add(_accept);
      await _settle();

      expect(
        bloc.state,
        EventReceivedInviteState(
          invite: _invite,
          outcome: _outcome(
            InviteAnswer.accept,
            InviteAnswerResult.failed,
            error: error,
          ),
        ),
      );
      expect(accepted, 1);
      expect(rereads, 1);
    });

    test('refused as gone holds the refusal for the screen, and keeps the '
        'invite for the lookup to take away', () async {
      final bloc = await found();
      final error = inviteRefused(410);
      server.onAccept = (_) async => throw error;
      bloc.add(_accept);
      await _settle();

      final refused = _outcome(
        InviteAnswer.accept,
        InviteAnswerResult.refused,
        error: error,
      );
      expect(
        bloc.state,
        EventReceivedInviteState(
          invite: _invite,
          answering: InviteAnswer.accept,
          phase: EventReceivedInvitePhase.ended,
          held: refused,
        ),
      );
      expect(accepted, 0);
      // The screen reads the event again for what is held.
      expect(rereads, 0);

      bloc.add(const EventReceivedInviteEventStays());
      await _settle();
      expect(
        bloc.state,
        EventReceivedInviteState(invite: _invite, outcome: refused),
      );

      inbox(const []);
      bloc.add(_look);
      await _settle();
      expect(bloc.state, EventReceivedInviteState(outcome: refused));
    });

    test('refused 403 asks for nothing more', () async {
      final bloc = await found();
      server.onAccept = (_) async => throw inviteRefused(403);
      bloc.add(_accept);
      await _settle();

      expect(bloc.state.invite, _invite);
      expect(bloc.state.outcome?.result, InviteAnswerResult.refused);
      expect(accepted, 0);
      expect(rereads, 0);
    });

    test('still brings the event in where the bloc closed meanwhile', () async {
      final bloc = await found();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      bloc.add(_accept);
      await _settle();

      await bloc.close();
      answer.complete(_joined);
      await _settle();

      expect(accepted, 1);
      expect(answered, 1);
      expect(rereads, 0);
    });
  });

  group('a decline', () {
    test('that is done is held for the screen', () async {
      final bloc = await found();
      server.onDecline = (_) async => _invite;
      bloc.add(_decline);
      await _settle();

      expect(server.writes, ['decline(i_1)']);
      expect(server.contexts, [_invite.context]);
      expect(
        bloc.state,
        EventReceivedInviteState(
          invite: _invite,
          answering: InviteAnswer.decline,
          phase: EventReceivedInvitePhase.ended,
          held: _declined,
        ),
      );
      expect(rereads, 0);
      expect(accepted, 0);

      bloc.add(const EventReceivedInviteEventStays());
      await _settle();
      expect(bloc.state, EventReceivedInviteState(outcome: _declined));
    });

    test('refused as out of date is held for the screen too', () async {
      final bloc = await found();
      server.onDecline = (_) async => throw inviteRefused(
        409,
        code: InviteRefusedException.inviteNotOutstanding,
        state: 'Accepted',
      );
      bloc.add(_decline);
      await _settle();

      expect(bloc.state.invite, _invite);
      expect(bloc.state.phase, EventReceivedInvitePhase.ended);
      expect(bloc.state.held?.result, InviteAnswerResult.refused);
      expect(bloc.state.outcome, isNull);
      expect(rereads, 0);
      expect(accepted, 0);
    });

    test('that failed asks for nothing more', () async {
      final bloc = await found();
      server.onDecline = (_) async => throw inviteOffline();
      bloc.add(_decline);
      await _settle();

      expect(bloc.state.invite, _invite);
      expect(bloc.state.phase, EventReceivedInvitePhase.idle);
      expect(bloc.state.outcome?.result, InviteAnswerResult.failed);
      expect(rereads, 0);
    });

    test('that nothing holds is not said to stay', () async {
      final bloc = await found();
      bloc.add(const EventReceivedInviteEventStays());
      await _settle();

      expect(bloc.state, EventReceivedInviteState(invite: _invite));
    });
  });

  test('each answer that was sent is told once it ends, however it went, and '
      'none that was not', () async {
    for (final (request, error) in [
      (_accept, null),
      (_decline, null),
      (_accept, inviteRefused(410)),
      (_decline, inviteRefused(403)),
      (_accept, inviteOffline()),
      (_decline, inviteOffline()),
    ]) {
      final reason = '${request.answer} $error';
      answered = 0;
      final go = Completer<void>();
      server
        ..onAccept = ((_) => go.future.then((_) => _joined))
        ..onDecline = (_) => go.future.then((_) => _invite);
      final bloc = await found();
      bloc.add(request);
      await _settle();
      expect(answered, 0, reason: reason);

      error == null ? go.complete() : go.completeError(error);
      await _settle();
      expect(answered, 1, reason: reason);
    }

    answered = 0;
    final notMine = await found(confirmSession: () async => false);
    notMine.add(_accept);
    final went = await found();
    went
      ..add(const EventReceivedInviteCleared())
      ..add(_decline);
    await _settle();
    expect(answered, 0);
  });

  group('which answers are sent', () {
    test('one at a time', () async {
      final bloc = await found();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      bloc
        ..add(_accept)
        ..add(_accept)
        ..add(_decline);
      await _settle();

      expect(server.writes, ['accept(i_1)']);
      answer.complete(_joined);
      await _settle();
      expect(server.writes, ['accept(i_1)']);
    });

    test('none for an invite that is not in hand', () async {
      final bloc = await found();
      bloc.add(
        EventReceivedInviteAnswerRequested(
          InviteAnswer.accept,
          _to(inviteEventId, id: 'i_2'),
        ),
      );
      await _settle();

      expect(server.writes, isEmpty);
      expect(bloc.state, EventReceivedInviteState(invite: _invite));
    });

    test('a decline of one that went meanwhile is not sent, and ends as '
        'already settled', () async {
      final l10n = lookupInvitesLocalizations(const Locale('en'));
      // Gone, and gone with another in its place.
      for (final (inHand, change) in [
        (null, const EventReceivedInviteCleared(attending: true)),
        (_to(inviteEventId, id: 'i_2'), _look),
      ]) {
        final bloc = await found();
        inbox([?inHand]);
        bloc.add(change);
        await _settle();
        expect(bloc.state, EventReceivedInviteState(invite: inHand));

        bloc.add(_decline);
        await _settle();

        expect(server.writes, isEmpty);
        expect(rereads, 0);
        expect(bloc.state.invite, inHand);
        expect(bloc.state.phase, EventReceivedInvitePhase.idle);
        final outcome = bloc.state.outcome!;
        expect(outcome.action, InviteAnswer.decline);
        expect(outcome.result, InviteAnswerResult.refused);
        expect(
          inviteAnswerOutcomeMessage(l10n, outcome, inList: false),
          'This invite was already settled.',
        );
      }
    });

    test('none where the session is no longer the viewer, and nothing is '
        'read again', () async {
      final answers = <InviteAnswer>[InviteAnswer.accept, InviteAnswer.decline];
      for (final answer in answers) {
        final bloc = await found(confirmSession: () async => false);
        bloc.add(EventReceivedInviteAnswerRequested(answer, _invite));
        await _settle();

        expect(server.writes, isEmpty, reason: answer.name);
        expect(
          bloc.state,
          EventReceivedInviteState(
            invite: _invite,
            outcome: _outcome(answer, InviteAnswerResult.failed),
          ),
          reason: answer.name,
        );
        expect(accepted, 0, reason: answer.name);
        expect(rereads, 0, reason: answer.name);
      }
    });

    test('no accept where the event stops taking it while the session is '
        'checked, though a decline is', () async {
      for (final answer in InviteAnswer.values) {
        final check = Completer<bool>();
        var takes = true;
        final bloc = await found(confirmSession: () => check.future);
        server.calls.clear();
        server.onDecline = (_) async => throw inviteOffline();
        bloc.add(
          EventReceivedInviteAnswerRequested(
            answer,
            _invite,
            stillTakesAccept: () => takes,
          ),
        );
        await _settle();

        takes = false;
        check.complete(true);
        await _settle();

        if (answer == InviteAnswer.decline) {
          expect(server.writes, ['decline(i_1)']);
          continue;
        }
        expect(server.writes, isEmpty);
        expect(
          bloc.state,
          EventReceivedInviteState(
            invite: _invite,
            outcome: _outcome(answer, InviteAnswerResult.refused),
          ),
        );
        expect(accepted, 0);
        expect(answered, 0);
        expect(rereads, 0);
      }
    });

    test('a new one clears the last outcome', () async {
      final bloc = await found();
      server.onDecline = (_) async => throw inviteOffline();
      bloc.add(_decline);
      await _settle();
      expect(bloc.state.outcome, isNotNull);

      final answer = Completer<PartyInvite>();
      server.onDecline = (_) => answer.future;
      bloc.add(_decline);
      await _settle();
      expect(bloc.state.outcome, isNull);
      answer.complete(_invite);
      await _settle();
    });
  });

  group('cleared', () {
    test('takes the invite, keeps the outcome, and nothing is sent for the '
        'invite after', () async {
      final bloc = await found();
      server.onDecline = (_) async => throw inviteOffline();
      bloc.add(_decline);
      await _settle();
      final outcome = bloc.state.outcome;
      expect(outcome, isNotNull);

      bloc
        ..add(const EventReceivedInviteCleared())
        ..add(_accept);
      await _settle();

      expect(server.writes, ['decline(i_1)']);
      expect(bloc.state, EventReceivedInviteState(outcome: outcome));
    });

    test('because the viewer attends, drops an answer that failed, and no '
        'other outcome', () async {
      final failed = inviteOffline();
      final refused = inviteRefused(403);
      for (final (request, error, stays) in [
        // There is nothing left to try.
        (_accept, failed, false),
        (_decline, failed, false),
        (_accept, refused, true),
        (_decline, refused, true),
      ]) {
        final bloc = await found();
        server
          ..onAccept = ((_) async => throw error)
          ..onDecline = ((_) async => throw error);
        bloc.add(request);
        await _settle();
        final outcome = bloc.state.outcome;
        expect(outcome, isNotNull);

        bloc.add(const EventReceivedInviteCleared(attending: true));
        await _settle();

        expect(
          bloc.state,
          EventReceivedInviteState(outcome: stays ? outcome : null),
          reason: '${request.answer} $error',
        );
      }
    });

    test('because the viewer attends, keeps an accept that is done', () async {
      final bloc = await found();
      server.onAccept = (_) async => _joined;
      bloc.add(_accept);
      await _settle();
      bloc.add(const EventReceivedInviteCleared(attending: true));
      await _settle();

      expect(bloc.state, EventReceivedInviteState(outcome: _attending));
    });

    test('because the event is gone, keeps an accept that failed', () async {
      final bloc = await found();
      server.onAccept = (_) async => throw inviteOffline();
      bloc.add(_accept);
      await _settle();
      final outcome = bloc.state.outcome;
      bloc.add(const EventReceivedInviteCleared());
      await _settle();

      expect(outcome, isNotNull);
      expect(bloc.state, EventReceivedInviteState(outcome: outcome));
    });

    test('while an accept is out, one that then fails shows no failure where '
        'the viewer attends', () async {
      for (final attending in [true, false]) {
        final bloc = await found();
        final answer = Completer<InviteAcceptance>();
        server.onAccept = (_) => answer.future;
        bloc.add(_accept);
        await _settle();
        bloc.add(EventReceivedInviteCleared(attending: attending));
        await _settle();
        answer.completeError(inviteOffline());
        await _settle();

        expect(bloc.state.phase, EventReceivedInvitePhase.idle);
        expect(bloc.state.invite, isNull);
        expect(
          bloc.state.outcome,
          attending ? isNull : isNotNull,
          reason: 'attending $attending',
        );
      }
    });

    test('drops a lookup that is out', () async {
      final late = Completer<PaginatedResult<PartyInvite>>();
      server.onFetchInbox = (_, _, _) => late.future;
      final bloc = build()..add(_look);
      await _settle();
      bloc.add(const EventReceivedInviteCleared());
      await _settle();
      late.complete(invitePageOf([_invite]));
      await _settle();

      expect(bloc.state, const EventReceivedInviteState());
    });

    test('while an answer is out waits for its end', () async {
      final bloc = await found();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      bloc.add(_accept);
      await _settle();
      bloc.add(const EventReceivedInviteCleared());
      await _settle();
      expect(bloc.state.invite, _invite);
      expect(bloc.state.phase, EventReceivedInvitePhase.sending);

      final error = inviteRefused(409);
      answer.completeError(error);
      await _settle();
      bloc.add(const EventReceivedInviteEventStays());
      await _settle();

      expect(
        bloc.state,
        EventReceivedInviteState(
          outcome: _outcome(
            InviteAnswer.accept,
            InviteAnswerResult.refused,
            error: error,
          ),
        ),
      );
    });

    test('says nothing about the next invite', () async {
      final bloc = await found();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      bloc.add(_accept);
      await _settle();
      bloc.add(const EventReceivedInviteCleared());
      answer.completeError(inviteRefused(403));
      await _settle();
      expect(bloc.state.invite, isNull);

      // Taken off the event and invited again, whose answer is refused too.
      bloc.add(_look);
      await _settle();
      server.onAccept = (_) async => throw inviteRefused(403);
      bloc.add(_accept);
      await _settle();
      expect(bloc.state.invite, _invite);
    });
  });

  test('a dismissed outcome goes, and the invite stays', () async {
    final bloc = await found();
    server.onAccept = (_) async => throw inviteRefused(403);
    bloc.add(_accept);
    await _settle();
    expect(bloc.state.outcome, isNotNull);

    bloc.add(const EventReceivedInviteOutcomeDismissed());
    await _settle();
    expect(bloc.state, EventReceivedInviteState(invite: _invite));
  });
}
