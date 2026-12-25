import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What a home page row says in place of its games when they couldn't be
/// read: the message and its retry, side by side where both fit. A [Wrap] so
/// that the retry drops below the message rather than overflowing, as at 200%
/// text on a narrow window.
///
/// The retry is the same button throughout, so that it keeps focus (#607).
/// While [retrying] it is inert, reads as not available, and its label says
/// so. It is no live region itself: a region of its own beside it says the
/// retry, on a node that is new each time, as `BgeErrorState`'s does (#854).
///
/// The message is a live region, because it takes the place of the spinner,
/// which said it was loading. It is announced when the row first fails and
/// again when a retry fails, but not when a retry starts, when it is already
/// there. That is a node keyed on [retrying] and live only when [retrying] is
/// false, so a fresh live node appears on the way back and none on the way in.
class ShelfFailed extends StatelessWidget {
  const ShelfFailed({
    required this.message,
    required this.retrying,
    required this.onRetry,
    required this.messageKey,
    required this.retryKey,
    super.key,
  });

  /// What couldn't be done.
  final String message;

  /// Whether a read the user asked for is running.
  final bool retrying;

  final VoidCallback onRetry;

  /// Key on the message's text.
  final Key messageKey;

  /// Key on the retry button.
  final Key retryKey;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: BgeTokens.of(context).spaceSm,
      children: [
        KeyedSubtree(
          key: ValueKey(retrying),
          child: Semantics(
            container: true,
            liveRegion: !retrying,
            child: Text(
              message,
              key: messageKey,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ),
        Stack(
          children: [
            BgeInertButton(
              inert: retrying,
              label: retrying ? l10n.catalogRetrying : l10n.catalogRetry,
              onPressed: onRetry,
              builder: (context, focusNode, onPressed) => TextButton(
                key: retryKey,
                focusNode: focusNode,
                style: retrying
                    ? BgeInertButton.heldStyle(context, muted: false)
                    : null,
                onPressed: onPressed,
                child: Text(
                  retrying ? l10n.catalogRetrying : l10n.catalogRetry,
                ),
              ),
            ),
            // Positioned, so it takes no room.
            PositionedDirectional(
              start: 0,
              top: 0,
              child: LiveErrorRegion(
                message: retrying ? l10n.catalogRetrying : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
