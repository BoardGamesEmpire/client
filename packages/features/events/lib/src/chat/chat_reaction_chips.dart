import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The reactions to one message, a button for each emoji with how many there
/// are of it (#1437). One the viewer is among is ringed and filled.
class ChatReactionChips extends StatelessWidget {
  const ChatReactionChips({
    required this.reactions,
    required this.viewerId,
    required this.onPressed,
    this.keyOf,
    super.key,
  });

  /// In the order they are drawn.
  final List<ChatReaction> reactions;

  /// Whose session it is, or null for one that can't say.
  final String? viewerId;

  /// Called with the emoji of the one pressed.
  final ValueChanged<String> onPressed;

  /// The key for the button of an emoji.
  final Key Function(String emoji)? keyOf;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = BgeTokens.of(context);
    final style = ButtonStyle(
      // Drawn smaller than its target, which is a full one.
      minimumSize: WidgetStatePropertyAll(
        Size(tokens.minTapTarget, tokens.spaceXl),
      ),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: tokens.spaceSm),
      ),
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    );

    return Wrap(
      spacing: tokens.spaceXs,
      children: [
        for (final ChatReaction(:emoji, :userIds) in reactions)
          _chip(
            key: ValueKey(emoji),
            label:
                (userIds.contains(viewerId)
                ? l10n.eventsChatReactionOwnSpoken
                : l10n.eventsChatReactionSpoken)(
                  ChatEmoji.nameOf(l10n, emoji),
                  userIds.length,
                ),
            hint: l10n.eventsChatReactionOpens,
            button: TextButton(
              key: keyOf?.call(emoji),
              onPressed: () => onPressed(emoji),
              style: userIds.contains(viewerId)
                  ? style.copyWith(
                      backgroundColor: WidgetStatePropertyAll(
                        scheme.secondaryContainer,
                      ),
                      foregroundColor: WidgetStatePropertyAll(
                        scheme.onSecondaryContainer,
                      ),
                      side: WidgetStatePropertyAll(
                        BorderSide(color: scheme.outline),
                      ),
                    )
                  : style.copyWith(
                      backgroundColor: WidgetStatePropertyAll(
                        scheme.surfaceContainerHigh,
                      ),
                      foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
                    ),
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: tokens.spaceXs,
                  children: [
                    Text(emoji, style: TextStyle(fontSize: tokens.spaceMd)),
                    Text('${userIds.length}'),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Widget _chip({
    required Key key,
    required String label,
    required String hint,
    required Widget button,
  }) => MergeSemantics(
    key: key,
    child: Semantics(label: label, hint: hint, child: button),
  );
}
