import 'package:equatable/equatable.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_topic.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Whether the reader has a chat to read (#1128).
enum ChatAccess {
  /// Nothing has answered yet.
  unknown,
  open,

  /// The chat is turned off.
  off,

  /// The reader may not read it.
  notAllowed,

  /// There is none for this reader to find.
  notFound;

  /// Whether the server refused the reader the chat.
  bool get isClosed => switch (this) {
    off || notAllowed || notFound => true,
    unknown || open => false,
  };
}

/// Where the chat's live topic stands (#1128).
enum ChatLive {
  connecting,
  live,

  /// Down for now: the layer keeps trying.
  interrupted,

  /// There is none to follow. The chat still reads and sends over REST.
  none,
}

/// A message the viewer sent that the server hasn't answered, or failed to
/// send (#1128).
final class PendingChatMessage extends Equatable {
  const PendingChatMessage({
    required this.key,
    required this.body,
    required this.startedAt,
    this.replyTo,
    this.occurrenceId,
    this.failure,
    this.mayBeSent = false,
  });

  /// The `clientRequestId` it is sent with, each time it is.
  final String key;

  /// What was typed.
  final String body;

  /// The message it answers, as that message now reads. It holds no text and
  /// no author while the message isn't among those held, as its text may have
  /// been deleted since.
  final ChatQuote? replyTo;

  /// The date it is tagged with.
  final String? occurrenceId;
  final DateTime startedAt;

  /// Why the last try failed. Null while it waits or is on its way.
  final EventChatException? failure;

  /// Whether a try that failed may still have put it in the chat, as one whose
  /// answer was lost may have.
  final bool mayBeSent;

  PendingChatMessage copyWith({
    ChatQuote? Function()? replyTo,
    String? Function()? occurrenceId,
    EventChatException? Function()? failure,
    bool? mayBeSent,
  }) => PendingChatMessage(
    key: key,
    body: body,
    startedAt: startedAt,
    replyTo: replyTo == null ? this.replyTo : replyTo(),
    occurrenceId: occurrenceId == null ? this.occurrenceId : occurrenceId(),
    failure: failure == null ? this.failure : failure(),
    mayBeSent: mayBeSent ?? this.mayBeSent,
  );

  @override
  List<Object?> get props => [
    key,
    body,
    replyTo,
    occurrenceId,
    startedAt,
    failure,
    mayBeSent,
  ];

  /// Leaves out what was typed.
  @override
  String toString() => 'PendingChatMessage(key: $key, failure: $failure)';
}

/// The state of `EventChatBloc` (#1128).
final class EventChatState extends Equatable {
  const EventChatState({
    this.access = ChatAccess.unknown,
    this.live = ChatLive.none,
    this.timeline = const ChatTimeline.empty(),
    this.pending = const [],
    this.post = const ChatPermission(allowed: true),
    this.moderates = false,
    this.topicState,
    this.occurrenceId,
    this.reading = false,
    this.readingOlder = false,
    this.readFailure,
    this.olderFailure,
    this.restarted = false,
    this.arrived = 0,
  });

  final ChatAccess access;
  final ChatLive live;

  /// The messages held, of [occurrenceId]'s date where there is one.
  final ChatTimeline timeline;

  /// What the viewer sent that isn't in the chat yet, for every date.
  final List<PendingChatMessage> pending;

  /// Whether the viewer may post, as far as anything has said. Allowed until
  /// something says otherwise: the server checks every send.
  final ChatPermission post;

  /// Whether the viewer moderates the chat: the live topic's word, or before
  /// it has one, their role's.
  final bool moderates;

  /// What the live topic says the viewer may do, or null before it has.
  final ChatTopicState? topicState;

  /// The date shown, or null for the whole chat.
  final String? occurrenceId;

  /// Whether the newest messages are being read, or read again.
  final bool reading;

  /// Whether the messages before the oldest held are being read.
  final bool readingOlder;

  /// Why the last of the reads [reading] is about failed. It stays while the
  /// next one runs.
  final EventChatException? readFailure;

  /// Why the last of the reads [readingOlder] is about failed.
  final EventChatException? olderFailure;

  /// Whether too much had been missed to read, so that what is held starts
  /// again from the newest messages.
  final bool restarted;

  /// How many messages by other people have arrived since the chat was first
  /// read. It only grows, and counts each once.
  final int arrived;

  EventChatState copyWith({
    ChatAccess? access,
    ChatLive? live,
    ChatTimeline? timeline,
    List<PendingChatMessage>? pending,
    ChatPermission? post,
    bool? moderates,
    ChatTopicState? Function()? topicState,
    String? Function()? occurrenceId,
    bool? reading,
    bool? readingOlder,
    EventChatException? Function()? readFailure,
    EventChatException? Function()? olderFailure,
    bool? restarted,
    int? arrived,
  }) => EventChatState(
    access: access ?? this.access,
    live: live ?? this.live,
    timeline: timeline ?? this.timeline,
    pending: pending ?? this.pending,
    post: post ?? this.post,
    moderates: moderates ?? this.moderates,
    topicState: topicState == null ? this.topicState : topicState(),
    occurrenceId: occurrenceId == null ? this.occurrenceId : occurrenceId(),
    reading: reading ?? this.reading,
    readingOlder: readingOlder ?? this.readingOlder,
    readFailure: readFailure == null ? this.readFailure : readFailure(),
    olderFailure: olderFailure == null ? this.olderFailure : olderFailure(),
    restarted: restarted ?? this.restarted,
    arrived: arrived ?? this.arrived,
  );

  @override
  List<Object?> get props => [
    access,
    live,
    timeline,
    pending,
    post,
    moderates,
    topicState,
    occurrenceId,
    reading,
    readingOlder,
    readFailure,
    olderFailure,
    restarted,
    arrived,
  ];

  /// Names what is held, and never anyone's words.
  @override
  String toString() =>
      'EventChatState(access: ${access.name}, live: ${live.name}, '
      'timeline: $timeline, pending: $pending, post: $post, '
      'occurrenceId: $occurrenceId, reading: $reading, '
      'readingOlder: $readingOlder, readFailure: $readFailure, '
      'olderFailure: $olderFailure, arrived: $arrived)';
}
