import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_chat_bloc.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:events/src/chat/chat_emoji_button.dart';
import 'package:events/src/chat/chat_modal_guard.dart';
import 'package:events/src/chat/chat_one_press.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens every emoji the chat offers, to react to one message with (#1437). A
/// pick closes it.
///
/// [emoji] is what can be done to the message as a state has it, or null once
/// nothing can: the chat closed, or the message is gone. The pop-up goes then.
Future<void> showChatEmoji(
  BuildContext context, {
  required EventChatBloc bloc,
  required ChatEmojiRow? Function(BuildContext context, EventChatState state)
  emoji,
}) => showBgePopup<void>(
  context,
  semanticLabel: EventsLocalizations.of(context).eventsChatReactTitle,
  builder: (_) => ChatModalGuard(
    bloc: bloc,
    isOver: (state) => emoji(context, state) == null,
    child: ChatEmojiList(bloc: bloc, emoji: emoji),
  ),
);

class ChatEmojiList extends StatelessWidget {
  const ChatEmojiList({required this.bloc, required this.emoji, super.key});

  /// Key on the button of an emoji.
  static Key emojiKey(String character) =>
      Key('event_chat.every_emoji_$character');

  final EventChatBloc bloc;
  final ChatEmojiRow? Function(BuildContext context, EventChatState state)
  emoji;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    return BlocBuilder<EventChatBloc, EventChatState>(
      bloc: bloc,
      builder: (context, state) {
        final row = emoji(context, state);
        if (row == null) return const SizedBox.shrink();
        return SingleChildScrollView(
          padding: EdgeInsets.all(tokens.spaceLg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BgeHeading(
                EventsLocalizations.of(context).eventsChatReactTitle,
                headingLevel: 1,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const BgeGap.md(),
              ChatOnePress(
                child: Wrap(
                  children: [
                    for (final emoji in ChatEmoji.values)
                      ChatEmojiButton(
                        buttonKey: emojiKey(emoji.character),
                        emoji: emoji,
                        row: row,
                        onPressed: () {
                          Navigator.of(context).pop();
                          row.onToggle(
                            emoji.character,
                            on: !row.own.contains(emoji.character),
                          );
                        },
                      ),
                  ],
                ),
              ),
              ChatEmojiNote(row: row),
            ],
          ),
        );
      },
    );
  }
}
