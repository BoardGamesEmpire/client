import 'package:flutter/widgets.dart';
import 'package:models/domain.dart';

/// One section under the profile on a person's page (#1477), named by an
/// [id] so that the page's sections can be told apart and put in an order.
///
/// Each is a widget of the feature that owns its data, which this one does
/// not depend on, and reads for itself (#540). [build] is given the person,
/// with whatever names the page has for them by then.
@immutable
final class ProfileSection {
  const ProfileSection({
    required this.id,
    required this.build,
    this.closesWithProfile = true,
  });

  /// Unique on its page: it is part of the section's key.
  final String id;

  final Widget Function(BuildContext context, UserProfileSeed person) build;

  /// Whether the section is left off a profile that is closed to the viewer
  /// (#1507). What is under a user is closed with it; adding them as a friend
  /// is not. The server also decides what of it each viewer may see, so it is
  /// made afresh, to read again, as `UserProfileScreen.accessChanged` is told.
  final bool closesWithProfile;
}
