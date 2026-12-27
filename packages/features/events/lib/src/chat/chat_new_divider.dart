import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The line above the first message the reader hadn't read as they opened the
/// chat (#1439). It is read in turn with the messages, as plain words.
///
/// It marks what is new as `EventUnreadLine` does: the accent on what is drawn
/// beside the words, here the two rules, and the words in the plain text
/// colour.
class ChatNewDivider extends StatelessWidget {
  const ChatNewDivider({super.key});

  /// The most of the width the words take, which leaves a rule on each side.
  static const double _words = 0.8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = Expanded(
      child: Divider(color: theme.colorScheme.tertiary),
    );
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          rule,
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: constraints.maxWidth * _words,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: BgeTokens.of(context).spaceSm,
              ),
              child: Text(
                EventsLocalizations.of(context).eventsChatNewDivider,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
          rule,
        ],
      ),
    );
  }
}
