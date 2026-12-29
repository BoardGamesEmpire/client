import 'package:equatable/equatable.dart';
import 'package:models/src/domain/user/user_profile.dart';

/// What the server answers for another person's profile (#1507): the profile,
/// or only who it belongs to when it is closed to the viewer.
sealed class ViewedProfile extends Equatable {
  const ViewedProfile();
}

/// A profile the viewer may read.
final class OpenProfile extends ViewedProfile {
  const OpenProfile(this.profile);

  final UserProfile profile;

  @override
  List<Object?> get props => [profile];
}

/// A profile its owner's reach closes to the viewer: the server says whose it
/// is and nothing more.
final class ClosedProfile extends ViewedProfile {
  const ClosedProfile({required this.userId, required this.username});

  final String userId;
  final String username;

  @override
  List<Object?> get props => [userId, username];
}
