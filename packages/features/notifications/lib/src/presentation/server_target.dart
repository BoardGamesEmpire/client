import 'package:models/domain.dart';
import 'package:notifications/src/presentation/notification_target.dart';

/// What the app opens for the target the server sent (#1159), or null when
/// it opens nothing.
///
/// A date opens the event's lineup on that date, and a nomination its
/// nominations, on the date too when there is one. An invite to a household
/// or to an event opens the invite inbox, which lists both (#511, #1133).
/// One that names both an event and a household, or neither, opens nothing.
/// A household's invites open on the Open filter, which includes those
/// awaiting approval.
///
/// A friend request opens Friends on its Incoming tab, without the request
/// itself, even when it has since been withdrawn: the list shows what is
/// current (#1214). A user opens that user's profile (#540). A plugin's
/// permissions open the plugin's page for the household they are for, or for
/// the user (#1230).
NotificationTarget? notificationTargetFor(ServerNotificationTarget target) =>
    switch (target) {
      ServerGameTarget(:final gameId) => GameTarget(gameId),
      ServerEventTarget(
        :final eventId,
        :final occurrenceId,
        nominationId: != null,
      ) =>
        EventTarget(
          eventId,
          tab: EventTarget.nominationsTab,
          date: occurrenceId,
        ),
      ServerEventTarget(:final eventId, :final occurrenceId?) => EventTarget(
        eventId,
        tab: EventTarget.lineupTab,
        date: occurrenceId,
      ),
      ServerEventTarget(:final eventId) => EventTarget(eventId),
      ServerHouseholdTarget(:final householdId) => HouseholdTarget(householdId),
      ServerHouseholdInvitesTarget(:final householdId) =>
        HouseholdInvitesTarget(householdId, awaitingApproval: false),
      ServerReceivedInviteTarget(
        eventId: null,
        householdId: != null,
      ) =>
        const InviteInboxTarget(),
      ServerReceivedInviteTarget(
        eventId: != null,
        householdId: null,
      ) =>
        const InviteInboxTarget(),
      ServerReceivedInviteTarget() => null,
      ServerPluginConsentTarget(:final pluginSlug, :final householdId) =>
        PluginConsentTarget(pluginSlug, householdId: householdId),
      ServerDataGatewayTarget(:final gatewayId) => DataGatewayTarget(gatewayId),
      ServerFriendRequestTarget() => const FriendsTarget(
        FriendsTargetTab.incoming,
      ),
      ServerUserTarget(:final userId) => UserTarget(userId),
    };
