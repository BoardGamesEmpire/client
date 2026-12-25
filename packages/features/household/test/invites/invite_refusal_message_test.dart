import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:household/household.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

HouseholdInviteRefusedException _refused(
  int status, {
  String? code,
  String? state,
  QuotaRefusal? quota,
}) => HouseholdInviteRefusedException(
  'refused',
  statusCode: status,
  code: code,
  state: state,
  quota: quota,
);

HouseholdInviteRefusedException _notOutstanding(String? state) =>
    _refused(409, code: 'INVITE_NOT_OUTSTANDING', state: state);

void main() {
  final l10n = lookupHouseholdLocalizations(const Locale('en'));

  String message(HouseholdInviteAction action, Object error) =>
      inviteRefusalMessage(l10n, action, error);

  const offline = "Couldn't reach the server. Try again.";
  const unexpected = 'Something went wrong on the server. Try again later.';

  group('inviteRefusalMessage', () {
    test('a transient failure asks to try again', () {
      for (final action in HouseholdInviteAction.values) {
        expect(
          message(action, const HouseholdInviteTransientException('t')),
          offline,
          reason: action.name,
        );
      }
    });

    test('a 401 is unexpected, not unreachable: the server answered', () {
      for (final action in HouseholdInviteAction.values) {
        expect(
          message(
            action,
            const HouseholdInviteTransientException('refused', statusCode: 401),
          ),
          unexpected,
          reason: action.name,
        );
      }
    });

    test('a permanent failure, or any other error, is unexpected', () {
      for (final action in HouseholdInviteAction.values) {
        expect(
          message(action, const HouseholdInvitePermanentException('p')),
          unexpected,
        );
        expect(message(action, StateError('boom')), unexpected);
      }
    });

    test('a 410 is unexpected: no invite route answers one', () {
      for (final action in HouseholdInviteAction.values) {
        expect(message(action, _refused(410)), unexpected, reason: action.name);
      }
    });

    test('a 404 is an invite or household that is gone, on any action but '
        'send', () {
      for (final action in HouseholdInviteAction.values) {
        if (action == HouseholdInviteAction.send) continue;
        expect(
          message(action, _refused(404)),
          'This invite or its household no longer exists.',
        );
      }
    });

    test('a 404 on send is the household, or the person picked', () {
      expect(
        message(HouseholdInviteAction.send, _refused(404)),
        'This household, or the person you picked, no longer exists.',
      );
    });

    test('a 402 on the member cap says the household is full', () {
      for (final limit in [8, null]) {
        expect(
          message(
            HouseholdInviteAction.approve,
            _refused(
              402,
              quota: QuotaRefusal(
                resource: QuotaRefusal.householdMembers,
                scope: QuotaRefusal.scopeHousehold,
                limit: limit,
              ),
            ),
          ),
          'This household has no room for another member.',
          reason: '$limit',
        );
      }
    });

    String invitesRefused(String scope, int limit) => message(
      HouseholdInviteAction.send,
      _refused(
        402,
        quota: QuotaRefusal(
          resource: QuotaRefusal.householdInvites,
          scope: scope,
          limit: limit,
        ),
      ),
    );

    test("a 402 on the sender's invites says it is theirs, and how many "
        '(#1498)', () {
      expect(
        invitesRefused(QuotaRefusal.scopeUser, 20),
        "You can't send more household invites for now: your limit is 20. Try "
        'again later.',
      );
    });

    test("a 402 on the household's invites says it is the household's, and how "
        'many (#1498)', () {
      expect(
        invitesRefused(QuotaRefusal.scopeHousehold, 100),
        "This household can't send more invites for now: its limit is 100. "
        'Try again later.',
      );
    });

    // A limit of 0 is invites turned off, which waiting doesn't change.
    test('any other 402 is a limit, and never another one (#1498)', () {
      for (final quota in const [
        QuotaRefusal(
          resource: QuotaRefusal.householdInvites,
          scope: 'Server',
          limit: 5,
        ),
        QuotaRefusal(
          resource: 'household_invite_count',
          scope: QuotaRefusal.scopeUser,
          limit: 5,
        ),
        QuotaRefusal(
          resource: QuotaRefusal.householdInvites,
          scope: QuotaRefusal.scopeUser,
        ),
        QuotaRefusal(
          resource: QuotaRefusal.householdInvites,
          scope: QuotaRefusal.scopeUser,
          limit: 0,
        ),
        QuotaRefusal(
          resource: QuotaRefusal.householdInvites,
          scope: QuotaRefusal.scopeHousehold,
          limit: 0,
        ),
        QuotaRefusal(),
        null,
      ]) {
        expect(
          message(HouseholdInviteAction.send, _refused(402, quota: quota)),
          'A limit on this server was reached. Try again later, or ask an '
          'admin of the server.',
          reason: '$quota',
        );
      }
    });

    test('send: 400, 403 and 409', () {
      expect(
        message(HouseholdInviteAction.send, _refused(400)),
        'Check the invite: give one email address or pick one person, and '
        'not yourself.',
      );
      expect(
        message(HouseholdInviteAction.send, _refused(403)),
        "This invite can't be sent. You may no longer be allowed to invite "
        "here, or this person doesn't accept invites from you.",
      );
      expect(
        message(HouseholdInviteAction.send, _refused(409)),
        "They're already a member, or already have an open invite.",
      );
    });

    test('withdraw, revoke or approve: 409 is already settled', () {
      for (final action in [
        HouseholdInviteAction.withdraw,
        HouseholdInviteAction.revoke,
        HouseholdInviteAction.approve,
      ]) {
        expect(
          message(action, _refused(409)),
          'This invite was already settled. The list is up to date.',
        );
      }
    });

    test('withdraw, revoke or approve: an expired invite says so (#1246)', () {
      for (final action in [
        HouseholdInviteAction.withdraw,
        HouseholdInviteAction.revoke,
        HouseholdInviteAction.approve,
      ]) {
        expect(
          message(action, _notOutstanding('Expired')),
          'This invite has expired.',
          reason: action.name,
        );
      }
    });

    test('any other state, or none, is already settled, and a send keeps its '
        'own conflict', () {
      for (final action in [
        HouseholdInviteAction.withdraw,
        HouseholdInviteAction.revoke,
        HouseholdInviteAction.approve,
      ]) {
        for (final state in ['Accepted', 'Withdrawn', null]) {
          expect(
            message(action, _notOutstanding(state)),
            'This invite was already settled. The list is up to date.',
            reason: '${action.name} $state',
          );
        }
      }
      expect(
        message(HouseholdInviteAction.send, _notOutstanding('Expired')),
        "They're already a member, or already have an open invite.",
      );
    });

    test('revoke or approve: 403 is a role that changed', () {
      for (final action in [
        HouseholdInviteAction.revoke,
        HouseholdInviteAction.approve,
      ]) {
        expect(
          message(action, _refused(403)),
          "You can't do this any more. Your role in the household may have "
          'changed.',
        );
      }
    });

    test('withdraw: 403 is unexpected, since withdrawing asks no role', () {
      expect(
        message(HouseholdInviteAction.withdraw, _refused(403)),
        unexpected,
      );
    });

    test('any other refused status is unexpected', () {
      expect(
        message(HouseholdInviteAction.withdraw, _refused(400)),
        unexpected,
      );
      expect(message(HouseholdInviteAction.revoke, _refused(400)), unexpected);
    });
  });
}
