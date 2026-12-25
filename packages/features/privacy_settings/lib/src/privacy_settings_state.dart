import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// One setting of the Privacy page, each saved on its own.
enum PrivacySetting {
  shareTyping,
  showCollectionToFriends,
  allowFriendRequests,
  householdInvites,
  eventInvites,
}

/// What a session knows of its user's privacy settings on a server (#1332).
final class PrivacySettingsState extends Equatable {
  const PrivacySettingsState({
    this.settings,
    this.reading = false,
    this.readFailure,
    this.saving = const {},
    this.failures = const {},
  });

  /// The settings as the server last answered them, or null until one read
  /// has succeeded. A change being saved isn't in them: see [shown].
  final UserSettings? settings;

  /// Whether a read is out.
  final bool reading;

  /// How the last read failed, or null. [settings] stay as they were.
  final UserSettingsRemoteException? readFailure;

  /// The changes being saved, each under its setting.
  final Map<PrivacySetting, UserSettingsPatch> saving;

  /// The saves that failed, each until its setting is changed again.
  final Map<PrivacySetting, UserSettingsRemoteException> failures;

  /// The settings to show: [settings], with each change being saved already
  /// made. A failed save is dropped from [saving], which puts the old value
  /// back.
  UserSettings? get shown {
    var shown = settings;
    if (shown == null) return null;
    for (final patch in saving.values) {
      shown = shown!.copyWith(
        shareTyping: patch.shareTyping ?? shown.shareTyping,
        showCollectionToFriends:
            patch.showCollectionToFriends ?? shown.showCollectionToFriends,
        allowFriendRequests:
            patch.allowFriendRequests ?? shown.allowFriendRequests,
        allowHouseholdInvitesFrom:
            patch.allowHouseholdInvitesFrom ?? shown.allowHouseholdInvitesFrom,
        allowEventInvitesFrom:
            patch.allowEventInvitesFrom ?? shown.allowEventInvitesFrom,
      );
    }
    return shown;
  }

  PrivacySettingsState copyWith({
    UserSettings? settings,
    bool? reading,
    UserSettingsRemoteException? Function()? readFailure,
    Map<PrivacySetting, UserSettingsPatch>? saving,
    Map<PrivacySetting, UserSettingsRemoteException>? failures,
  }) => PrivacySettingsState(
    settings: settings ?? this.settings,
    reading: reading ?? this.reading,
    readFailure: readFailure == null ? this.readFailure : readFailure(),
    saving: saving ?? this.saving,
    failures: failures ?? this.failures,
  );

  @override
  List<Object?> get props => [settings, reading, readFailure, saving, failures];
}
