import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:models/src/domain/common/reach.dart';

part 'user_settings.freezed.dart';

/// The caller's settings as one server keeps them, with that server's limits
/// on two of them (#1332).
///
/// These are the settings the app acts on. The server's answer holds others,
/// its theme and language among them, which this app keeps on the device.
///
/// There is no `fromJson`: the remote maps the server's JSON by hand.
@freezed
abstract class UserSettings with _$UserSettings {
  const factory UserSettings({
    /// Whether others in an event chat are told that the user is typing.
    required bool shareTyping,

    /// Whether friends, friends of friends and the extended network see the
    /// user's collection, as far as each entry's reach allows.
    required bool showCollectionToFriends,

    /// Whether anyone may send the user a friend request.
    required bool allowFriendRequests,

    /// Who may invite the user to a household, as the user chose it.
    required Reach allowHouseholdInvitesFrom,

    /// Who may invite the user to an event, as the user chose it.
    required Reach allowEventInvitesFrom,

    /// The server's policy on household invites. It only narrows
    /// [allowHouseholdInvitesFrom]: the stricter of the two applies.
    required Reach householdInviteLimit,

    /// The server's policy on event invites, over [allowEventInvitesFrom].
    required Reach eventInviteLimit,
  }) = _UserSettings;
}

/// The changes to the caller's settings (#1332). A null field is left as it
/// is. The limits are the server's own, so there is none here.
@freezed
abstract class UserSettingsPatch with _$UserSettingsPatch {
  const factory UserSettingsPatch({
    bool? shareTyping,
    bool? showCollectionToFriends,
    bool? allowFriendRequests,
    Reach? allowHouseholdInvitesFrom,
    Reach? allowEventInvitesFrom,
  }) = _UserSettingsPatch;

  const UserSettingsPatch._();

  /// Whether nothing is being changed.
  bool get isEmpty =>
      shareTyping == null &&
      showCollectionToFriends == null &&
      allowFriendRequests == null &&
      allowHouseholdInvitesFrom == null &&
      allowEventInvitesFrom == null;
}
