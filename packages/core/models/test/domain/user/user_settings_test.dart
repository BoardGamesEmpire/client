import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('UserSettingsPatch', () {
    test('is empty only where it changes nothing', () {
      expect(const UserSettingsPatch().isEmpty, isTrue);

      for (final patch in const [
        UserSettingsPatch(shareTyping: false),
        UserSettingsPatch(showCollectionToFriends: false),
        UserSettingsPatch(allowFriendRequests: false),
        UserSettingsPatch(allowHouseholdInvitesFrom: Reach.friends),
        UserSettingsPatch(allowEventInvitesFrom: Reach.private),
      ]) {
        expect(patch.isEmpty, isFalse, reason: '$patch');
      }
    });
  });
}
