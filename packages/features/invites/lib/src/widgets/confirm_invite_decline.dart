import 'package:flutter/material.dart';
import 'package:invites/l10n/invites_localizations.dart';
import 'package:ui/ui.dart';

/// Asks before an invite is declined: it cannot be taken back, and joining
/// later takes a new invite. False when dismissed. [confirmKey] is the
/// Decline button's, for the screen that asks.
Future<bool> confirmInviteDecline(
  BuildContext context, {
  Key? confirmKey,
}) async {
  final l10n = InvitesLocalizations.of(context);
  final title = l10n.inviteInboxDeclineConfirmTitle;
  final confirmed = await showBgeDialog<bool>(
    context,
    semanticLabel: title,
    builder: (dialogContext) => AlertDialog(
      semanticLabel: title,
      title: Text(title),
      content: Text(l10n.inviteInboxDeclineConfirmBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.inviteCancel),
        ),
        TextButton(
          key: confirmKey,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(dialogContext).colorScheme.error,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.inviteInboxDecline),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
