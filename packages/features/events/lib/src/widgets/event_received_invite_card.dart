import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/screens/event_detail_screen.dart';
import 'package:events/src/widgets/event_detail_sections.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/material.dart';
import 'package:invites/invites.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The viewer's own open invite to an event, at the top of its Details
/// (#1229): the role offered, who invited them, when it runs out and their
/// message, over Accept and Decline.
///
/// Both are direct writes, so they wait for a connection and say why once,
/// under the pair. While an answer is out its own button keeps its focus and
/// ignores presses, the other is disabled in place, and the card shows a
/// spinner. How the answer ended is the screen's to say, in its outcome
/// banner.
class EventReceivedInviteCard extends StatelessWidget {
  const EventReceivedInviteCard({
    required this.invite,
    required this.answering,
    required this.enabled,
    required this.offersAccept,
    required this.onAccept,
    required this.onDecline,
    super.key,
  });

  final PartyInvite invite;

  /// The answer on its way, or null where none is.
  final InviteAnswer? answering;

  /// Whether an answer may be pressed, an answer that is out and the
  /// connection apart.
  final bool enabled;

  /// Whether the invite can be accepted: not where the event is off, though
  /// the server would still take the accept.
  final bool offersAccept;

  final VoidCallback onAccept;

  /// Asks before it declines.
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final invitesL10n = InvitesLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final quiet = eventDetailQuiet(theme);
    final offline = BgeConnectivityScope.offlineOf(context);
    final role = switch (invite.context) {
      EventInviteContext(:final role?) => eventRoleLabel(l10n, role),
      _ => null,
    };
    final expiry = inviteExpiryLine(
      invitesL10n,
      status: invite.status,
      expiresAt: invite.expiresAt,
    );
    final message = invite.message;

    return BgeOutlinedRow(
      child: Padding(
        padding: EdgeInsets.all(tokens.spaceMd),
        child: EventDetailSection(
          title: l10n.eventsReceivedInviteTitle,
          children: [
            Row(
              children: [
                Expanded(
                  child: EventDetailEntry(
                    children: [
                      if (role != null)
                        Text(role, style: theme.textTheme.bodyLarge),
                      Text(
                        l10n.eventsInviteFrom(invite.inviter.label),
                        style: quiet,
                      ),
                      if (expiry != null) Text(expiry, style: quiet),
                      if (message != null) ...[
                        const BgeGap.xs(),
                        Text(
                          message,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (answering != null) ...[
                  const BgeGap.md(axis: Axis.horizontal),
                  const InviteBusyIndicator(),
                ],
              ],
            ),
            Wrap(
              spacing: tokens.spaceSm,
              runSpacing: tokens.spaceSm,
              children: [
                if (offersAccept)
                  _action(
                    context,
                    InviteAnswer.accept,
                    label: invitesL10n.inviteInboxAccept,
                    offline: offline,
                  ),
                _action(
                  context,
                  InviteAnswer.decline,
                  label: invitesL10n.inviteInboxDecline,
                  offline: offline,
                ),
              ],
            ),
            if (offline) ...[const BgeGap.xs(), const BgeOnlineOnlyNote()],
          ],
        ),
      ),
    );
  }

  /// [answer]'s button. Keyed by its answer: Accept can go while Decline
  /// stays, and the button that took its place would take its focus too
  /// (#741).
  Widget _action(
    BuildContext context,
    InviteAnswer answer, {
    required String label,
    required bool offline,
  }) {
    // Its own press is out. Offline it is disabled all the same: no press
    // made it so.
    final inert = answering == answer && !offline;
    final available = enabled && answering == null && !offline;
    final style = inert
        ? BgeInertButton.heldStyle(context, muted: false)
        : null;
    final (key, press) = switch (answer) {
      InviteAnswer.accept => (
        EventDetailScreen.receivedInviteAcceptKey,
        onAccept,
      ),
      InviteAnswer.decline => (
        EventDetailScreen.receivedInviteDeclineKey,
        onDecline,
      ),
    };

    return BgeOnlineOnly(
      key: ValueKey<InviteAnswer>(answer),
      enabled: available || inert,
      showNote: false,
      child: BgeInertButton(
        inert: inert,
        label: label,
        onPressed: available || inert ? press : null,
        builder: (context, focusNode, onPressed) => switch (answer) {
          InviteAnswer.accept => FilledButton(
            key: key,
            focusNode: focusNode,
            style: style,
            onPressed: onPressed,
            child: Text(label),
          ),
          InviteAnswer.decline => TextButton(
            key: key,
            focusNode: focusNode,
            style: style,
            onPressed: onPressed,
            child: Text(label),
          ),
        },
      ),
    );
  }
}
