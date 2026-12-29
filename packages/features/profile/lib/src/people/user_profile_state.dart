import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Where the read of a person's profile stands (#540).
sealed class UserProfileState extends Equatable {
  const UserProfileState();

  @override
  List<Object?> get props => [];
}

/// The read is under way.
final class UserProfileLoading extends UserProfileState {
  const UserProfileLoading();
}

/// The server answered with the profile, as a viewer may read it: the
/// owner-only fields are null, unless it is the viewer's own.
final class UserProfileShown extends UserProfileState {
  const UserProfileShown(
    this.profile, {
    this.outdated = false,
    this.refreshing = false,
  });

  final UserProfile profile;

  /// Whether the last read to finish failed, so that [profile] is what an
  /// earlier one gave (#1477).
  final bool outdated;

  /// Whether a read the user asked for is running. One the page started by
  /// itself is not said.
  final bool refreshing;

  @override
  List<Object?> get props => [profile, outdated, refreshing];
}

/// The profile is closed to the viewer (#1507): the server says whose it is
/// and nothing more. An answer, not a failure.
final class UserProfileClosed extends UserProfileState {
  const UserProfileClosed(this.username);

  final String username;

  @override
  List<Object?> get props => [username];
}

/// The server has no profile to answer with: the user is banned or unknown,
/// has no profile yet, or blocks the viewer while the profile isn't open to
/// them, and it does not say which. For the viewer's own, it has none yet, as
/// for a brand-new account. An answer, not a failure.
final class UserProfileUnavailable extends UserProfileState {
  const UserProfileUnavailable();
}

/// The profile could not be read.
final class UserProfileFailed extends UserProfileState {
  const UserProfileFailed({required this.refused});

  /// Whether the server refused the viewer (a 403), which a retry will not
  /// change, as against an answer that may come right later: the server was
  /// unreachable, or answered with an error.
  final bool refused;

  @override
  List<Object?> get props => [refused];
}
