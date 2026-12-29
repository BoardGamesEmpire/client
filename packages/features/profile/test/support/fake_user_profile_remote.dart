import 'dart:async';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A [UserProfileRemoteDataSource] whose answers a test completes by hand.
class FakeUserProfileRemote implements UserProfileRemoteDataSource {
  final List<Completer<UserProfile>> fetches = [];
  final List<Completer<UserProfile>> updates = [];
  final List<ProfilePatch> updateCalls = [];

  /// Each read of another person's profile, by the id it asked for, and the
  /// answer the test completes by hand.
  final List<String> fetchedIds = [];
  final List<Completer<ViewedProfile>> fetchesById = [];

  @override
  Future<UserProfile> fetchOwn() {
    final completer = Completer<UserProfile>();
    fetches.add(completer);
    return completer.future;
  }

  @override
  Future<UserProfile> updateOwn(ProfilePatch patch) {
    updateCalls.add(patch);
    final completer = Completer<UserProfile>();
    updates.add(completer);
    return completer.future;
  }

  @override
  Future<ViewedProfile> fetchById(String userId) {
    fetchedIds.add(userId);
    final completer = Completer<ViewedProfile>();
    fetchesById.add(completer);
    return completer.future;
  }
}

/// Another person's profile as the server shows it to a viewer: the
/// owner-only fields are left out.
UserProfile otherProfileFixture({
  String userId = 'user-2',
  String username = 'grace',
  String? displayName = 'Grace Hopper',
  String? avatarUrl,
  String? bio,
  String? pronouns,
  String? location,
  int? preferredPlayerCount,
  String? houseRulesPreference,
  bool willingToTeach = false,
  bool openToNewPlayers = false,
  bool hostingCapability = false,
}) => UserProfile(
  userId: userId,
  username: username,
  displayName: displayName,
  avatarUrl: avatarUrl,
  bio: bio,
  pronouns: pronouns,
  location: location,
  preferredPlayerCount: preferredPlayerCount,
  houseRulesPreference: houseRulesPreference,
  willingToTeach: willingToTeach,
  openToNewPlayers: openToNewPlayers,
  hostingCapability: hostingCapability,
);

/// The caller's own profile, as the server would send it to its owner.
UserProfile profileFixture({
  String? displayName = 'Ada',
  String? bio,
  String? pronouns,
  String? location,
  int? preferredPlayerCount,
  String? houseRulesPreference,
  String? dietaryRestrictions,
  String? accessibilityNeeds,
  bool willingToTeach = false,
  bool openToNewPlayers = false,
  bool hostingCapability = false,
  Reach? reach = Reach.friends,
  bool? isSearchable = true,
}) => UserProfile(
  userId: 'user-1',
  username: 'ada',
  displayName: displayName,
  bio: bio,
  pronouns: pronouns,
  location: location,
  preferredPlayerCount: preferredPlayerCount,
  houseRulesPreference: houseRulesPreference,
  dietaryRestrictions: dietaryRestrictions,
  accessibilityNeeds: accessibilityNeeds,
  willingToTeach: willingToTeach,
  openToNewPlayers: openToNewPlayers,
  hostingCapability: hostingCapability,
  reach: reach,
  isSearchable: isSearchable,
);
