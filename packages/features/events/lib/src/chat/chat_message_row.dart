import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_emoji_button.dart';
import 'package:events/src/chat/chat_message_menu.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_reaction_chips.dart';
import 'package:events/src/chat/chat_refusal_copy.dart';
import 'package:events/src/chat/chat_swipe_to_reply.dart';
import 'package:events/src/widgets/event_detail_sections.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One message in an event's chat (#1128).
///
/// The first of a run by one author draws who wrote it and when, which with
/// [onOpenPerson] is a button to their profile. The rest draw neither, and
/// say both to a screen reader ahead of the text.
///
/// Either way a screen reader and Tab meet the author, then the text and its
/// links, then the reactions, then the menu, though the menu is drawn level
/// with the author.
///
/// Holding the message anywhere, by finger, pen or mouse, opens the menu there
/// (#1437). The menu's button is the way to it for a keyboard and a screen
/// reader. Dragging it replies, which the menu offers too: see
/// [ChatSwipeToReply].
class ChatMessageRow extends StatefulWidget {
  const ChatMessageRow({
    required this.message,
    required this.names,
    required this.startsRun,
    required this.showsDate,
    required this.onOpenLink,
    this.reactions = const [],
    this.viewerId,
    this.onOpenReaction,
    this.emoji,
    this.actions = const [],
    this.menuNode,
    this.reactionsNode,
    this.onMenuLost,
    this.onReply,
    this.updating = false,
    this.onOpenPerson,
    super.key,
  });

  /// Key on the button of the author of the message with [id].
  static Key authorKey(String id) => Key('event_chat.author_$id');

  /// Key on the button that opens the message's menu.
  static Key menuKey(String id) => Key('event_chat.menu_$id');

  /// Keys on the menu's items.
  static Key replyKey(String id) => Key('event_chat.reply_$id');
  static Key editKey(String id) => Key('event_chat.edit_message_$id');
  static Key deleteKey(String id) => Key('event_chat.delete_$id');
  static Key muteKey(String id) => Key('event_chat.mute_author_$id');

  /// Keys on the emoji over them, on each one, and on the button to the rest.
  static Key emojiRowKey(String id) => Key('event_chat.emoji_row_$id');
  static Key emojiKey(String id, String character) =>
      Key('event_chat.emoji_${id}_$character');
  static Key moreEmojiKey(String id) => Key('event_chat.more_emoji_$id');

  /// Keys on the reactions under the message, and on each emoji's.
  static Key reactionsKey(String id) => Key('event_chat.reactions_$id');
  static Key reactionKey(String id, String emoji) =>
      Key('event_chat.reaction_${id}_$emoji');

  final ChatMessage message;
  final ChatNames names;

  /// Whether the message above is someone else's, or not part of the same
  /// exchange.
  final bool startsRun;

  /// Whether to say which date the message is about.
  final bool showsDate;

  final void Function(Uri uri) onOpenLink;

  /// The reactions to draw, the viewer's own in flight among them.
  final List<ChatReaction> reactions;

  /// Whose session it is, or null for one that can't say.
  final String? viewerId;

  /// Opens who reacted, from the emoji pressed. Needed with any [reactions].
  final ValueChanged<String>? onOpenReaction;

  /// The emoji the menu offers over [actions], or null for none.
  final ChatEmojiRow? emoji;

  /// What the menu lists, in order. Without any there is no menu.
  final List<ChatRowAction> actions;

  /// The focus node of the menu's button. Needed with any [actions].
  final FocusNode? menuNode;

  /// A focus node round the reactions, which takes no focus itself. Needed
  /// with any [reactions].
  final FocusNode? reactionsNode;

  /// Called during a build that takes the menu away with keyboard focus on it,
  /// or on a reaction, which goes with it.
  final VoidCallback? onMenuLost;

  /// Answers the message, as dragging it does. Null while that can't be done.
  final VoidCallback? onReply;

  /// Whether a change to the message is on its way. The menu waits for it, and
  /// so does [onReply].
  final bool updating;

  final void Function(BuildContext context, UserProfileSeed person)?
  onOpenPerson;

  @override
  State<ChatMessageRow> createState() => _ChatMessageRowState();
}

class _ChatMessageRowState extends State<ChatMessageRow> {
  final MenuController _menu = MenuController();
  final GlobalKey _anchor = GlobalKey(debugLabel: 'ChatMessageRow.menu');

  @override
  void didUpdateWidget(ChatMessageRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final onReaction = oldWidget.reactionsNode?.hasFocus ?? false;
    // The menu goes in this build, and the focus on it would go nowhere.
    if (widget.actions.isEmpty &&
        oldWidget.actions.isNotEmpty &&
        ((oldWidget.menuNode?.hasFocus ?? false) ||
            onReaction ||
            _menu.isOpen)) {
      widget.onMenuLost?.call();
    } else if (onReaction) {
      // The one that has it may go. While it stays, focus isn't free.
      handFocusOnAfterFrame(context, to: () => widget.menuNode);
    }
  }

  void _onHeld(LongPressStartDetails details) {
    final anchor = _anchor.currentContext?.findRenderObject();
    if (anchor is! RenderBox) return;
    unawaited(Feedback.forLongPress(context));
    _menu.open(position: anchor.globalToLocal(details.globalPosition));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final message = widget.message;
    final names = widget.names;
    final author = ChatNames.author(l10n, message.author);
    final when = names.when(context, message.createdAt);
    final tag = message.occurrence;
    final edited = message.editedAt != null && !message.isDeleted;
    final details = [
      when,
      if (widget.showsDate && tag != null) names.tag(context, tag),
      if (edited) l10n.eventsChatEdited,
    ];
    final text = _MessageText(
      message: message,
      names: names,
      onOpenLink: widget.onOpenLink,
    );
    final menu = widget.actions.isEmpty
        ? null
        : _Part(
            order: 4,
            child: ChatMessageMenu(
              messageId: message.id,
              label: widget.updating
                  ? l10n.eventsChatUpdating
                  : l10n.eventsChatActions(author, when),
              emoji: widget.emoji,
              actions: widget.actions,
              controller: _menu,
              anchorKey: _anchor,
              focusNode: widget.menuNode,
              updating: widget.updating,
            ),
          );

    final reactions = widget.reactions.isEmpty
        ? null
        : _Part(
            key: ChatMessageRow.reactionsKey(message.id),
            order: 3,
            child: Focus(
              focusNode: widget.reactionsNode,
              canRequestFocus: false,
              skipTraversal: true,
              child: ChatReactionChips(
                reactions: widget.reactions,
                viewerId: widget.viewerId,
                keyOf: (emoji) => ChatMessageRow.reactionKey(message.id, emoji),
                onPressed: (emoji) => widget.onOpenReaction?.call(emoji),
              ),
            ),
          );

    return ChatSwipeToReply(
      onReply: widget.updating ? null : widget.onReply,
      child: RawGestureDetector(
        // Between the parts too.
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        gestures: {
          if (menu != null && !widget.updating)
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(debugOwner: this),
                  (recognizer) => recognizer.onLongPressStart = _onHeld,
                ),
        },
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: widget.startsRun
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _Part(
                              order: 1,
                              child: _Header(
                                message: message,
                                name: author,
                                details: details,
                                onOpenPerson: widget.onOpenPerson,
                              ),
                            ),
                          ),
                          ?menu,
                        ],
                      ),
                      _Part(order: 2, child: text),
                      ?reactions,
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Part(
                              order: 2,
                              label: l10n.eventsChatRowSpoken(
                                author,
                                details.join(l10n.eventsDetailSpokenSeparator),
                              ),
                              // Level with the button beside it, while it is no
                              // taller.
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: BgeTokens.of(context).minTapTarget,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    text,
                                    if (edited)
                                      ExcludeSemantics(
                                        child: _Quiet(l10n.eventsChatEdited),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            ?reactions,
                          ],
                        ),
                      ),
                      ?menu,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// A part of a message's row, at its place in the order a screen reader and
/// Tab meet them.
class _Part extends StatelessWidget {
  const _Part({
    required this.order,
    required this.child,
    this.label,
    super.key,
  });

  final double order;
  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    sortKey: OrdinalSortKey(order),
    label: label,
    child: FocusTraversalOrder(order: NumericFocusOrder(order), child: child),
  );
}

/// A message the viewer sent that isn't in the chat yet: on its way, or not
/// sent, with what to do about it (#1128).
///
/// It draws what was typed, not the Markdown it is sent as. The server hasn't
/// read it, and Markdown can draw nothing at all, as for a line of HTML.
class PendingMessageRow extends StatefulWidget {
  const PendingMessageRow({
    required this.message,
    required this.names,
    required this.onRetry,
    required this.onDiscard,
    required this.onEdit,
    required this.onFocusLost,
    super.key,
  });

  static Key retryKey(String key) => Key('event_chat.retry_$key');
  static Key discardKey(String key) => Key('event_chat.discard_$key');
  static Key editKey(String key) => Key('event_chat.edit_$key');

  final PendingChatMessage message;
  final ChatNames names;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  /// Puts the text back in the field, and gives this message up. Null while
  /// the field is busy.
  final VoidCallback? onEdit;

  /// Called when a press takes away the button that had keyboard focus.
  final VoidCallback onFocusLost;

  @override
  State<PendingMessageRow> createState() => _PendingMessageRowState();
}

class _PendingMessageRowState extends State<PendingMessageRow> {
  final FocusNode _actions = FocusNode(
    debugLabel: 'PendingMessageRow',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void dispose() {
    _actions.dispose();
    super.dispose();
  }

  void _press(VoidCallback action) {
    if (_actions.hasFocus) widget.onFocusLost();
    action();
  }

  /// Whether sending [failure]'s message again would fail again.
  static bool _isFinal(EventChatException failure) => switch (failure) {
    EventChatRefusedException(
      code: EventChatRefusedException.messageEmpty ||
          EventChatRefusedException.tooManyMentions,
    ) =>
      true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final message = widget.message;
    final failure = message.failure;
    final offline = BgeConnectivityScope.offlineOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.eventsChatYou, style: theme.textTheme.titleSmall),
              if (failure == null)
                _Quiet(l10n.eventsChatSending)
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.error_outline,
                        size: MediaQuery.textScalerOf(
                          context,
                        ).scale(tokens.spaceMd),
                        color: theme.colorScheme.error,
                      ),
                    ),
                    const BgeGap.xs(axis: Axis.horizontal),
                    Expanded(
                      child: Text(
                        (message.mayBeSent
                            ? l10n.eventsChatMaybeNotSent
                            : l10n.eventsChatNotSent)(
                          chatRefusalCopy(
                            l10n,
                            failure,
                            request: ChatRequest.send,
                          ),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              if (message.replyTo case final quote?)
                ChatQuoteBlock(quote: quote, names: widget.names),
              const BgeGap.xs(),
              Text(message.draft.text, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
        if (failure != null)
          Focus(
            focusNode: _actions,
            child: Wrap(
              spacing: tokens.spaceSm,
              children: [
                if (_isFinal(failure))
                  TextButton(
                    key: PendingMessageRow.editKey(message.key),
                    onPressed: switch (widget.onEdit) {
                      null => null,
                      final onEdit => () => _press(onEdit),
                    },
                    child: Text(l10n.eventsChatEdit),
                  )
                else
                  BgeOnlineOnly(
                    showNote: false,
                    child: TextButton(
                      key: PendingMessageRow.retryKey(message.key),
                      onPressed: offline ? null : () => _press(widget.onRetry),
                      child: Text(l10n.eventsRefreshRetry),
                    ),
                  ),
                TextButton(
                  key: PendingMessageRow.discardKey(message.key),
                  onPressed: () => _press(widget.onDiscard),
                  child: Text(l10n.eventsChatDiscard),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Whom a message answers, and the start of what they wrote.
class ChatQuoteBlock extends StatelessWidget {
  const ChatQuoteBlock({
    required this.quote,
    required this.names,
    this.answering = false,
    super.key,
  });

  /// How much of the text is drawn.
  static const int maxLines = 2;

  final ChatQuote quote;
  final ChatNames names;

  /// Whether the answer is still being written.
  final bool answering;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final author = ChatNames.author(l10n, quote.author);
    final missing = quote.body == null;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceXs),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(
              color: theme.colorScheme.outline,
              width: tokens.accentBarWidth,
            ),
          ),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: tokens.spaceMd,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Nobody is named for a message this reader can't see.
              if (!quote.isUnavailable)
                Text(
                  answering
                      ? l10n.eventsChatReplyingTo(author)
                      : l10n.eventsChatReplyTo(author),
                  style: quiet,
                ),
              Text(
                names.quoted(l10n, quote),
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: missing
                    ? quiet?.copyWith(fontStyle: FontStyle.italic)
                    : quiet,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A line of quiet text.
class _Quiet extends StatelessWidget {
  const _Quiet(this.words);

  final String words;

  @override
  Widget build(BuildContext context) =>
      Text(words, style: eventDetailQuiet(Theme.of(context)));
}

/// Who wrote a message, and when.
class _Header extends StatelessWidget {
  const _Header({
    required this.message,
    required this.name,
    required this.details,
    required this.onOpenPerson,
  });

  final ChatMessage message;
  final String name;
  final List<String> details;
  final void Function(BuildContext context, UserProfileSeed person)?
  onOpenPerson;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final author = message.author;
    final onOpen = onOpenPerson;

    final words = Row(
      children: [
        BgeAvatar(
          initials: author == null ? null : personInitials(name),
          imageUrl: author?.avatarUrl,
          size: tokens.spaceXl,
        ),
        const BgeGap.sm(axis: Axis.horizontal),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: theme.textTheme.titleSmall),
              Text(
                details.join(l10n.eventsDetailSeparator),
                semanticsLabel: details.join(l10n.eventsDetailSpokenSeparator),
                style: eventDetailQuiet(theme),
              ),
            ],
          ),
        ),
      ],
    );
    if (author == null || onOpen == null) return MergeSemantics(child: words);

    final seed = UserProfileSeed(
      userId: author.id,
      username: author.username,
      displayName: author.displayName,
      avatarUrl: author.avatarUrl,
    );
    return MergeSemantics(
      child: Semantics(
        button: true,
        hint: l10n.eventsAttendeeOpensProfile,
        child: BgeRowFocusRing(
          focusOnTap: true,
          builder: (context, row) => InkWell(
            key: ChatMessageRow.authorKey(message.id),
            focusNode: row.focusNode,
            onFocusChange: row.onFocusChange,
            focusColor: row.focusColor,
            borderRadius: BgeOutlinedRow.borderRadiusOf(context),
            onTap: row.onTap(() => onOpen(context, seed)),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: tokens.minTapTarget),
              child: words,
            ),
          ),
        ),
      ),
    );
  }
}

/// What a message answers, and what it says.
class _MessageText extends StatelessWidget {
  const _MessageText({
    required this.message,
    required this.names,
    required this.onOpenLink,
  });

  final ChatMessage message;
  final ChatNames names;
  final void Function(Uri uri) onOpenLink;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final body = message.body;
    final quote = message.replyTo;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (quote != null && !message.isDeleted)
          ChatQuoteBlock(quote: quote, names: names),
        if (body == null || message.isDeleted)
          Text(
            l10n.eventsChatDeleted,
            style: eventDetailQuiet(
              Theme.of(context),
            )?.copyWith(fontStyle: FontStyle.italic),
          )
        else
          BgeMarkdown(
            markdown: body,
            onOpenLink: onOpenLink,
            imageAltLabel: l10n.eventsChatImage,
            // A fetched picture would tell its host who read the message.
            loadsImages: false,
            keepsLineBreaks: true,
            mentionName: names.mention,
          ),
      ],
    );
  }
}
