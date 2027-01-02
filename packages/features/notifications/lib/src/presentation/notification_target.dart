import 'package:equatable/equatable.dart';

/// What a notification opens when the user taps it (#475).
///
/// The feature says where in the app's own terms; app_shell turns a target
/// into a location, so this package names no route. Switch over it
/// exhaustively: more kinds of notification bring more targets.
sealed class NotificationTarget extends Equatable {
  const NotificationTarget();

  @override
  List<Object?> get props => const [];
}

/// The invites sent to the user, where they accept or decline them.
final class InviteInboxTarget extends NotificationTarget {
  const InviteInboxTarget();
}

/// A game's own page.
final class GameTarget extends NotificationTarget {
  const GameTarget(this.gameId);

  final String gameId;

  @override
  List<Object?> get props => [gameId];
}

/// A household's own page.
final class HouseholdTarget extends NotificationTarget {
  const HouseholdTarget(this.householdId);

  final String householdId;

  @override
  List<Object?> get props => [householdId];
}

/// A household's invites, on the invites awaiting approval when
/// [awaitingApproval] is true.
final class HouseholdInvitesTarget extends NotificationTarget {
  const HouseholdInvitesTarget(
    this.householdId, {
    required this.awaitingApproval,
  });

  final String householdId;
  final bool awaitingApproval;

  @override
  List<Object?> get props => [householdId, awaitingApproval];
}

/// Where a declined household invite is listed, which depends on the
/// user's role there: the household's invites for its owners and admins,
/// and the invites the user sent for anyone else. The notification doesn't
/// say who sent the invite, so app_shell decides.
final class DeclinedInviteTarget extends NotificationTarget {
  const DeclinedInviteTarget(this.householdId);

  final String householdId;

  @override
  List<Object?> get props => [householdId];
}

/// The page of the plugin [pluginSlug] for the household [householdId], or for
/// the user where it is null, where its permissions are answered (#1230).
final class PluginConsentTarget extends NotificationTarget {
  const PluginConsentTarget(this.pluginSlug, {this.householdId});

  final String pluginSlug;
  final String? householdId;

  @override
  List<Object?> get props => [pluginSlug, householdId];
}

/// A DataGateway's own page, where a server admin sees why it stopped and
/// what it can still do. Only server admins get its notifications.
final class DataGatewayTarget extends NotificationTarget {
  const DataGatewayTarget(this.gatewayId);

  final String gatewayId;

  @override
  List<Object?> get props => [gatewayId];
}

/// An event's own page, on the tab [tab] names and the date [date] names,
/// where either is given (#504, #475). Both are the values the event's
/// location takes, so a notification about one date opens the lineup on that
/// date: `tab` is [lineupTab] or [nominationsTab], and `date` is the id of
/// one of the event's dates. Null leaves it out, and no tab is Details.
final class EventTarget extends NotificationTarget {
  const EventTarget(this.eventId, {this.tab, this.date});

  /// The [tab] of the nominations, under the event's Games (#504, #475).
  static const nominationsTab = 'nominations';

  /// The [tab] of the lineup, under the event's Games (#504, #475).
  static const lineupTab = 'lineup';

  final String eventId;
  final String? tab;
  final String? date;

  @override
  List<Object?> get props => [eventId, tab, date];
}

/// One of an event's dates, on its own page, where people check in to it
/// (#1302).
final class EventDateTarget extends NotificationTarget {
  const EventDateTarget(this.eventId, this.occurrenceId);

  final String eventId;

  /// The id of one of the event's dates.
  final String occurrenceId;

  @override
  List<Object?> get props => [eventId, occurrenceId];
}

/// The user's friends and friend requests (#1214), on the tab [tab] names.
final class FriendsTarget extends NotificationTarget {
  const FriendsTarget(this.tab);

  final FriendsTargetTab tab;

  @override
  List<Object?> get props => [tab];
}

/// A user's profile (#540): another user's, or the user's own where
/// [userId] is theirs, which app_shell tells apart.
final class UserTarget extends NotificationTarget {
  const UserTarget(this.userId);

  final String userId;

  @override
  List<Object?> get props => [userId];
}

/// The tabs of Friends a notification opens.
enum FriendsTargetTab { friends, incoming }
