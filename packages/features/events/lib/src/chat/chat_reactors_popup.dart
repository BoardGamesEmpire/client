import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_chat_bloc.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:events/src/chat/chat_emoji_button.dart';
import 'package:events/src/chat/chat_modal_guard.dart';
import 'package:events/src/chat/chat_names.dart';
import 'package:events/src/chat/chat_one_press.dart';
import 'package:events/src/chat/chat_status_line.dart';
import 'package:events/src/chat/chat_write_failed_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens who reacted to one message, by emoji, from [pressed]'s on (#1437).
/// The viewer can take their own back there, or add one that is on it.
///
/// [reactions] are the message's as a state has them. The pop-up goes once
/// there are none, as when the chat closes or the message is deleted: names
/// mustn't outlast it. [row] is what the viewer can do, or null for nothing.
/// The pop-up tells a screen reader of each press itself, but for one that
/// [closesReactors].
///
/// [names] can say more once [roster] tells of a change. [failure] is why the
/// last reaction to the message failed, or null: the page's own word of it is
/// under the pop-up, so it is given here, and [onFailureTold] hears of each
/// one that came while it was open.
Future<void> showChatReactors(
  BuildContext context, {
  required EventChatBloc bloc,
  required String pressed,
  required String? viewerId,
  required ChatNames Function(EventChatState state) names,
  required List<ChatReaction> Function(EventChatState state) reactions,
  required ChatEmojiRow? Function(BuildContext context, EventChatState state)
  row,
  required Listenable roster,
  required ChatWriteFailure? Function(EventChatState state) failure,
  required ValueChanged<ChatWriteFailure> onFailureTold,
}) => showBgePopup<void>(
  context,
  semanticLabel: EventsLocalizations.of(context).eventsChatReactions,
  builder: (_) => ChatModalGuard(
    bloc: bloc,
    isOver: (state) => reactions(state).isEmpty,
    child: ChatReactorsList(
      bloc: bloc,
      pressed: pressed,
      viewerId: viewerId,
      names: names,
      reactions: reactions,
      row: row,
      roster: roster,
      failure: failure,
      onFailureTold: onFailureTold,
    ),
  ),
);

/// Whether taking back a reaction closes the pop-up on [shown]: it is the only
/// one there.
bool closesReactors(List<ChatReaction> shown, {required bool on}) =>
    !on && shown.length == 1 && shown.single.userIds.length == 1;

class ChatReactorsList extends StatefulWidget {
  const ChatReactorsList({
    required this.bloc,
    required this.pressed,
    required this.viewerId,
    required this.names,
    required this.reactions,
    required this.row,
    required this.roster,
    required this.failure,
    required this.onFailureTold,
    super.key,
  });

  /// Key on why a reaction failed.
  static const Key failedKey = Key('event_chat.reactors_failed');

  /// Key on the button that adds the viewer's own of an emoji, or takes it
  /// back.
  static Key toggleKey(String emoji) => Key('event_chat.reactors_own_$emoji');

  final EventChatBloc bloc;
  final String pressed;
  final String? viewerId;
  final ChatNames Function(EventChatState state) names;
  final List<ChatReaction> Function(EventChatState state) reactions;
  final ChatEmojiRow? Function(BuildContext context, EventChatState state) row;
  final Listenable roster;
  final ChatWriteFailure? Function(EventChatState state) failure;
  final ValueChanged<ChatWriteFailure> onFailureTold;

  @override
  State<ChatReactorsList> createState() => _ChatReactorsListState();
}

class _ChatReactorsListState extends State<ChatReactorsList> {
  final BgeFocusNodeRegistry<String> _buttons = BgeFocusNodeRegistry(
    debugLabel: 'ChatReactorsList.own',
  );
  final FocusNode _heading = FocusNode(
    debugLabel: 'ChatReactorsList.heading',
    skipTraversal: true,
  );

  /// Every emoji there has been since it opened, in the order drawn. It only
  /// grows, so nothing moves under a reader, and one that comes back is where
  /// it was.
  late final List<String> _order;

  /// The last press, for a screen reader: the page's own word of it is under
  /// the pop-up.
  ({int count, String words})? _reacted;

  /// A failure from before it opened, which the page has told of.
  late final ChatWriteFailure? _failedBefore;

  @override
  void initState() {
    super.initState();
    _failedBefore = widget.failure(widget.bloc.state);
    _order = [widget.pressed];
    _note(widget.reactions(widget.bloc.state));
  }

  @override
  void dispose() {
    _buttons.dispose();
    _heading.dispose();
    super.dispose();
  }

  void _note(List<ChatReaction> reactions) {
    for (final ChatReaction(:emoji) in reactions) {
      if (!_order.contains(emoji)) _order.add(emoji);
    }
  }

  void _onState(BuildContext context, EventChatState state) {
    final reactions = widget.reactions(state);
    _note(reactions);
    if (widget.failure(state) case final failure?) {
      widget.onFailureTold(failure);
    }
    final focused = _buttons.focused;
    if (focused != null && !reactions.any((each) => each.emoji == focused)) {
      handFocusOnAfterFrame(context, to: () => _heading);
    }
    _buttons.keepOnly(
      () => {
        for (final ChatReaction(:emoji) in widget.reactions(widget.bloc.state))
          emoji,
      },
    );
  }

  void _toggle(ChatEmojiRow row, String emoji, {required bool on}) {
    final closes = closesReactors(
      widget.reactions(widget.bloc.state),
      on: on,
    );
    row.onToggle(emoji, on: on);
    if (closes) return;
    setState(
      () => _reacted = (
        count: (_reacted?.count ?? 0) + 1,
        words: chatReactedWords(
          EventsLocalizations.of(context),
          emoji,
          on: on,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<EventChatBloc, EventChatState>(
        bloc: widget.bloc,
        listener: _onState,
        builder: (context, state) => ListenableBuilder(
          listenable: widget.roster,
          builder: (context, _) => _list(context, state),
        ),
      );

  Widget _list(BuildContext context, EventChatState state) {
    final tokens = BgeTokens.of(context);
    final byEmoji = {
      for (final reaction in widget.reactions(state)) reaction.emoji: reaction,
    };
    final shown = [for (final emoji in _order) ?byEmoji[emoji]];
    final row = widget.row(context, state);
    final names = widget.names(state);
    final failure = widget.failure(state);
    return SingleChildScrollView(
      padding: EdgeInsets.all(tokens.spaceLg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            focusNode: _heading,
            child: BgeHeading(
              EventsLocalizations.of(context).eventsChatReactions,
              headingLevel: 1,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ChatReactedAnnouncer(reacted: _reacted),
          ),
          if (failure != null) ...[
            const BgeGap.sm(),
            ChatWriteFailedBanner(
              key: ChatReactorsList.failedKey,
              failure: failure,
              announce: !identical(failure, _failedBefore),
            ),
          ],
          // Beside nothing it is about, why the viewer can't add any would
          // only puzzle.
          if (row != null &&
              (BgeConnectivityScope.offlineOf(context) ||
                  shown.any((each) => !row.takes(each.emoji)))) ...[
            const BgeGap.sm(),
            ChatEmojiNote(row: row),
          ],
          for (final reaction in shown) ...[
            const BgeGap.md(),
            _Section(
              key: ValueKey(reaction.emoji),
              reaction: reaction,
              viewerId: widget.viewerId,
              names: names,
              row: row,
              focusNode: _buttons.of(reaction.emoji),
              onToggle: _toggle,
            ),
          ],
        ],
      ),
    );
  }
}

/// One emoji, with who reacted with it.
class _Section extends StatelessWidget {
  const _Section({
    required this.reaction,
    required this.viewerId,
    required this.names,
    required this.row,
    required this.focusNode,
    required this.onToggle,
    super.key,
  });

  final ChatReaction reaction;
  final String? viewerId;
  final ChatNames names;
  final ChatEmojiRow? row;
  final FocusNode focusNode;
  final void Function(ChatEmojiRow row, String emoji, {required bool on})
  onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final ChatReaction(:emoji, :userIds) = reaction;
    final others = [
      for (final id in userIds)
        if (id != viewerId) names.person(id),
    ];
    final unnamed = others.where((name) => name == null).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: tokens.spaceSm,
          children: [
            _title(l10n, tokens),
            if (row case final row?) _own(context, l10n, row),
          ],
        ),
        for (final name in [
          if (userIds.contains(viewerId)) l10n.eventsChatYou,
          ...others.nonNulls,
          if (unnamed > 0) l10n.eventsChatReactorsUnnamed(unnamed),
        ])
          Padding(
            padding: EdgeInsets.symmetric(vertical: tokens.spaceXs),
            child: Text(name, style: theme.textTheme.bodyLarge),
          ),
      ],
    );
  }

  Widget _title(EventsLocalizations l10n, BgeTokens tokens) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: tokens.spaceSm,
    children: [
      // One without a name of its own is in the heading as it is.
      if (ChatEmoji.of(reaction.emoji) != null)
        ExcludeSemantics(
          child: Text(
            reaction.emoji,
            style: TextStyle(fontSize: tokens.spaceLg),
          ),
        ),
      Flexible(
        child: BgeHeading(
          l10n.eventsChatReactionSpoken(
            ChatEmoji.nameOf(l10n, reaction.emoji),
            reaction.userIds.length,
          ),
          headingLevel: 2,
        ),
      ),
    ],
  );

  /// Takes the viewer's own back, or adds it.
  Widget _own(
    BuildContext context,
    EventsLocalizations l10n,
    ChatEmojiRow row,
  ) {
    final emoji = reaction.emoji;
    final own = row.own.contains(emoji);
    final takes = row.takes(emoji);
    final offline = BgeConnectivityScope.offlineOf(context);
    final name = ChatEmoji.nameOf(l10n, emoji);
    return BgeOnlineOnly(
      enabled: takes,
      showNote: false,
      child: Semantics(
        label: own
            ? l10n.eventsChatReactionRemoveOwnNamed(name)
            : l10n.eventsChatReactionAddOwnNamed(name),
        hint: takes || offline ? null : row.why,
        child: ChatOnePress(
          child: TextButton(
            key: ChatReactorsList.toggleKey(emoji),
            focusNode: focusNode,
            onPressed: !takes || offline
                ? null
                : () => onToggle(row, emoji, on: !own),
            child: ExcludeSemantics(
              child: Text(
                own
                    ? l10n.eventsChatReactionRemoveOwn
                    : l10n.eventsChatReactionAddOwn,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
