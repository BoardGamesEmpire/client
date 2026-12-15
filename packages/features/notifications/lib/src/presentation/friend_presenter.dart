import 'package:flutter/material.dart';
import 'package:notifications/l10n/notifications_localizations.dart';
import 'package:notifications/src/presentation/notification_presentation.dart';
import 'package:notifications/src/presentation/notification_target.dart';
import 'package:notifications/src/presentation/payload_fields.dart';

// The friend notifications (#1214). Every payload carries `friendshipId`.
// Each function returns null when a field its wording needs, or
// `friendshipId`, is missing or isn't a string, and `presentNotification`
// then falls back to the server's text and target, or the plain row (#1159).
// The row never uses `friendshipId`: requiring it is deliberate, as the
// household rows require `householdId`, so a payload without it is read as
// one the app doesn't understand. Names go in as the server sent them.

/// `FriendRequestReceived`, sent to the addressee: opens Friends on its
/// Incoming tab.
NotificationPresentation? presentFriendRequestReceived(
  NotificationsLocalizations l10n,
  Map<String, Object?> payload,
) {
  final requesterName = nonBlankString(payload, 'requesterName');
  if (nonBlankString(payload, 'friendshipId') == null ||
      requesterName == null) {
    return null;
  }
  return NotificationPresentation(
    icon: Icons.person_add_alt_outlined,
    title: l10n.notificationFriendRequestReceivedTitle(requesterName),
    target: const FriendsTarget(FriendsTargetTab.incoming),
  );
}

/// `FriendRequestAccepted`, sent to the requester: opens the profile of the
/// person who accepted, `addresseeId` (#540), or Friends on its Friends tab
/// where the payload doesn't say who that is.
NotificationPresentation? presentFriendRequestAccepted(
  NotificationsLocalizations l10n,
  Map<String, Object?> payload,
) {
  final addresseeName = nonBlankString(payload, 'addresseeName');
  final addresseeId = nonBlankString(payload, 'addresseeId');
  if (nonBlankString(payload, 'friendshipId') == null ||
      addresseeName == null) {
    return null;
  }
  return NotificationPresentation(
    icon: Icons.people_outline,
    title: l10n.notificationFriendRequestAcceptedTitle(addresseeName),
    target: addresseeId == null
        ? const FriendsTarget(FriendsTargetTab.friends)
        : UserTarget(addresseeId),
  );
}
