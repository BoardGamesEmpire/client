import 'package:equatable/equatable.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Events of `EventChatBloc` (#1128).
sealed class EventChatEvent extends Equatable {
  const EventChatEvent();

  @override
  List<Object?> get props => [];
}

/// The chat is on screen: follow it, and read its newest messages.
final class EventChatOpened extends EventChatEvent {
  const EventChatOpened();
}

/// The reader wants the messages before the oldest held.
final class EventChatOlderRequested extends EventChatEvent {
  const EventChatOlderRequested();
}

/// The reader asked for the chat again: a refresh, or a Try again.
final class EventChatRefreshed extends EventChatEvent {
  const EventChatRefreshed();
}

/// The reader chose one date's messages, or, with null, the whole chat.
final class EventChatDateChosen extends EventChatEvent {
  const EventChatDateChosen(this.occurrenceId);

  final String? occurrenceId;

  @override
  List<Object?> get props => [occurrenceId];
}

/// The cached event has changed, and the viewer's role on it may have.
final class EventChatRoleHeard extends EventChatEvent {
  const EventChatRoleHeard();
}

/// The viewer sent [draft], tagged with [occurrenceId], or else with the date
/// shown.
final class EventChatSent extends EventChatEvent {
  const EventChatSent(this.draft, {this.replyTo, this.occurrenceId});

  final ChatDraft draft;

  /// The message it answers.
  final ChatQuote? replyTo;

  /// The date it is about, where that isn't the one shown.
  final String? occurrenceId;

  @override
  List<Object?> get props => [draft, replyTo, occurrenceId];

  /// Leaves out what was typed.
  @override
  String toString() => 'EventChatSent(replyTo: ${replyTo?.id})';
}

/// The viewer asked for a failed message to be sent again.
final class EventChatSendRetried extends EventChatEvent {
  const EventChatSendRetried(this.key);

  /// Its `PendingChatMessage.key`.
  final String key;

  @override
  List<Object?> get props => [key];
}

/// The viewer gave up a failed message.
final class EventChatSendDiscarded extends EventChatEvent {
  const EventChatSendDiscarded(this.key);

  /// Its `PendingChatMessage.key`.
  final String key;

  @override
  List<Object?> get props => [key];
}

/// The viewer changed the text of their message [id] to [body], Markdown.
final class EventChatEdited extends EventChatEvent {
  const EventChatEdited(this.id, this.body);

  final String id;
  final String body;

  @override
  List<Object?> get props => [id, body];

  /// Leaves out what was typed.
  @override
  String toString() => 'EventChatEdited($id)';
}

/// The viewer deleted the message [id], theirs or, as a moderator, anyone's.
final class EventChatDeleted extends EventChatEvent {
  const EventChatDeleted(this.id);

  final String id;

  @override
  List<Object?> get props => [id];
}

/// The viewer added their reaction with [emoji] to the message
/// [messageId], or, where not [on], took it back (#1437).
final class EventChatReactionToggled extends EventChatEvent {
  const EventChatReactionToggled(
    this.messageId,
    this.emoji, {
    required this.on,
  });

  final String messageId;
  final String emoji;
  final bool on;

  @override
  List<Object?> get props => [messageId, emoji, on];

  /// Leaves out what they reacted with.
  @override
  String toString() => 'EventChatReactionToggled($messageId, on: $on)';
}

/// The viewer typed in a new message, which those following the chat may be
/// told of (#1438). It holds nothing of what was typed.
final class EventChatTyped extends EventChatEvent {
  const EventChatTyped();
}

/// The viewer has read why a write failed, or gave the write up.
final class EventChatWriteFailureDismissed extends EventChatEvent {
  const EventChatWriteFailureDismissed();
}

// The rest are how the bloc's own subscription and timers reach its handlers.

/// The live topic said [heard], or ended, with null.
///
/// [follow] is the subscription it came from: one the bloc has let go of can
/// still have events queued.
final class EventChatLiveHeard extends EventChatEvent {
  const EventChatLiveHeard(this.heard, {required this.follow});

  final LiveTopicEvent? heard;
  final Object follow;

  @override
  List<Object?> get props => [heard, follow];
}

/// Messages have been missing between two held for long enough to read them.
final class EventChatGapDue extends EventChatEvent {
  const EventChatGapDue();
}

/// The frame numbered [heard] has shown [userId] as typing for long enough.
final class EventChatTypingEnded extends EventChatEvent {
  const EventChatTypingEnded(this.userId, this.heard);

  final String userId;

  /// A later frame of theirs has another number, and this one then ends
  /// nothing.
  final int heard;

  @override
  List<Object?> get props => [userId, heard];

  /// Without [userId]: Equatable prints its `props` in debug builds.
  @override
  String toString() => 'EventChatTypingEnded($heard)';
}

/// A step of the wait for a host mute's end is over.
final class EventChatMuteStepDue extends EventChatEvent {
  const EventChatMuteStepDue();
}
