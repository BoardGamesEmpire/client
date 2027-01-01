import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:ui/ui.dart';

/// Asks before a link is shared to a game that not everyone can see
/// (#1577), and answers whether to go on. Cancel, Escape and a tap outside
/// answer false.
///
/// For the person who created the game: its link opens nothing for someone
/// the game's reach leaves out, and only its creator can know they meant to
/// send it to such a person. Nobody else is asked.
///
/// [actionLabel] is the label of what was pressed, Share link or Copy link,
/// so the action that goes on reads as the one it repeats. [actionKey] goes
/// on that action.
///
/// The answer completes as the action's press closes the dialog. A caller
/// that copies the link on the web does it straight from the answer, with
/// nothing awaited in between: a browser may refuse a copy that isn't part
/// of a press.
Future<bool> confirmShareGame(
  BuildContext context, {
  required String actionLabel,
  Key? actionKey,
}) async {
  final l10n = GameCatalogLocalizations.of(context);
  final title = l10n.catalogShareNotPublicTitle;
  final goOn = await showBgeDialog<bool>(
    context,
    semanticLabel: title,
    builder: (dialogContext) => BgeAlertDialog(
      title: title,
      content: Text(l10n.catalogShareNotPublicBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.catalogShareCancel),
        ),
        TextButton(
          key: actionKey,
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  return goOn ?? false;
}
