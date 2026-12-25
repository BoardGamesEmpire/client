import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A home page row's reshuffle button, and the live region that says a new
/// draw has landed.
///
/// While [drawing], the button shows a spinner beside its label. It stays
/// enabled and keeps its label, its focus and its press, so a second press
/// starts a newer draw (#1410). The spinner is drawn only: the line said as
/// the draw lands is what a screen reader hears.
///
/// A live region speaks when its node appears, so each draw after the first
/// gets a node of its own, keyed on [draw], and the first draw gets none. It
/// isn't an announcement call because Android has deprecated those.
///
/// The node is [_announcementExtent] square, because a node with no size is
/// dropped from the semantics tree. It is positioned, so it takes no room from
/// the header and moves nothing, and it paints nothing and has no focus node,
/// so it is no one's stop on the way past with the keyboard. The button comes
/// first in the stack, and keeps its element, and so its focus, as the node
/// changes.
class ReshuffleAction extends StatelessWidget {
  const ReshuffleAction({
    required this.draw,
    required this.drawing,
    required this.drawnMessage,
    required this.onPressed,
    this.buttonKey,
    super.key,
  });

  static const double _announcementExtent = 1;

  /// Counts the draws that have reached the screen, from 1.
  final int draw;

  /// Whether a draw the user asked for is running.
  final bool drawing;

  /// Said to a screen reader as each draw after the first lands.
  final String drawnMessage;

  final VoidCallback onPressed;

  /// Key on the button.
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final label = GameCatalogLocalizations.of(context).catalogReshuffle;
    return Stack(
      children: [
        TextButton(
          key: buttonKey,
          onPressed: onPressed,
          child: drawing
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const BgeSpinner(),
                    const BgeGap.sm(axis: Axis.horizontal),
                    Flexible(child: Text(label)),
                  ],
                )
              : Text(label),
        ),
        if (draw > 1)
          PositionedDirectional(
            key: ValueKey(draw),
            start: 0,
            top: 0,
            child: Semantics(
              container: true,
              liveRegion: true,
              label: drawnMessage,
              child: const SizedBox.square(dimension: _announcementExtent),
            ),
          ),
      ],
    );
  }
}

/// Says why a reshuffle changed nothing: the app is offline (#1410). For a
/// row's `BgeShelf.note`.
///
/// Each press gets a node of its own, keyed on [offlineKept], so that a screen
/// reader hears it again.
class ReshuffleOfflineNote extends StatelessWidget {
  const ReshuffleOfflineNote({required this.offlineKept, super.key});

  /// How many presses in a row have left the games as they were.
  final int offlineKept;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: ValueKey(offlineKept),
    child: Semantics(
      container: true,
      liveRegion: true,
      child: Text(
        GameCatalogLocalizations.of(context).catalogReshuffleOffline,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    ),
  );
}
