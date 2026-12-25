import 'package:household/l10n/household_localizations.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Something a person does with a household's invite, for wording its
/// failure. Accepting and declining one sent to you are the invite inbox's,
/// in `package:invites` (#511).
enum HouseholdInviteAction { send, withdraw, revoke, approve }

/// What to tell the person when [action] failed with [error] (#455).
///
/// Worded from the status, a 402's quota, and a 409's code and `state`: an
/// invite that is no longer outstanding says whether it expired (#1246).
/// Where one status still has several causes the message names each of
/// them. The body's own `message` is never shown: the server translates it,
/// and it may not be in the app's language.
String inviteRefusalMessage(
  HouseholdLocalizations l10n,
  HouseholdInviteAction action,
  Object error,
) => switch (error) {
  // The server answered and refused the session (#484), so "couldn't reach
  // the server" would be false.
  HouseholdInviteTransientException(statusCode: 401) =>
    l10n.inviteErrorUnexpected,
  HouseholdInviteTransientException() => l10n.inviteErrorOffline,
  HouseholdInviteRefusedException(
    :final statusCode,
    :final code,
    :final state,
    :final quota,
  ) =>
    _refusal(l10n, action, statusCode!, code, state, quota),
  _ => l10n.inviteErrorUnexpected,
};

String _refusal(
  HouseholdLocalizations l10n,
  HouseholdInviteAction action,
  int status,
  String? code,
  String? state,
  QuotaRefusal? quota,
) {
  const settles = {
    HouseholdInviteAction.withdraw,
    HouseholdInviteAction.revoke,
    HouseholdInviteAction.approve,
  };
  // Withdraw is left out: the server lets an inviter withdraw whatever
  // their role, so its 403 is never a role that changed. It goes only to
  // the invitee, or to a caller not signed in as themself, and no list
  // offers a withdraw to either.
  const manages = {HouseholdInviteAction.revoke, HouseholdInviteAction.approve};

  return switch (status) {
    // A send names no invite: its 404 is the household, or the person
    // picked from search no longer having an account.
    404 when action == HouseholdInviteAction.send => l10n.inviteSendErrorGone,
    404 => l10n.inviteErrorGone,
    402 => _quota(l10n, quota),
    400 when action == HouseholdInviteAction.send =>
      l10n.inviteSendErrorInvalid,
    403 when action == HouseholdInviteAction.send =>
      l10n.inviteSendErrorRefused,
    409 when action == HouseholdInviteAction.send =>
      l10n.inviteSendErrorConflict,
    409 when settles.contains(action) =>
      code == HouseholdInviteRefusedException.inviteNotOutstanding &&
              state == 'Expired'
          ? l10n.inviteErrorExpired
          : l10n.inviteErrorAlreadySettled,
    403 when manages.contains(action) => l10n.inviteErrorRoleChanged,
    _ => l10n.inviteErrorUnexpected,
  };
}

/// A 402 names which limit it hit. The server keeps the member cap per
/// household, and the invite count per sender (`User`) and per household. A
/// limit the client cannot place, one added later or one the refusal does not
/// describe, is worded as a limit and no more: never as another one (#1498).
/// So is one of 0: invites turned off, not used up.
String _quota(HouseholdLocalizations l10n, QuotaRefusal? quota) =>
    switch (quota) {
      QuotaRefusal(resource: QuotaRefusal.householdMembers, scope: _?) =>
        l10n.inviteErrorHouseholdFull,
      QuotaRefusal(
        resource: QuotaRefusal.householdInvites,
        scope: QuotaRefusal.scopeUser,
        :final limit?,
      )
          when limit > 0 =>
        l10n.inviteErrorLimitYou(limit),
      QuotaRefusal(
        resource: QuotaRefusal.householdInvites,
        scope: QuotaRefusal.scopeHousehold,
        :final limit?,
      )
          when limit > 0 =>
        l10n.inviteErrorLimitHousehold(limit),
      _ => l10n.inviteErrorLimitOther,
    };
