import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Where the read of another person's profile stands (#540).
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
/// owner-only fields are null.
final class UserProfileShown extends UserProfileState {
  const UserProfileShown(this.profile);

  final UserProfile profile;

  @override
  List<Object?> get props => [profile];
}

/// The server has no profile the viewer may read: the person is hidden from
/// them, or does not exist, and the server does not say which. An answer,
/// not a failure.
final class UserProfileHidden extends UserProfileState {
  const UserProfileHidden();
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
