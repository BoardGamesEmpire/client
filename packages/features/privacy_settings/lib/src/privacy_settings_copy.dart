import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_settings/l10n/privacy_settings_localizations.dart';
import 'package:ui/ui.dart';

/// The rungs an invite setting offers. The server's invite gate admits nobody
/// at the extended network, so it takes that rung for neither.
const List<Reach> inviteReaches = [
  Reach.private,
  Reach.friends,
  Reach.friendsOfFriends,
  Reach.public,
];

/// [reach]'s name and the line under it on an invite setting, or null for a
/// rung it has none of.
///
/// A rung past the server's [limit] says so in place of its own line: that the
/// server doesn't allow it, or, for the rung [stored], which keeps its place
/// as the choice, that the limit is what applies.
ReachWords? inviteReachWords(
  PrivacySettingsLocalizations l10n,
  Reach reach, {
  required Reach stored,
  required Reach limit,
}) {
  final words = _words(l10n, reach);
  if (words == null || !reach.reachesFurtherThan(limit)) return words;
  final most = _words(l10n, limit)?.label;
  return (
    label: words.label,
    detail: reach == stored && most != null
        ? l10n.privacySettingsLimitApplies(most)
        : l10n.privacySettingsNotAllowed,
  );
}

ReachWords? _words(PrivacySettingsLocalizations l10n, Reach reach) =>
    switch (reach) {
      Reach.public => (
        label: l10n.privacySettingsEveryone,
        detail: l10n.privacySettingsEveryoneDetail,
      ),
      Reach.friendsOfFriends => (
        label: l10n.privacySettingsFriendsOfFriends,
        detail: l10n.privacySettingsFriendsOfFriendsDetail,
      ),
      Reach.friends => (
        label: l10n.privacySettingsFriends,
        detail: l10n.privacySettingsFriendsDetail,
      ),
      Reach.private => (
        label: l10n.privacySettingsNoOne,
        detail: l10n.privacySettingsNoOneDetail,
      ),
      Reach.extendedNetwork || Reach.unknown => null,
    };

/// Why the settings couldn't be read, by the failure's status, never by any
/// text the server sent.
String readFailureWords(
  PrivacySettingsLocalizations l10n,
  UserSettingsRemoteException failure,
) => _reason(l10n, failure, refused: l10n.privacySettingsNotPermittedRead);

/// What a failed save says. Without an answer that says what happened, the
/// server may have saved it all the same, and the words don't claim otherwise.
String saveFailureWords(
  PrivacySettingsLocalizations l10n,
  UserSettingsRemoteException failure,
) {
  final reason = _reason(
    l10n,
    failure,
    refused: l10n.privacySettingsNotPermitted,
  );
  final turnedDown = switch (failure.statusCode) {
    final status? => status >= 400 && status < 500,
    null => false,
  };
  return turnedDown
      ? l10n.privacySettingsNotSaved(reason)
      : l10n.privacySettingsMaybeNotSaved(reason);
}

String _reason(
  PrivacySettingsLocalizations l10n,
  UserSettingsRemoteException failure, {
  required String refused,
}) => switch (failure.statusCode) {
  null => l10n.privacySettingsUnreachable,
  // Only the API's own refusal: a proxy's 403 says nothing about the user.
  403 when failure is UserSettingsPermanentException => refused,
  429 => l10n.privacySettingsTooMany,
  _ => l10n.privacySettingsFailed,
};
