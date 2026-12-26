import 'package:equatable/equatable.dart';

/// The limit that refused a request, as a 402 names it (#1498).
///
/// The values are the server's, kept as strings: a limit added there still
/// reaches a screen as a limit, to be worded generally. Each field is null
/// when the refusal does not name it readably.
final class QuotaRefusal extends Equatable {
  const QuotaRefusal({this.resource, this.scope, this.limit});

  /// The body's `code` for every refusal by a limit.
  static const code = 'QUOTA_EXCEEDED';

  /// The [resource] of a household's cap on its members.
  static const householdMembers = 'household_member_count';

  /// The [resource] of the daily cap on household invites.
  static const householdInvites = 'household_invite_daily_count';

  /// The [resource] of the daily cap on event invites.
  static const eventInvites = 'event_invite_daily_count';

  /// The [scope] of a limit on the person who asked.
  static const scopeUser = 'User';

  /// The [scope] of a limit on a household.
  static const scopeHousehold = 'Household';

  /// The limited resource.
  final String? resource;

  /// Whose limit it is.
  final String? scope;

  /// How many the limit allows.
  final int? limit;

  @override
  List<Object?> get props => [resource, scope, limit];
}
