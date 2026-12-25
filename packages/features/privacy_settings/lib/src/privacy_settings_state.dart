import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// What a request fails with when the session couldn't be confirmed to be
/// the same user's (#432). Nothing was sent.
const privacySessionNotConfirmed = UserSettingsTransientException(
  'The session could not be confirmed',
);

/// Whether the server turned down the request [failure] answers, by a 4xx, so
/// that it changed nothing.
bool refusedByServer(UserSettingsRemoteException failure) =>
    switch (failure.statusCode) {
      final status? => status >= 400 && status < 500,
      null => false,
    };

/// Whether a save that failed as [failure] may have been made all the same:
/// nothing that came back says what happened. A refusal changed nothing, and a
/// session that couldn't be confirmed sent nothing.
bool saveMayBeDone(UserSettingsRemoteException failure) =>
    !identical(failure, privacySessionNotConfirmed) &&
    !refusedByServer(failure);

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

  /// What the user last chose for each setting being saved: what is on its
  /// way, or what is sent once that is answered.
  final Map<PrivacySetting, UserSettingsPatch> saving;

  /// The saves that failed, each until its setting is changed again, or, unless
  /// the server refused it, until a read begun after it succeeds.
  final Map<PrivacySetting, UserSettingsRemoteException> failures;

  /// The settings to show: [settings], with each change being saved already
  /// made. A failed save is dropped from [saving], which puts back what the
  /// server last answered.
  UserSettings? get shown {
    var shown = settings;
    if (shown == null) return null;
    for (final patch in saving.values) {
      shown = withChange(shown!, patch);
    }
    return shown;
  }

  /// [settings] with [patch] made.
  static UserSettings withChange(
    UserSettings settings,
    UserSettingsPatch patch,
  ) => settings.copyWith(
    shareTyping: patch.shareTyping ?? settings.shareTyping,
    showCollectionToFriends:
        patch.showCollectionToFriends ?? settings.showCollectionToFriends,
    allowFriendRequests:
        patch.allowFriendRequests ?? settings.allowFriendRequests,
    allowHouseholdInvitesFrom:
        patch.allowHouseholdInvitesFrom ?? settings.allowHouseholdInvitesFrom,
    allowEventInvitesFrom:
        patch.allowEventInvitesFrom ?? settings.allowEventInvitesFrom,
  );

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
