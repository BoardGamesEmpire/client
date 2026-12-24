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

/// How long a host mute lasts, of the lengths the app offers (#1128).
enum ChatMuteLength {
  hour(Duration(hours: 1)),
  day(Duration(days: 1)),

  /// Until a host lifts it.
  untilLifted(null);

  const ChatMuteLength(this.duration);

  final Duration? duration;

  String label(EventsLocalizations l10n) => switch (this) {
    hour => l10n.eventsChatMuteHour,
    day => l10n.eventsChatMuteDay,
    untilLifted => l10n.eventsChatMuteUntilLifted,
  };
}

/// Asks how long to mute the attendee with [attendeeId], who goes by [name],
/// and mutes them (#1128). Answers the mute as it then stands, or null where
/// none was set.
///
/// It stays open while the server is asked, since a mute that failed is
/// answered where the choice was made. [mutes] is the caller's to close, and
/// [wrap] is `showConfirmDialog`'s.
Future<ChatMute?> showChatMuteDialog(
  BuildContext context, {
  required String attendeeId,
  required String name,
  required ChatMutesCubit mutes,
  required DateTime Function() now,
  required Widget Function(Widget dialog) wrap,
}) => showBgeDialog<ChatMute>(
  context,
  semanticLabel: EventsLocalizations.of(context).eventsChatMuteTitle(name),
  builder: (_) => wrap(
    ChatMuteDialog(
      attendeeId: attendeeId,
      name: name,
      mutes: mutes,
      now: now,
    ),
  ),
);

class ChatMuteDialog extends StatefulWidget {
  const ChatMuteDialog({
    required this.attendeeId,
    required this.name,
    required this.mutes,
    required this.now,
    super.key,
  });

  static const Key cancelKey = Key('event_chat.mute_cancel');
  static const Key confirmKey = Key('event_chat.mute_confirm');
  static const Key failedKey = Key('event_chat.mute_failed');

  /// Key on the choice of [length].
  static Key lengthKey(ChatMuteLength length) =>
      Key('event_chat.mute_${length.name}');

  final String attendeeId;
  final String name;
  final ChatMutesCubit mutes;
  final DateTime Function() now;

  @override
  State<ChatMuteDialog> createState() => _ChatMuteDialogState();
}

class _ChatMuteDialogState extends State<ChatMuteDialog> {
  ChatMuteLength _length = ChatMuteLength.hour;

  void _choose(ChatMuteLength? length) {
    if (length == null || _sending(widget.mutes.state)) return;
    // It was about the length chosen before.
    widget.mutes.dismissFailure(widget.attendeeId);
    setState(() => _length = length);
  }

  bool _sending(ChatMutesState state) =>
      state.writing.contains(widget.attendeeId);

  Future<void> _mute() async {
    final duration = _length.duration;
    final made = await widget.mutes.mute(
      widget.attendeeId,
      until: duration == null ? null : widget.now().add(duration).toUtc(),
    );
    if (made != null && mounted) Navigator.of(context).pop(made);
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ChatMutesCubit, ChatMutesState>(
        bloc: widget.mutes,
        builder: _dialog,
      );

  Widget _dialog(BuildContext context, ChatMutesState state) {
    final l10n = EventsLocalizations.of(context);
    final title = l10n.eventsChatMuteTitle(widget.name);
    final sending = _sending(state);
    final failure = state.writeFailures[widget.attendeeId];
    final submit = sending ? l10n.eventsChatMuting : l10n.eventsChatMute;

    // The mute may be made already, so there is nothing to back out of.
    return PopScope(
      canPop: !sending,
      child: AlertDialog(
        scrollable: true,
        semanticLabel: title,
        title: Text(title),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.eventsChatMuteBody),
            const BgeGap.sm(),
            RadioGroup<ChatMuteLength>(
              groupValue: _length,
              onChanged: _choose,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final length in ChatMuteLength.values)
                    BgeRowFocusRing(
                      outsideSides: true,
                      builder: (context, tile) => RadioListTile<ChatMuteLength>(
                        key: ChatMuteDialog.lengthKey(length),
                        focusNode: tile.focusNode,
                        onFocusChange: tile.onFocusChange,
                        value: length,
                        contentPadding: EdgeInsets.zero,
                        title: Text(length.label(l10n)),
                      ),
                    ),
                ],
              ),
            ),
            if (failure != null) ...[
              const BgeGap.sm(),
              BgeInlineBanner(
                key: ChatMuteDialog.failedKey,
                tone: failure is EventChatRefusedException
                    ? BgeBannerTone.warning
                    : BgeBannerTone.error,
                message:
                    (chatMayBeDone(failure)
                    ? l10n.eventsChatMuteMaybeFailed
                    : l10n.eventsChatMuteFailed)(
                      widget.name,
                      chatRefusalCopy(l10n, failure, request: ChatRequest.mute),
                    ),
              ),
            ],
          ],
        ),
        actions: [
          BgeInertButton(
            inert: sending,
            label: l10n.eventsChatMuteKeep,
            onPressed: () => Navigator.of(context).pop(),
            builder: (context, focusNode, onPressed) => TextButton(
              key: ChatMuteDialog.cancelKey,
              focusNode: focusNode,
              style: sending ? BgeInertButton.heldStyle(context) : null,
              onPressed: onPressed,
              child: Text(l10n.eventsChatMuteKeep),
            ),
          ),
          BgeInertButton(
            inert: sending,
            label: submit,
            onPressed: () => unawaited(_mute()),
            builder: (context, focusNode, onPressed) => TextButton.icon(
              key: ChatMuteDialog.confirmKey,
              focusNode: focusNode,
              style: sending
                  ? BgeInertButton.heldStyle(context, muted: false)
                  : null,
              onPressed: onPressed,
              icon: sending
                  ? const BgeSpinner()
                  : const Icon(Icons.voice_over_off_outlined),
              label: Text(submit),
            ),
          ),
        ],
      ),
    );
  }
}
