import 'dart:async';

import 'package:interfaces/orchestration.dart';
import 'package:interfaces/portability.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:models/dto.dart';
import 'package:network_interface/network_interface.dart';

/// Exports the signed-in user's account and profile as a data-export category
/// (#91).
///
/// ## What it holds
///
/// - `account`: who the user is to this server, from the cached session, as
///   this device last received it.
/// - `details`: the profile the user wrote, read from the server, or `null`.
///   It includes the owner-only fields: dietary restrictions, accessibility
///   needs, reach and whether search finds them.
/// - `detailsStatus`: why `details` is there or not. `included`: the server
///   answered with it. `notCreated`: the server answered that the user has no
///   profile yet, which a brand-new user can meet. `unavailable`: it could
///   not be read, so the file lacks it.
///
/// A field the user has not given is an explicit `null`, and so is a reach
/// this build cannot read, as in the collection's export. Dates are UTC.
///
/// ## What it leaves out
///
/// The session's token and everything else on [AuthResponse] but its user:
/// they are credentials. The ban fields, whether the account is anonymous and
/// whether two-factor is on: they are the account's state on this server, not
/// the user's data. So each field is named here, and neither the session nor
/// its user is ever serialised whole.
///
/// ## The read
///
/// Nothing caches the profile, so every export reads it, and `refresh` adds
/// nothing. The read is given up on after [readWait]. One that fails or is
/// given up on leaves the account alone, with
/// [UserDataExportGap.partlyMissing], so that an export still works offline.
/// Nothing is logged: the profile is the owner's.
///
/// ## The session
///
/// The account is the server's answer when the server has confirmed the
/// session since the app started, however long ago: a confirmed session is
/// not asked about again, so a change made elsewhere since then is not in
/// it. A session restored offline that the server has yet to confirm holds
/// an older account, so the export reports
/// [UserDataExportGap.maybeOutdated], unless the profile is missing too.
///
/// Without a session, or with one that can't be read, the export ends
/// ([readExportSession]). So does one whose profile isn't the session's
/// user's: the session has changed hands, and that profile is never
/// exported.
class ProfileExporter implements UserDataExporter {
  /// [readWait] is how long an export waits for the server's profile.
  const ProfileExporter({this.readWait = defaultReadWait});

  /// How long an export waits for the profile before it goes on without it,
  /// as long as the collection's export waits for a pass.
  static const Duration defaultReadWait = Duration(seconds: 20);

  /// The ARB key of the category's display name, [categoryNameKey].
  static const String nameLabelKey = 'profileExportName';

  /// The ARB key of the category's description, [descriptionKey].
  static const String descriptionLabelKey = 'profileExportDescription';

  /// See [defaultReadWait].
  final Duration readWait;

  @override
  String get key => 'profile';

  @override
  String get categoryNameKey => nameLabelKey;

  @override
  String get descriptionKey => descriptionLabelKey;

  @override
  Future<UserDataExport?> export(
    ActiveServer server, {
    bool refresh = false,
  }) async {
    final container = server.container;
    final user = (await readExportSession(server)).user;
    // Read with the account, before the wait: a session confirmed during it
    // says nothing about the account already taken.
    final accountConfirmed = switch (container
        .get<AuthRepository>()
        .currentAuthState) {
      AuthStateAuthenticated(:final verification) =>
        verification == SessionVerification.verified,
      _ => false,
    };
    final (status, profile) = await _read(container);
    if (profile != null && profile.userId != user.id) {
      throw const ExportNotAuthenticatedException();
    }

    return UserDataExport(
      {
        'account': _account(user),
        'details': profile == null ? null : _details(profile),
        'detailsStatus': status.name,
      },
      gap: switch (status) {
        _DetailsStatus.unavailable => UserDataExportGap.partlyMissing,
        _ when !accountConfirmed => UserDataExportGap.maybeOutdated,
        _ => null,
      },
    );
  }

  /// The user's own profile, or why there is none. Only what the remote says
  /// can go wrong, and the wait's end, are answers: anything else is a bug
  /// and fails the export.
  Future<(_DetailsStatus, UserProfile?)> _read(
    DependencyContainer container,
  ) async {
    // Not `tryGet`: that reads a throwing factory as absent, which would say
    // "unavailable" for a wiring fault.
    if (!container.isRegistered<UserProfileRemoteDataSource>()) {
      return (_DetailsStatus.unavailable, null);
    }
    try {
      final profile = await container
          .get<UserProfileRemoteDataSource>()
          .fetchOwn()
          .timeout(readWait);
      return (_DetailsStatus.included, profile);
    } on UserProfileNotFoundException {
      return (_DetailsStatus.notCreated, null);
    } on UserProfileRemoteException {
      return (_DetailsStatus.unavailable, null);
    } on TimeoutException {
      return (_DetailsStatus.unavailable, null);
    }
  }

  Map<String, Object?> _account(AuthUser user) => {
    'email': user.email,
    'emailVerified': user.emailVerified,
    'username': user.username,
    'firstName': user.firstName,
    'lastName': user.lastName,
    'image': user.image,
    'createdAt': user.createdAt.toUtc().toIso8601String(),
    'updatedAt': user.updatedAt.toUtc().toIso8601String(),
  };

  Map<String, Object?> _details(UserProfile profile) => {
    'username': profile.username,
    'displayName': profile.displayName,
    'avatarUrl': profile.avatarUrl,
    'bio': profile.bio,
    'pronouns': profile.pronouns,
    'location': profile.location,
    'preferredPlayerCount': profile.preferredPlayerCount,
    'willingToTeach': profile.willingToTeach,
    'openToNewPlayers': profile.openToNewPlayers,
    'houseRulesPreference': profile.houseRulesPreference,
    'hostingCapability': profile.hostingCapability,
    'dietaryRestrictions': profile.dietaryRestrictions,
    'accessibilityNeeds': profile.accessibilityNeeds,
    // A reach this build can't read has no wire name.
    'reach': profile.reach == Reach.unknown ? null : profile.reach?.toWire(),
    'isSearchable': profile.isSearchable,
  };
}

/// The file's `detailsStatus`. The names are the file's text, so renaming one
/// changes the format.
enum _DetailsStatus { included, notCreated, unavailable }
