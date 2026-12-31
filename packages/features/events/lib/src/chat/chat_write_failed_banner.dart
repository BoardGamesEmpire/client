import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_chat_failure.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_refusal_copy.dart';
import 'package:flutter/widgets.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

/// Why an edit, a delete or a reaction wasn't made, or may not have been
/// (#1128).
class ChatWriteFailedBanner extends StatelessWidget {
  const ChatWriteFailedBanner({
    required this.failure,
    required this.announce,
    this.action,
    super.key,
  });

  final ChatWriteFailure failure;

  /// False where a screen reader has been told of [failure] already.
  final bool announce;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final ChatWriteFailure(:write, :exception) = failure;
    final reason = chatRefusalCopy(
      l10n,
      exception,
      request: switch (write) {
        ChatWrite.edit => ChatRequest.edit,
        ChatWrite.delete => ChatRequest.delete,
        ChatWrite.react || ChatWrite.unreact => ChatRequest.react,
      },
    );
    final maybe = chatMayBeDone(exception);
    return BgeInlineBanner(
      tone: exception is EventChatRefusedException
          ? BgeBannerTone.warning
          : BgeBannerTone.error,
      message: switch (write) {
        ChatWrite.edit when maybe => l10n.eventsChatEditMaybeFailed(reason),
        ChatWrite.edit => l10n.eventsChatEditFailed(reason),
        ChatWrite.delete when maybe => l10n.eventsChatDeleteMaybeFailed(reason),
        ChatWrite.delete => l10n.eventsChatDeleteFailed(reason),
        ChatWrite.react when maybe => l10n.eventsChatReactMaybeFailed(reason),
        ChatWrite.react => l10n.eventsChatReactFailed(reason),
        ChatWrite.unreact when maybe => l10n.eventsChatUnreactMaybeFailed(
          reason,
        ),
        ChatWrite.unreact => l10n.eventsChatUnreactFailed(reason),
      },
      announce: announce,
      action: action,
      // The field is under it.
      stackOnPhones: false,
    );
  }
}
