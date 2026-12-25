import 'package:events/l10n/events_localizations.dart';
import 'package:network_interface/network_interface.dart';

/// What was asked of the server (#1128). One code can mean something else to
/// the reader of one than to the sender of another.
enum ChatRequest { read, send, edit, delete, mute, react }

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
            _ => l10n.eventsChatDateNotFound,
          },
          EventChatRefusedException.notAuthor => l10n.eventsChatNotAuthor,
          EventChatRefusedException.deleteNotAllowed =>
            l10n.eventsChatDeleteNotAllowed,
          // After a line about the reaction, "it" would be the reaction.
          EventChatRefusedException.messageNotFound => switch (request) {
            ChatRequest.react => l10n.eventsChatReactMessageNotFound,
            _ => l10n.eventsChatMessageNotFound,
          },
          EventChatRefusedException.messageDeleted => switch (request) {
            ChatRequest.react => l10n.eventsChatReactMessageDeleted,
            _ => l10n.eventsChatMessageDeleted,
          },
          EventChatRefusedException.reactionInvalid =>
            l10n.eventsChatReactionInvalid,
          EventChatRefusedException.tooManyReactions =>
            max == null
                ? l10n.eventsChatTooManyReactionsUnknown
                : l10n.eventsChatTooManyReactions(max),
          EventChatRefusedException.muteNotAllowed =>
            l10n.eventsChatMuteNotAllowed,
          EventChatRefusedException.attendeeNotFound =>
            l10n.eventsChatAttendeeNotFound,
          EventChatRefusedException.attendeeNotMutable =>
            l10n.eventsChatAttendeeNotMutable,
          EventChatRefusedException.muteEndPast => l10n.eventsChatMuteEndPast,
          _ => l10n.eventsChatFailed,
        },
};

/// Why the viewer may not post, or edit what they posted, for the [code] of a
/// write's refusal or of the live topic's state, or null for one that is about
/// neither.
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
  EventChatRefusedException.editNotAllowed => l10n.eventsChatEditNotAllowed,
  _ => null,
};
