import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A server's privacy settings that hide the user's collection from friends
/// (#1332), counting its reads.
class HiddenCollectionSettings implements UserSettingsRemoteDataSource {
  int reads = 0;

  @override
  Future<UserSettings> fetch() async {
    reads++;
    return const UserSettings(
      shareTyping: true,
      showCollectionToFriends: false,
      allowFriendRequests: true,
      allowHouseholdInvitesFrom: Reach.public,
      allowEventInvitesFrom: Reach.public,
      householdInviteLimit: Reach.public,
      eventInviteLimit: Reach.public,
    );
  }

  @override
  Future<UserSettings> update(UserSettingsPatch patch) =>
      throw UnimplementedError('nothing changes a setting here');
}
