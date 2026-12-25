import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invites/invites.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

import 'support/fake_party_invite_remote.dart';

void main() {
  final l10n = lookupInvitesLocalizations(const Locale('en'));

  String message(InviteAnswerOutcome outcome) =>
      inviteAnswerOutcomeMessage(l10n, outcome);

  InviteAnswerOutcome accepted(PartyInvite invite) => InviteAnswerOutcome(
    action: InviteAnswer.accept,
    result: InviteAnswerResult.done,
    context: invite.context,
    accepted: acceptanceOf(invite),
  );

  group('inviteAnswerOutcomeMessage', () {
    test('names the household joined', () {
      expect(
        message(accepted(householdInvite('i_1'))),
        'You joined Sunday Crew.',
      );
    });

    test('names the event attended', () {
      expect(
        message(accepted(eventInvite('i_1'))),
        "You're attending Game night.",
      );
    });

    test('says a decline was done', () {
      expect(
        message(
          InviteAnswerOutcome(
            action: InviteAnswer.decline,
            result: InviteAnswerResult.done,
            context: eventInvite('i_1').context,
          ),
        ),
        'Invite declined.',
      );
    });

    test('words what went wrong as inviteAnswerMessage does', () {
      final context = eventInvite('i_1').context;

      for (final (result, error) in [
        (InviteAnswerResult.refused, refused(404)),
        (InviteAnswerResult.failed, offline()),
      ]) {
        expect(
          message(
            InviteAnswerOutcome(
              action: InviteAnswer.accept,
              result: result,
              context: context,
              error: error,
            ),
          ),
          inviteAnswerMessage(
            l10n,
            InviteAnswer.accept,
            error,
            context: context,
          ),
          reason: result.name,
        );
      }
    });
  });

  test('inviteAnswerOutcomeTone follows how the answer ended', () {
    expect(InviteAnswerResult.values.map(inviteAnswerOutcomeTone), [
      BgeBannerTone.success,
      BgeBannerTone.warning,
      BgeBannerTone.error,
    ]);
  });
}
