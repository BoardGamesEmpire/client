import 'dart:async';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// One call a [FakeUserSettingsRemote] was asked for, and the answer the test
/// completes by hand.
class FakeSettingsCall<A> {
  FakeSettingsCall(this.argument);

  final A argument;
  final Completer<UserSettings> answer = Completer<UserSettings>();
}

/// A [UserSettingsRemoteDataSource] whose answers a test completes by hand.
class FakeUserSettingsRemote implements UserSettingsRemoteDataSource {
  final List<FakeSettingsCall<void>> reads = [];
  final List<FakeSettingsCall<UserSettingsPatch>> writes = [];

  @override
  Future<UserSettings> fetch() {
    final call = FakeSettingsCall<void>(null);
    reads.add(call);
    return call.answer.future;
  }

  @override
  Future<UserSettings> update(UserSettingsPatch patch) {
    final call = FakeSettingsCall<UserSettingsPatch>(patch);
    writes.add(call);
    return call.answer.future;
  }
}

/// Settings as a new user has them, on a server that limits nothing.
UserSettings settingsFixture({
  bool shareTyping = true,
  bool showCollectionToFriends = true,
  bool allowFriendRequests = true,
  Reach allowHouseholdInvitesFrom = Reach.public,
  Reach allowEventInvitesFrom = Reach.public,
  Reach householdInviteLimit = Reach.public,
  Reach eventInviteLimit = Reach.public,
}) => UserSettings(
  shareTyping: shareTyping,
  showCollectionToFriends: showCollectionToFriends,
  allowFriendRequests: allowFriendRequests,
  allowHouseholdInvitesFrom: allowHouseholdInvitesFrom,
  allowEventInvitesFrom: allowEventInvitesFrom,
  householdInviteLimit: householdInviteLimit,
  eventInviteLimit: eventInviteLimit,
);
