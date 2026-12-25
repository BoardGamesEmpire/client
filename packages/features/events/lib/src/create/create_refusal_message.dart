import 'package:events/l10n/events_localizations.dart';
import 'package:models/domain.dart';

/// Why the server refused to create an event, in the words the create form
/// shows: a limit ([quota], #1498), when one refused it; else the invitee it
/// names; else, for a 403 or a 404, who's invited, the likeliest cause, when
/// the create [invited] anyone, or the household, when it was in one; else no
/// cause.
///
/// [status] is the refusal's HTTP status, or null for one with none. Any
/// other status says nothing of who may do what, so it blames nobody.
/// [inviteeName] is the named invitee as the form shows them, or null or
/// blank when none is named.
String createRefusalMessage(
  EventsLocalizations l10n, {
  required int? status,
  required String? inviteeName,
  required QuotaRefusal? quota,
  required bool invited,
  required bool inHousehold,
}) {
  if (quota != null) {
    return switch (quota) {
      QuotaRefusal(
        resource: QuotaRefusal.eventInvites,
        scope: QuotaRefusal.scopeUser,
        :final limit?,
      )
          // A limit of 0 is invites turned off, not used up.
          when limit > 0 =>
        l10n.eventCreateRefusedInviteLimit(limit),
      _ => l10n.eventCreateRefusedLimit,
    };
  }
  if (inviteeName != null && inviteeName.trim().isNotEmpty) {
    return l10n.eventCreateRefusedInvitee(inviteeName);
  }
  if (status == 403 || status == 404) {
    if (invited) return l10n.eventCreateRefused;
    if (inHousehold) return l10n.eventCreateRefusedHousehold;
  }
  return l10n.eventCreateRefusedOther;
}
