import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:flutter/material.dart';

/// Says who is typing in an event's chat (#1438), on one line whose height is
/// kept while nobody is, so that nothing on the page moves as people start and
/// stop.
///
/// It is no live region: a screen reader reads it on getting to it, and is told
/// of no change.
class ChatTypingLine extends StatelessWidget {
  const ChatTypingLine({required this.typing, required this.names, super.key});

  static const Key lineKey = Key('event_chat.typing');

  /// Who is typing, by user id, in the order they began.
  final List<String> typing;

  final ChatNames names;

  String? _words(EventsLocalizations l10n) => switch (typing) {
    [] => null,
    [final one] => switch (names.person(one)) {
      final name? => l10n.eventsChatTyping(name),
      null => l10n.eventsChatSomeoneTyping,
    },
    [final first, final second] => switch ((
      names.person(first),
      names.person(second),
    )) {
      (final first?, final second?) => l10n.eventsChatTwoTyping(first, second),
      _ => l10n.eventsChatSeveralTyping,
    },
    _ => l10n.eventsChatSeveralTyping,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Semantics(
      container: true,
      child: Text(
        _words(EventsLocalizations.of(context)) ?? '',
        key: lineKey,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
        // One height whatever the letters of the names are, or with none.
        strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      ),
    );
  }
}
