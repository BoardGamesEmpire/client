import 'package:meta/meta.dart';
import 'package:models/src/domain/user/person_name.dart';

/// What the row that opened a person's profile already knows of them (#540).
///
/// A household row, an attendee row and a friend row each carry a username,
/// a display name and an avatar. The profile page shows them while the
/// server's answer is on its way, and in place of it when the read fails or
/// the server has no profile to answer with. A profile the server says is
/// closed to the caller shows none of them (#1507).
///
/// It travels as go_router's `extra` and is never serialized or stored: a
/// restored page, a link or a notification carries no seed, and the page
/// shows a generic name instead.
@immutable
final class UserProfileSeed {
  const UserProfileSeed({
    required this.userId,
    this.username,
    this.displayName,
    this.avatarUrl,
  });

  final String userId;
  final String? username;
  final String? displayName;
  final String? avatarUrl;

  /// What to call the person, or null when the opener knew neither name.
  String? get name => personName(displayName: displayName, username: username);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserProfileSeed &&
          other.userId == userId &&
          other.username == username &&
          other.displayName == displayName &&
          other.avatarUrl == avatarUrl;

  @override
  int get hashCode => Object.hash(userId, username, displayName, avatarUrl);
}
