import 'package:flutter/material.dart';
import 'package:ui/src/buttons/bge_inert_button.dart';
import 'package:ui/src/buttons/bge_progress_row.dart';
import 'package:ui/src/buttons/bge_submit_button.dart';
import 'package:ui/src/focus/bge_busy_in_view.dart';
import 'package:ui/src/forms/live_error_announcer.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A failure that fills its surface and offers a retry: an icon, a title, a
/// body, and a retry button, with room for further actions below it (#102).
///
/// ```dart
/// BgePage(
///   centerVertically: true,
///   child: BgeErrorState(
///     icon: Icons.cloud_off_outlined,
///     title: l10n.authSessionUnreachableTitle(serverName),
///     body: l10n.authSessionUnreachableBody,
///     retryLabel: l10n.authRetryButton,
///     onRetry: onRetry,
///   ),
/// )
/// ```
///
/// Content, not a page: the caller supplies the `BgePage` around it.
///
/// Replaces two views that re-implemented each other and drifted in both
/// directions: the bootstrap failure screen had no autofocus and announced its
/// title alone, while the session-unreachable view stretched its retry across
/// the page and hand-set the button semantics its `FilledButton` already had.
///
/// ## Accessibility
///
/// - **Title and body are one live region.** Assistive tech reads the whole
///   failure when it appears, as one announcement rather than a title followed
///   by a fragment, without focus having to land on it.
/// - **Retry is autofocused**, so a keyboard or switch user can act on the
///   failure immediately. Unless [autofocus] is false, as for one part of a
///   surface that failed.
/// - **The icon says nothing.** It carries no semantic label, so a screen
///   reader hears the announcement and the actions only. The title already
///   states what the icon depicts.
/// - **Tap targets come from the theme** (`MaterialTapTargetSize.padded`,
///   STYLE_GUIDE §5). No local minimum size is set, so the buttons here match
///   every other button in the app.
/// - **A running retry is said, not hidden.** While [retrying], the button
///   stays in place with [BgeSubmitButton]'s in-flight spinner and label,
///   and is named by [retryProgressLabel], which a live region of its own
///   says as each retry starts. Otherwise a press that leaves the failure on
///   screen looks like a press that did nothing (#497). The button itself is
///   no live region: every platform reads a live region as it appears, so
///   Try again would be said over the failure's own announcement, and again
///   as each retry ends. It stays enabled and inert ([BgeInertButton]), so a
///   keyboard or screen-reader user who pressed it keeps their place through
///   the retry and after one that fails again (#854). Its fill stays primary,
///   so its spinner takes the label's colour.
class BgeErrorState extends StatelessWidget {
  /// Creates an error state.
  const BgeErrorState({
    required this.icon,
    required this.title,
    required this.body,
    required this.retryLabel,
    required this.onRetry,
    this.iconColor,
    this.retryKey,
    this.retrying = false,
    this.retryProgressLabel,
    this.secondaryActions = const [],
    this.autofocus = true,
    super.key,
  });

  /// Depicts the failure. Shown at 48dp and never announced.
  final IconData icon;

  /// The color of [icon]. Defaults to `onSurfaceVariant`.
  final Color? iconColor;

  /// What failed. Already localized — this package takes strings, not keys.
  final String title;

  /// What the user can do about it. Already localized.
  final String body;

  /// The retry button's label. Already localized.
  final String retryLabel;

  /// Called when the user taps retry.
  final VoidCallback onRetry;

  /// A key for the retry button, for callers whose tests find it by key.
  final Key? retryKey;

  /// Whether a retry is running. The button stays until it ends, enabled
  /// and inert: it keeps focus, reads as not available, and a press does
  /// nothing (#854).
  final bool retrying;

  /// The button's label while [retrying]. Already localized. Falls back to
  /// [retryLabel], as [BgeSubmitButton.progressLabel] does.
  final String? retryProgressLabel;

  /// Further actions, stacked below retry in order, such as a destructive
  /// recovery. Each is the caller's own button, carrying its own semantics.
  final List<Widget> secondaryActions;

  /// Whether retry takes focus as it appears, where nothing in its scope has
  /// it. True by default.
  ///
  /// Pass false for a failure of one part of a surface, such as a section
  /// low in a list: focus taken there scrolls down to it, and Tab goes on
  /// from there, past everything above. The live region still announces the
  /// failure.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 48,
          color: iconColor ?? theme.colorScheme.onSurfaceVariant,
        ),
        const BgeGap.md(),
        MergeSemantics(
          child: Semantics(
            liveRegion: true,
            child: Column(
              children: [
                Text(
                  title,
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const BgeGap.sm(),
                Text(
                  body,
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        const BgeGap.lg(),
        // One tree, retrying or not, so its focus node and semantics node
        // stay its own (#854).
        Stack(
          children: [
            BgeBusyInView(
              busy: retrying,
              child: BgeInertButton(
                inert: retrying,
                label: retrying
                    ? (retryProgressLabel ?? retryLabel)
                    : retryLabel,
                onPressed: onRetry,
                builder: (context, focusNode, onPressed) => FilledButton(
                  key: retryKey,
                  autofocus: autofocus,
                  focusNode: focusNode,
                  style: retrying
                      ? BgeInertButton.heldStyle(context, muted: false)
                      : null,
                  onPressed: onPressed,
                  child: retrying
                      ? BgeProgressRow(
                          label: retryProgressLabel ?? retryLabel,
                          spinnerInLabelColor: true,
                        )
                      : Text(retryLabel),
                ),
              ),
            ),
            // Says the retry as it starts. A node of its own, there only
            // while a retry runs, so each retry's is new and is read: the
            // web engine skips a live region's label it has already said,
            // so the button's own node would say a second retry nothing.
            // Positioned, so it takes no room.
            Positioned(
              left: 0,
              top: 0,
              child: LiveErrorRegion(
                message: retrying ? (retryProgressLabel ?? retryLabel) : null,
              ),
            ),
          ],
        ),
        for (final action in secondaryActions) ...[const BgeGap.sm(), action],
      ],
    );
  }
}
