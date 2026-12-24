import 'package:events/l10n/events_localizations.dart';
import 'package:network_interface/network_interface.dart';

/// What was asked of the server (#1128). One code can mean something else to
/// the reader of one than to the sender of another.
enum ChatRequest { read, send }

/// Why the [request] that ended in [e] was refused, or failed, as a sentence
/// (#1128): the one place a code of the event chat's becomes words.
String chatRefusalCopy(
  EventsLocalizations l10n,
  EventChatException e, {
  required ChatRequest request,
}) => switch (e) {
  EventChatTransientException() => l10n.eventsChatUnreachable,
  EventChatPermanentException() => l10n.eventsChatFailed,
  EventChatRefusedException(:final code, :final max) =>
    chatPostingRefusal(l10n, code) ??
        switch (code) {
          EventChatRefusedException.off => l10n.eventsChatOff,
          EventChatRefusedException.readNotAllowed ||
          EventChatRefusedException.userRequired => l10n.eventsChatNotAllowed,
          EventChatRefusedException.notFound => l10n.eventsChatNotFound,
          EventChatRefusedException.messageEmpty => l10n.eventsChatMessageEmpty,
          EventChatRefusedException.tooManyMentions =>
            max == null
                ? l10n.eventsChatTooManyMentionsUnknown
                : l10n.eventsChatTooManyMentions(max),
          EventChatRefusedException.replyNotFound =>
            l10n.eventsChatReplyNotFound,
          EventChatRefusedException.occurrenceNotFound => switch (request) {
            ChatRequest.read => l10n.eventsChatReadDateNotFound,
            ChatRequest.send => l10n.eventsChatDateNotFound,
          },
          _ => l10n.eventsChatFailed,
        },
};

/// Why the viewer may not post, for the [code] of a send's refusal or of the
/// live topic's state, or null for one that isn't about posting.
///
/// [until] is when a host mute ends, in words, where that is known.
String? chatPostingRefusal(
  EventsLocalizations l10n,
  String? code, {
  String? until,
}) => switch (code) {
  EventChatRefusedException.muted =>
    until == null ? l10n.eventsChatMuted : l10n.eventsChatMutedUntil(until),
  EventChatRefusedException.readOnly => l10n.eventsChatReadOnly,
  EventChatRefusedException.postNotAllowed => l10n.eventsChatPostNotAllowed,
  _ => null,
};
