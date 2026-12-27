import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// What the retry-or-discard screen says of why the server refused a stuck op
/// (#1498). An op with no refusal on record, such as one that ran out of
/// retries, has none.
sealed class StuckSyncReason extends Equatable {
  const StuckSyncReason();

  @override
  List<Object?> get props => const [];
}

/// A limit on the server refused it.
final class StuckByLimit extends StuckSyncReason {
  const StuckByLimit(this.quota);

  final QuotaRefusal quota;

  @override
  List<Object?> get props => [quota];
}

/// The server refused one invitee of an event create, and named them (#590).
final class StuckByInvitee extends StuckSyncReason {
  const StuckByInvitee(this.name);

  /// The name the create form showed them by, or null when none was kept.
  final String? name;

  @override
  List<Object?> get props => [name];

  /// Leaves out [name]: a printed object can reach a log or a crash report.
  @override
  String toString() => 'StuckByInvitee()';
}

/// The server refused an event create with a 403 or a 404 that names no one:
/// who was [invited], or the household, when it was [inHousehold], may be
/// why.
final class StuckEventRefused extends StuckSyncReason {
  const StuckEventRefused({required this.invited, required this.inHousehold});

  final bool invited;
  final bool inHousehold;

  @override
  List<Object?> get props => [invited, inHousehold];
}

/// Any other refusal.
final class StuckRefused extends StuckSyncReason {
  const StuckRefused();
}
