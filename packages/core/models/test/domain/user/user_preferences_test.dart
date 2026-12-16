import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  group('UserPreferences', () {
    test('applies default values', () {
      final json = {'id': 'pref123', 'userId': 'user123'};

      final preferences = UserPreferences.fromJson(json);

      expect(preferences.theme, 'system');
      expect(preferences.showOnlineStatus, isTrue);
      expect(preferences.defaultReviewVisibility, Reach.private);
      expect(preferences.favoriteCategories, isEmpty);
    });

    test('reads a default review reach by its backend name (#544)', () {
      final preferences = UserPreferences.fromJson({
        'id': 'pref123',
        'userId': 'user123',
        'defaultReviewVisibility': 'FriendsOfFriends',
      });

      expect(preferences.defaultReviewVisibility, Reach.friendsOfFriends);
      expect(
        preferences.toJson()['defaultReviewVisibility'],
        'FriendsOfFriends',
      );
    });

    test('handles notification preferences', () {
      const preferences = UserPreferences(
        id: 'pref123',
        userId: 'user123',
        emailNotifications: {'friendRequests': true, 'gameInvites': false},
      );

      final json = preferences.toJson();

      expect(
        (json['emailNotifications'] as Map<String, dynamic>)['friendRequests'],
        isTrue,
      );
      expect(
        (json['emailNotifications'] as Map<String, dynamic>)['gameInvites'],
        isFalse,
      );
    });
  });
}
