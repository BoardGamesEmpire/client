import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the viewer can do with emoji to one message (#1437).
final class ChatEmojiRow {
  const ChatEmojiRow({
    required this.own,
    required this.enabled,
    required this.why,
    required this.onToggle,
    required this.onMore,
  });

  /// Those of the viewer's that the message has.
  final Set<String> own;

  /// Whether the viewer may add one. Theirs come off all the same.
  final bool enabled;

  /// Why they may not, as a sentence. Null while they may.
  final String? why;

  final void Function(String emoji, {required bool on}) onToggle;

  /// Opens the rest of the emoji.
  final VoidCallback onMore;

  /// Whether [character] can be added, or taken back, connection apart.
  bool takes(String character) => enabled || own.contains(character);

  /// Whether [onMore] leads to anything the viewer can do.
  bool get hasMore =>
      enabled ||
      ChatEmoji.values
          .skip(ChatEmoji.quick.length)
          .any((emoji) => own.contains(emoji.character));
}

/// A button that adds an emoji to a message, or takes the viewer's own back.
///
/// One of the viewer's own is ringed and filled.
class ChatEmojiButton extends StatelessWidget {
  const ChatEmojiButton({
    required this.emoji,
    required this.row,
    required this.onPressed,
    this.buttonKey,
    this.autofocus = false,
    super.key,
  });

  final ChatEmoji emoji;
  final ChatEmojiRow row;
  final VoidCallback onPressed;
  final Key? buttonKey;
  final bool autofocus;

  /// How an emoji's button is drawn, and another beside it: smaller than its
  /// target, which is a full one, and growing with the text.
  static ButtonStyle styleOf(BuildContext context) {
    final tokens = BgeTokens.of(context);
    return ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size.square(tokens.minTapTarget - tokens.spaceSm),
      ),
      padding: WidgetStatePropertyAll(EdgeInsets.all(tokens.spaceXs)),
      iconSize: WidgetStatePropertyAll(
        MediaQuery.textScalerOf(context).scale(tokens.spaceLg),
      ),
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    );
  }

  /// Material's opacity for what a disabled control shows. An emoji has
  /// colours of its own, which a disabled button's colour doesn't reach.
  static const double _disabledOpacity = 0.38;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = emoji.label(EventsLocalizations.of(context));
    final own = row.own.contains(emoji.character);
    final takes = row.takes(emoji.character);
    final presses = takes && !BgeConnectivityScope.offlineOf(context);

    return BgeOnlineOnly(
      enabled: takes,
      showNote: false,
      child: Semantics(
        label: name,
        checked: own,
        child: Tooltip(
          message: name,
          excludeFromSemantics: true,
          child: IconButton(
            key: buttonKey,
            autofocus: autofocus,
            onPressed: presses ? onPressed : null,
            style: styleOf(context).copyWith(
              backgroundColor: own
                  ? WidgetStatePropertyAll(scheme.secondaryContainer)
                  : null,
              side: own
                  ? WidgetStatePropertyAll(BorderSide(color: scheme.outline))
                  : null,
            ),
            icon: ExcludeSemantics(
              child: Opacity(
                opacity: presses ? 1 : _disabledOpacity,
                child: Text(
                  emoji.character,
                  // No taller than it is wide, so that the button is round.
                  style: TextStyle(
                    fontSize: BgeTokens.of(context).spaceLg,
                    height: 1,
                    leadingDistribution: TextLeadingDistribution.even,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Why some of the emoji over it can't be pressed. Draws nothing where they
/// all can.
class ChatEmojiNote extends StatelessWidget {
  const ChatEmojiNote({required this.row, super.key});

  final ChatEmojiRow row;

  @override
  Widget build(BuildContext context) {
    if (BgeConnectivityScope.offlineOf(context)) {
      return const BgeOnlineOnlyNote();
    }
    final why = row.why;
    if (why == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Text(
      why,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
