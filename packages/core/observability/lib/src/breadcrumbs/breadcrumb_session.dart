import 'package:meta/meta.dart';

/// The server and user a record was logged under (#1517). Compared by value.
///
/// Kept in memory beside a breadcrumb, so that a report carries only its own
/// session's trail. It is never part of a report, on disk or on the wire.
@immutable
final class BreadcrumbSession {
  const BreadcrumbSession({required this.serverId, this.userId});

  /// The server's own id, never the client's key for it.
  final String serverId;

  /// The id [serverId] gave the signed-in user, or null while nobody is
  /// signed in. Two servers can give two people the same one, so it says
  /// nothing without [serverId].
  final String? userId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BreadcrumbSession &&
          other.serverId == serverId &&
          other.userId == userId;

  @override
  int get hashCode => Object.hash(serverId, userId);
}
