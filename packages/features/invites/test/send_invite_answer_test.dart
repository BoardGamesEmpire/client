import 'package:flutter_test/flutter_test.dart';
import 'package:invites/invites.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import 'support/fake_party_invite_remote.dart';

/// Where an accept's [SentInviteAnswer.joined] comes from.
enum _Joined { server, row, none }

void main() {
  late FakePartyInviteRemote remote;

  setUp(() => remote = FakePartyInviteRemote());

  final invite = eventInvite('i_1');

  /// What accepting [invite] joins, as far as its row says.
  final fromRow = JoinedEvent(
    invite.copyWith(status: HouseholdInviteStatus.accepted),
    'e1',
  );

  /// Unlike [fromRow], so an answer built from the row can't pass for it.
  final fromServer = JoinedEvent(fromRow.invite, 'e_server');

  Future<SentInviteAnswer> send(InviteAnswer answer) => sendInviteAnswer(
    remote: remote,
    invite: invite,
    answer: answer,
    logger: BgeLogger('test'),
  );

  /// Scripts [answer] to end in [failure], or to be done when there is none.
  void script(InviteAnswer answer, InviteRemoteException? failure) {
    switch (answer) {
      case InviteAnswer.accept:
        remote.onAccept = (_) async =>
            failure == null ? fromServer : throw failure;
      case InviteAnswer.decline:
        remote.onDecline = (_) async => failure == null
            ? invite.copyWith(status: HouseholdInviteStatus.declined)
            : throw failure;
    }
  }

  const accept = InviteAnswer.accept;
  const decline = InviteAnswer.decline;
  const done = InviteAnswerResult.done;
  const refusal = InviteAnswerResult.refused;
  const failed = InviteAnswerResult.failed;

  final alreadyAccepted = refused(
    409,
    code: InviteRefusedException.inviteNotOutstanding,
    state: 'Accepted',
  );

  group('sendInviteAnswer', () {
    for (final (name, answer, failure, result, joined, already, outOfDate) in [
      ('2xx', accept, null, done, _Joined.server, false, false),
      (
        '409 already accepted',
        accept,
        alreadyAccepted,
        done,
        _Joined.row,
        true,
        true,
      ),
      ('409 uncoded', accept, refused(409), refusal, _Joined.row, false, true),
      ('404', accept, refused(404), refusal, _Joined.none, false, true),
      ('410', accept, refused(410), refusal, _Joined.none, false, true),
      ('403', accept, refused(403), refusal, _Joined.none, false, false),
      ('no answer', accept, offline(), failed, _Joined.row, false, false),
      (
        'a 500',
        accept,
        const InviteTransientException('down', statusCode: 500),
        failed,
        _Joined.row,
        false,
        false,
      ),
      (
        'a 429',
        accept,
        const InviteTransientException('throttled', statusCode: 429),
        failed,
        _Joined.none,
        false,
        false,
      ),
      (
        'an unreadable 200',
        accept,
        const InvitePermanentException('unreadable', statusCode: 200),
        failed,
        _Joined.row,
        false,
        false,
      ),
      ('2xx', decline, null, done, _Joined.none, false, false),
      (
        '409 already accepted',
        decline,
        alreadyAccepted,
        refusal,
        _Joined.none,
        false,
        true,
      ),
      ('no answer', decline, offline(), failed, _Joined.none, false, false),
    ]) {
      test('${answer.name}, $name: ${result.name}', () async {
        script(answer, failure);

        final sent = await send(answer);

        expect(remote.calls, ['${answer.name}(i_1)']);
        expect(sent.joined, switch (joined) {
          _Joined.server => fromServer,
          _Joined.row => fromRow,
          _Joined.none => null,
        });
        expect(sent.alreadyAccepted, already, reason: 'alreadyAccepted');
        expect(sent.outOfDate, outOfDate, reason: 'outOfDate');
        expect(
          sent.outcome,
          InviteAnswerOutcome(
            action: answer,
            result: result,
            context: invite.context,
            // Only a done accept says what it joined, and only an answer
            // that wasn't done keeps what it failed with.
            accepted: result == done && answer == accept ? sent.joined : null,
            error: result == done ? null : failure,
          ),
        );
      });
    }

    test('declines the invite in its own context', () async {
      script(decline, null);

      await send(decline);

      expect(remote.contexts, [invite.context]);
    });

    test('never throws, whatever the remote does', () async {
      remote.onAccept = (_) => throw StateError('broken');

      final sent = await send(accept);

      expect(sent.outcome.result, failed);
      expect(sent.outcome.error, isStateError);
      expect(sent.joined, isNull);
    });
  });
}
