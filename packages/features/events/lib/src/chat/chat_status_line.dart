import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_emoji.dart';
import 'package:flutter/widgets.dart';
import 'package:ui/ui.dart';

/// Says that the chat's live updates are down (#1128). Draws nothing while
/// they work, while they are first connecting, and for the first [wait] of an
/// interruption, which most don't outlast.
class ChatStatusLine extends StatefulWidget {
  const ChatStatusLine({required this.live, super.key});

  static const Key lineKey = Key('event_chat.status');

  static const Duration wait = Duration(seconds: 2);

  final ChatLive live;

  @override
  State<ChatStatusLine> createState() => _ChatStatusLineState();
}

class _ChatStatusLineState extends State<ChatStatusLine> {
  Timer? _timer;
  bool _waited = false;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(ChatStatusLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.live != widget.live) _watch();
  }

  void _watch() {
    _timer?.cancel();
    _waited = false;
    if (widget.live != ChatLive.interrupted) return;
    _timer = Timer(ChatStatusLine.wait, () => setState(() => _waited = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final words = switch (widget.live) {
      ChatLive.interrupted when _waited => l10n.eventsChatInterrupted,
      ChatLive.none => l10n.eventsChatNotLive,
      _ => null,
    };
    if (words == null) return const SizedBox.shrink();
    return BgeNoteText(words, textKey: ChatStatusLine.lineKey);
  }
}

/// The words for a reaction of the viewer's own, added or taken back.
String chatReactedWords(
  EventsLocalizations l10n,
  String emoji, {
  required bool on,
}) {
  final name = ChatEmoji.nameOf(l10n, emoji);
  return on ? l10n.eventsChatReacted(name) : l10n.eventsChatUnreacted(name);
}

/// Tells a screen reader, as it changes, that a reaction of the viewer's own
/// was added or taken back (#1437): the press that did it leaves nothing
/// focused that says so.
class ChatReactedAnnouncer extends StatefulWidget {
  const ChatReactedAnnouncer({required this.reacted, super.key});

  /// The last reaction, in words, and how many there were before it here. Null
  /// before the first.
  final ({int count, String words})? reacted;

  @override
  State<ChatReactedAnnouncer> createState() => _ChatReactedAnnouncerState();
}

class _ChatReactedAnnouncerState extends State<ChatReactedAnnouncer> {
  Timer? _timer;
  bool _saying = false;

  @override
  void didUpdateWidget(ChatReactedAnnouncer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reacted?.count == widget.reacted?.count) return;
    _saying = true;
    _timer?.cancel();
    _timer = Timer(ChatAnnouncer.stay, () => setState(() => _saying = false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (widget.reacted) {
    (:final count, :final words) when _saying =>
      // A region of its own for each: one that says the same words again, for
      // another message, is silent.
      LiveErrorRegion(key: ValueKey(count), message: words),
    _ => const SizedBox.shrink(),
  };
}

/// Tells a screen reader how many messages by other people have arrived, and
/// that some of the viewer's weren't sent (#1128). Never what they say. And
/// of the viewer's own reactions, as [ChatReactedAnnouncer] does.
///
/// It gathers arrivals for [gather], so a busy chat is heard as one number
/// and not one message at a time.
class ChatAnnouncer extends StatefulWidget {
  const ChatAnnouncer({
    required this.arrived,
    required this.failed,
    this.reacted,
    super.key,
  });

  static const Duration gather = Duration(seconds: 3);

  /// How long the words stand before they go: long enough to be heard, though
  /// more arrive at once, and gone before the next, since a live region that
  /// says the same words again is silent.
  static const Duration stay = Duration(seconds: 1);

  /// How many have arrived in all: `EventChatState.arrived`.
  final int arrived;

  /// How many messages of the viewer's failed to send and still wait, in
  /// words, or null for none.
  final String? failed;

  /// See [ChatReactedAnnouncer.reacted].
  final ({int count, String words})? reacted;

  @override
  State<ChatAnnouncer> createState() => _ChatAnnouncerState();
}

class _ChatAnnouncerState extends State<ChatAnnouncer> {
  Timer? _timer;

  /// How many of [ChatAnnouncer.arrived] have been said, or were there before.
  late int _said;
  int? _saying;

  @override
  void initState() {
    super.initState();
    // Not where it is declared: that would first run at an update, and take
    // the arrivals the update brings for ones that were there before.
    _said = widget.arrived;
  }

  @override
  void didUpdateWidget(ChatAnnouncer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gather();
  }

  void _gather() {
    if (_timer != null || widget.arrived <= _said) return;
    _timer = Timer(ChatAnnouncer.gather, _say);
  }

  void _say() {
    setState(() {
      _saying = widget.arrived - _said;
      _said = widget.arrived;
    });
    _timer = Timer(ChatAnnouncer.stay, () {
      _timer = null;
      setState(() => _saying = null);
      _gather();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LiveErrorRegion(
          message: switch (_saying) {
            null => null,
            final count => l10n.eventsChatNewMessages(count),
          },
        ),
        LiveErrorRegion(message: widget.failed),
        ChatReactedAnnouncer(reacted: widget.reacted),
      ],
    );
  }
}
