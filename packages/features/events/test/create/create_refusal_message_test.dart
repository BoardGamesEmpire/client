import 'dart:ui';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/create/create_refusal_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

const _other =
    "The server didn't accept it as it stands. Check the details and try "
    'again.';
const _limit =
    'A limit on this server was reached. Try again later, or ask an admin of '
    'the server.';

void main() {
  final l10n = lookupEventsLocalizations(const Locale('en'));

  String message({
    int? status = 403,
    String? inviteeName,
    QuotaRefusal? quota,
    bool invited = false,
    bool inHousehold = false,
  }) => createRefusalMessage(
    l10n,
    status: status,
    inviteeName: inviteeName,
    quota: quota,
    invited: invited,
    inHousehold: inHousehold,
  );

  QuotaRefusal invites({String? scope, int? limit}) => QuotaRefusal(
    resource: QuotaRefusal.eventInvites,
    scope: scope,
    limit: limit,
  );

  group('createRefusalMessage', () {
    test('the event invite limit is named only with whose it is and how '
        'many', () {
      expect(
        message(
          status: 402,
          quota: invites(scope: QuotaRefusal.scopeUser, limit: 1200),
        ),
        "You can't send that many event invites for now: your limit is 1,200. "
        'Remove some people, or try again later.',
      );
      for (final quota in [
        invites(scope: QuotaRefusal.scopeHousehold, limit: 5),
        invites(scope: QuotaRefusal.scopeUser),
        // A limit of 0 is invites turned off, which taking people off or
        // waiting doesn't change.
        invites(scope: QuotaRefusal.scopeUser, limit: 0),
        invites(limit: 5),
        const QuotaRefusal(),
      ]) {
        expect(
          message(status: 402, quota: quota, invited: true),
          _limit,
          reason: '$quota',
        );
      }
    });

    test('a limit comes before anyone or anywhere else', () {
      expect(
        message(
          status: 402,
          quota: const QuotaRefusal(),
          inviteeName: 'Ana B',
          invited: true,
          inHousehold: true,
        ),
        _limit,
      );
    });

    test('a blank invitee name names no one', () {
      for (final name in ['', '  ']) {
        expect(
          message(status: 404, inviteeName: name),
          _other,
          reason: '"$name"',
        );
      }
    });

    test('who is invited, then the household, are blamed only for a 403 or a '
        '404', () {
      for (final status in [403, 404]) {
        expect(
          message(status: status, invited: true, inHousehold: true),
          startsWith('Someone you invited'),
        );
        expect(
          message(status: status, inHousehold: true),
          startsWith('You may no longer be allowed'),
        );
        expect(message(status: status), _other);
      }
      for (final status in [400, 409, null]) {
        expect(
          message(status: status, invited: true, inHousehold: true),
          _other,
          reason: '$status',
        );
      }
    });
  });
}
