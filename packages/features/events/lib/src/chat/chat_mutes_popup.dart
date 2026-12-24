import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/chat_mutes_cubit.dart';
import 'package:events/src/bloc/event_chat_failure.dart';
import 'package:events/src/chat/chat_refusal_copy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens the people muted in an event's chat, each with a way to unmute them
/// (#1128). It has [mutes] read as it opens, and leaves closing it to the
/// caller.
///
/// [when] puts a mute's end into words. [wrap] is `showConfirmDialog`'s.
///
/// The list is short and unpaged, those muted among one event's people, so it
/// has no filters.
Future<void> showChatMutes(
  BuildContext context, {
  required ChatMutesCubit mutes,
  required String Function(BuildContext context, DateTime instant) when,
  required Widget Function(Widget popup) wrap,
}) {
  unawaited(mutes.read());
  return showBgePopup<void>(
    context,
    semanticLabel: EventsLocalizations.of(context).eventsChatMutedPeople,
    builder: (_) => wrap(ChatMutesList(mutes: mutes, when: when)),
  );
}

class ChatMutesList extends StatefulWidget {
  const ChatMutesList({required this.mutes, required this.when, super.key});

  static const Key loadingKey = Key('event_chat.mutes_loading');
  static const Key retryKey = Key('event_chat.mutes_retry');
  static const Key emptyKey = Key('event_chat.mutes_empty');

  /// Key on the button that unmutes the attendee.
  static Key unmuteKey(String attendeeId) =>
      Key('event_chat.unmute_$attendeeId');

  final ChatMutesCubit mutes;
  final String Function(BuildContext context, DateTime instant) when;

  @override
  State<ChatMutesList> createState() => _ChatMutesListState();
}

class _ChatMutesListState extends State<ChatMutesList> {
  final BgeFocusNodeRegistry<String> _buttons = BgeFocusNodeRegistry(
    debugLabel: 'ChatMutesList.unmute',
  );
  final FocusNode _heading = FocusNode(
    debugLabel: 'ChatMutesList.heading',
    skipTraversal: true,
  );

  @override
  void dispose() {
    _buttons.dispose();
    _heading.dispose();
    super.dispose();
  }

  /// Hands focus on from the button of someone who left the list: to the next
  /// person's, or the last one's, or the heading.
  void _onListed(ChatMutesState before, ChatMutesState after) {
    final focused = _buttons.focused;
    final was = before.mutes ?? const <ChatMute>[];
    final left = {for (final mute in after.mutes ?? was) mute.attendeeId};
    if (focused != null && !left.contains(focused)) {
      final at = was.indexWhere((mute) => mute.attendeeId == focused);
      final next =
          was
              .skip(at + 1)
              .where((mute) => left.contains(mute.attendeeId))
              .firstOrNull ??
          after.mutes?.lastOrNull;
      handFocusOnAfterFrame(
        context,
        to: () {
          final button = next == null ? null : _buttons[next.attendeeId];
          return nodeTakesFocus(button) ? button : _heading;
        },
      );
    }
    _buttons.keepOnly(
      () => {
        for (final mute in widget.mutes.state.mutes ?? const <ChatMute>[])
          mute.attendeeId,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    var before = widget.mutes.state;

    return BlocConsumer<ChatMutesCubit, ChatMutesState>(
      bloc: widget.mutes,
      listener: (context, state) {
        if (!identical(before.mutes, state.mutes)) _onListed(before, state);
        before = state;
      },
      builder: (context, state) => SingleChildScrollView(
        padding: EdgeInsets.all(tokens.spaceLg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              focusNode: _heading,
              child: BgeHeading(
                l10n.eventsChatMutedPeople,
                headingLevel: 1,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const BgeGap.md(),
            // Said as a row goes, which nothing else would tell of.
            if (state.lifted case final person?) ...[
              BgeNoteText(l10n.eventsChatUnmuted(person.name)),
              const BgeGap.md(),
            ],
            ..._body(context, l10n, state),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    EventsLocalizations l10n,
    ChatMutesState state,
  ) {
    final mutes = state.mutes;
    if (mutes == null) {
      return [
        if (state.readFailure case final failure?)
          BgeErrorState(
            icon: Icons.cloud_off,
            title: l10n.eventsChatMutesFailedTitle,
            body: chatRefusalCopy(l10n, failure, request: ChatRequest.mute),
            retryKey: ChatMutesList.retryKey,
            retryLabel: l10n.eventsRefreshRetry,
            onRetry: () => unawaited(widget.mutes.read()),
          )
        else
          BgeLoadingState(
            key: ChatMutesList.loadingKey,
            label: l10n.eventsChatMutesLoading,
          ),
      ];
    }
    if (mutes.isEmpty) {
      return [
        BgeEmptyState(
          key: ChatMutesList.emptyKey,
          icon: Icons.record_voice_over_outlined,
          title: l10n.eventsChatMutesEmptyTitle,
          body: l10n.eventsChatMutesEmptyBody,
        ),
      ];
    }
    return [
      for (final (index, mute) in mutes.indexed) ...[
        if (index > 0) const BgeGap.sm(),
        _MuteRow(
          key: ValueKey(mute.attendeeId),
          mute: mute,
          until: switch (mute.mutedUntil) {
            null => l10n.eventsChatMutedRowUntilLifted,
            final end => l10n.eventsChatMutedRowUntil(
              widget.when(context, end),
            ),
          },
          focusNode: _buttons.of(mute.attendeeId),
          lifting: state.writing.contains(mute.attendeeId),
          failure: state.writeFailures[mute.attendeeId],
          onUnmute: () => unawaited(widget.mutes.unmute(mute)),
        ),
      ],
      if (BgeConnectivityScope.offlineOf(context)) ...[
        const BgeGap.sm(),
        const BgeOnlineOnlyNote(),
      ],
    ];
  }
}

/// One person who is muted: their name, until when, and Unmute.
class _MuteRow extends StatelessWidget {
  const _MuteRow({
    required this.mute,
    required this.until,
    required this.focusNode,
    required this.lifting,
    required this.failure,
    required this.onUnmute,
    super.key,
  });

  final ChatMute mute;
  final String until;
  final FocusNode focusNode;
  final bool lifting;
  final EventChatException? failure;
  final VoidCallback onUnmute;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final name = mute.user.name;
    final offline = BgeConnectivityScope.offlineOf(context);

    return BgeOutlinedRow(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.spaceMd,
          vertical: tokens.spaceSm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: tokens.spaceSm,
              children: [
                MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.bodyLarge),
                      Text(
                        until,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                BgeOnlineOnly(
                  showNote: false,
                  child: BgeInertButton(
                    inert: lifting,
                    label: lifting
                        ? l10n.eventsChatUnmutingPerson(name)
                        : l10n.eventsChatUnmutePerson(name),
                    focusNode: focusNode,
                    onPressed: offline ? null : onUnmute,
                    builder: (context, focusNode, onPressed) => TextButton.icon(
                      key: ChatMutesList.unmuteKey(mute.attendeeId),
                      focusNode: focusNode,
                      style: lifting
                          ? BgeInertButton.heldStyle(context, muted: false)
                          : null,
                      onPressed: onPressed,
                      icon: lifting
                          ? const BgeSpinner()
                          : const Icon(Icons.record_voice_over_outlined),
                      label: Text(
                        lifting
                            ? l10n.eventsChatUnmuting
                            : l10n.eventsChatUnmute,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (failure case final failure?) ...[
              const BgeGap.sm(),
              BgeInlineBanner(
                tone: failure is EventChatRefusedException
                    ? BgeBannerTone.warning
                    : BgeBannerTone.error,
                message:
                    (chatMayBeDone(failure)
                    ? l10n.eventsChatUnmuteMaybeFailed
                    : l10n.eventsChatUnmuteFailed)(
                      chatRefusalCopy(l10n, failure, request: ChatRequest.mute),
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
