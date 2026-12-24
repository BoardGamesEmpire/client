/// Whose answer to the invite lets them read, or post in, an event's chat
/// (#1179). Hosts, co-hosts and event moderators may always do both.
///
/// Mirrors the backend's `EventChatAccess` enum
/// (`prisma/models/event/event-policy.prisma` in
/// `board-games-empire-backend`). Declared widest first, so each level admits
/// no more answers than the one before it.
enum EventChatAccess {
  /// Everyone on the event's list, answered or not.
  allAttendees,

  /// Anyone who has answered the invite, whatever the answer.
  responded,

  /// Anyone going, or who may go.
  maybeOrAttending,

  /// Anyone going.
  attending,

  /// A name this client does not know. Never sent.
  unknown;

  /// Resolves the backend's enum name, degrading to [unknown] for a name this
  /// client does not know rather than failing the whole row.
  static EventChatAccess fromWire(String name) => switch (name) {
    'AllAttendees' => EventChatAccess.allAttendees,
    'Responded' => EventChatAccess.responded,
    'MaybeOrAttending' => EventChatAccess.maybeOrAttending,
    'Attending' => EventChatAccess.attending,
    _ => EventChatAccess.unknown,
  };

  /// The backend's enum name. [unknown] has none: it stands for a name this
  /// client could not read, so it is never sent.
  String toWire() => switch (this) {
    EventChatAccess.allAttendees => 'AllAttendees',
    EventChatAccess.responded => 'Responded',
    EventChatAccess.maybeOrAttending => 'MaybeOrAttending',
    EventChatAccess.attending => 'Attending',
    EventChatAccess.unknown => throw StateError(
      'EventChatAccess.unknown has no wire name',
    ),
  };

  /// Whether this level admits more than [other] does. An [unknown] level,
  /// on either side, is never compared as wider: what it admits is not known.
  bool isWiderThan(EventChatAccess other) =>
      this != EventChatAccess.unknown &&
      other != EventChatAccess.unknown &&
      index < other.index;
}
