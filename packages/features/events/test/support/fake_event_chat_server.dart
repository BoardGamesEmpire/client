import 'dart:async';
import 'dart:math';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// One read of a chat's messages, as it was asked for.
typedef ChatRead = ({int? before, int? after, String? occurrenceId, int limit});

/// One send, as it was asked for.
typedef ChatSend = ({
  String body,
  String key,
  String? replyToId,
  String? occurrenceId,
});

/// One edit, or with a null body one delete, as it was asked for.
typedef ChatChange = ({String id, String? body});

/// One reaction added, or taken back, as it was asked for (#1437).
typedef ChatReacted = ({String id, String emoji, bool on});

/// One mute, as it was asked for.
typedef ChatMuteAsked = ({String attendeeId, DateTime? until});

/// One read of the list of chats, as it was asked for (#1441).
typedef ChatListRead = ({int page, int limit, bool includeArchived});

/// The server's side of one event's chat (#1128). It holds the messages, and
/// answers as the backend does.
///
/// Each write tells [onFrame] of its frame.
class FakeEventChatServer implements EventChatRemoteDataSource {
  FakeEventChatServer({this.eventId = 'e1', this.viewer = me});

  static const me = ChatAuthor(id: 'me', username: 'me', displayName: 'Mei');
  static const ada = ChatAuthor(
    id: 'ada',
    username: 'ada',
    displayName: 'Ada',
  );
  static const bo = ChatAuthor(id: 'bo', username: 'bo');
  static final DateTime start = DateTime.utc(2026, 12, 20, 10);

  final String eventId;

  /// Whose session writes.
  final ChatAuthor viewer;

  void Function(LiveTopicFrame frame)? onFrame;

  /// What the server makes of the text of an edit, or null for as it is.
  String Function(String body)? onStore;

  /// Told of a message as it was before each edit and delete.
  void Function(ChatMessage before)? onChange;

  /// Every message as it now stands, by sequence.
  final List<ChatMessage> rows = [];

  final List<ChatRead> reads = [];
  final List<ChatSend> sends = [];
  final List<ChatChange> changes = [];

  final List<ChatReacted> reacted = [];

  /// How far [viewer] has read (#1439).
  int readPosition = 0;

  /// The sequences marked as read, as they were asked for.
  final List<int> marks = [];

  /// What the next marks throw instead of answering. A null answers.
  final List<Object?> markErrors = [];

  /// Holds each mark until it completes, before the server has it.
  Future<void> Function()? holdMark;

  /// The sequences it keeps from [viewer], in the history and in the count.
  final Set<int> withheld = {};

  /// Whether it serves reactions. An older server's messages carry none.
  bool servesReactions = true;

  /// The most different emoji on one message.
  static const int maxReactions = 20;

  /// Whether [viewer] may delete anyone's message.
  bool moderates = false;

  /// What the next reads, the next sends, the next edits and deletes, and the
  /// next reactions, throw instead of answering. A null answers.
  final List<Object?> readErrors = [];
  final List<Object?> sendErrors = [];
  final List<Object?> changeErrors = [];
  final List<Object?> reactionErrors = [];

  /// The host mutes that hold, newest first.
  final List<ChatMute> mutes = [];

  /// How often the mutes were read, and the mutes and unmutes asked for.
  int muteReads = 0;
  final List<ChatMuteAsked> muted = [];
  final List<String> unmuted = [];

  /// What the next requests about mutes throw instead of answering.
  final List<Object?> muteErrors = [];

  /// What every read, and every send, throws until it is null again.
  Object? readsRefused;
  Object? sendsRefused;

  /// Writes made whose answer never comes.
  int lostAnswers = 0;

  /// The chats the user takes part in, in any order (#1441).
  final List<ChatListEntry> chats = [];

  /// The reads of that list, and what the next throw instead of answering. A
  /// null answers.
  final List<ChatListRead> chatReads = [];
  final List<Object?> chatListErrors = [];

  /// Holds each read of the list until it completes. The answer is what the
  /// server had when the request arrived.
  Future<void> Function()? holdChats;

  /// Holds each answer until it completes. The answer is what the server had
  /// when the request arrived.
  Future<void> Function()? hold;

  /// Holds each send until it completes, before the server has it: no message
  /// is written, and no frame goes out.
  Future<void> Function()? holdSend;

  /// Holds each reaction until it completes, before the server has it.
  Future<void> Function()? holdReaction;

  /// Holds each edit and delete until it completes, before the server has it.
  Future<void> Function()? holdChange;

  Future<T> _answer<T>(T value) async {
    await hold?.call();
    return value;
  }

  Future<Never> _fail(Object error) async {
    await hold?.call();
    // Whatever a test scripts, errors the source doesn't document included.
    // ignore: only_throw_errors
    throw error;
  }

  @override
  Future<ChatPage> fetchMessages(
    String eventId, {
    int? before,
    int? after,
    String? occurrenceId,
    int limit = 50,
  }) {
    reads.add((
      before: before,
      after: after,
      occurrenceId: occurrenceId,
      limit: limit,
    ));
    final error = readErrors.isEmpty ? null : readErrors.removeAt(0);
    if (readsRefused ?? error case final error?) return _fail(error);

    final matching = [
      for (final row in rows)
        if (!withheld.contains(row.sequence) &&
            (before == null || row.sequence < before) &&
            (after == null || row.sequence > after) &&
            (occurrenceId == null || row.occurrence?.id == occurrenceId))
          row,
    ];
    final ordered = after == null ? matching.reversed.toList() : matching;
    return _answer((
      messages: ordered.take(limit).toList(),
      hasMore: ordered.length > limit,
    ));
  }

  @override
  Future<ChatMessage> send(
    String eventId, {
    required String body,
    required String clientRequestId,
    String? replyToId,
    String? occurrenceId,
  }) async {
    sends.add((
      body: body,
      key: clientRequestId,
      replyToId: replyToId,
      occurrenceId: occurrenceId,
    ));
    if (holdSend case final hold?) await hold();
    final error = sendErrors.isEmpty ? null : sendErrors.removeAt(0);
    if (sendsRefused ?? error case final error?) return _fail(error);

    final already = rows
        .where((row) => row.clientRequestId == clientRequestId)
        .firstOrNull;
    final sent =
        already ??
        post(
          body,
          by: viewer,
          key: clientRequestId,
          replyTo: replyToId,
          date: occurrenceId,
        );
    return _written(sent);
  }

  Future<ChatMessage> _written(ChatMessage message) {
    if (lostAnswers > 0) {
      lostAnswers--;
      return _fail(const EventChatTransientException('lost'));
    }
    return _answer(message);
  }

  @override
  Future<ChatMessage> edit(
    String eventId,
    String messageId, {
    required String body,
  }) async {
    changes.add((id: messageId, body: body));
    final error = changeErrors.isEmpty ? null : changeErrors.removeAt(0);
    if (holdChange case final hold?) await hold();
    if (error != null) return _fail(error);

    final row = rows.where((row) => row.id == messageId).firstOrNull;
    if (row == null) return _refuse(404, 'EVENT_CHAT_MESSAGE_NOT_FOUND');
    if (row.author?.id != viewer.id) {
      return _refuse(403, 'EVENT_CHAT_NOT_AUTHOR');
    }
    if (row.isDeleted) return _refuse(409, 'EVENT_CHAT_MESSAGE_DELETED');
    final stored = onStore?.call(body) ?? body;
    return _written(row.body == stored ? row : rewrite(row.sequence, stored));
  }

  @override
  Future<ChatMessage> delete(String eventId, String messageId) async {
    changes.add((id: messageId, body: null));
    final error = changeErrors.isEmpty ? null : changeErrors.removeAt(0);
    if (holdChange case final hold?) await hold();
    if (error != null) return _fail(error);

    final row = rows.where((row) => row.id == messageId).firstOrNull;
    if (row == null) return _refuse(404, 'EVENT_CHAT_MESSAGE_NOT_FOUND');
    if (!moderates && row.author?.id != viewer.id) {
      return _refuse(403, 'EVENT_CHAT_DELETE_NOT_ALLOWED');
    }
    return _written(row.isDeleted ? row : remove(row.sequence));
  }

  @override
  Future<ChatMessage> react(String eventId, String messageId, String emoji) =>
      _reacting(messageId, emoji, on: true);

  @override
  Future<ChatMessage> unreact(String eventId, String messageId, String emoji) =>
      _reacting(messageId, emoji, on: false);

  Future<ChatMessage> _reacting(
    String messageId,
    String emoji, {
    required bool on,
  }) async {
    reacted.add((id: messageId, emoji: emoji, on: on));
    final error = reactionErrors.isEmpty ? null : reactionErrors.removeAt(0);
    if (holdReaction case final hold?) await hold();
    if (error != null) return _fail(error);

    final row = rows.where((row) => row.id == messageId).firstOrNull;
    if (row == null) return _refuse(404, 'EVENT_CHAT_MESSAGE_NOT_FOUND');
    final reactions = row.reactions ?? const [];
    final here = reactions.where((each) => each.emoji == emoji).firstOrNull;
    if (on && !(here?.userIds.contains(viewer.id) ?? false)) {
      if (row.isDeleted) return _refuse(409, 'EVENT_CHAT_MESSAGE_DELETED');
      if (here == null && reactions.length >= maxReactions) {
        return _refuse(409, 'EVENT_CHAT_TOO_MANY_REACTIONS', max: maxReactions);
      }
    }
    return _written(reactAs(row.sequence, viewer.id, emoji, on: on));
  }

  @override
  Future<ChatStanding> markRead(String eventId, int sequence) async {
    marks.add(sequence);
    final error = markErrors.isEmpty ? null : markErrors.removeAt(0);
    if (holdMark case final hold?) await hold();
    if (error != null) return _fail(error);

    final newest = rows.lastOrNull?.sequence ?? 0;
    readPosition = max(readPosition, min(sequence, newest));
    return _answer(standing);
  }

  /// Where [viewer] stands now.
  ChatStanding get standing => ChatStanding(
    lastReadSequence: readPosition,
    unreadCount: rows
        .where(
          (row) =>
              row.sequence > readPosition &&
              !row.isDeleted &&
              row.author?.id != viewer.id &&
              !withheld.contains(row.sequence),
        )
        .length,
  );

  @override
  Future<List<ChatMute>> fetchMutes(String eventId) {
    muteReads++;
    return _aboutMutes(() => List.of(mutes));
  }

  @override
  Future<ChatMute> mute(String eventId, String attendeeId, {DateTime? until}) {
    muted.add((attendeeId: attendeeId, until: until));
    return _aboutMutes(() => muteOf(attendeeId, until: until));
  }

  @override
  Future<void> unmute(String eventId, String attendeeId) {
    unmuted.add(attendeeId);
    return _aboutMutes(
      () => mutes.removeWhere((mute) => mute.attendeeId == attendeeId),
    );
  }

  @override
  Future<PaginatedResult<ChatListEntry>> fetchChats({
    int page = 1,
    int limit = 25,
    bool includeArchived = false,
  }) async {
    chatReads.add((
      page: page,
      limit: limit,
      includeArchived: includeArchived,
    ));
    final error = chatListErrors.isEmpty ? null : chatListErrors.removeAt(0);
    // The latest message first, then the event's id, as the server orders them.
    final listed =
        [
          for (final chat in chats)
            if (includeArchived || chat.archivedAt == null) chat,
        ]..sort((a, b) {
          final byMessage = b.lastMessageAt.compareTo(a.lastMessageAt);
          return byMessage != 0 ? byMessage : b.eventId.compareTo(a.eventId);
        });
    final skipped = (page - 1) * limit;
    final answer = PaginatedResult(
      items: listed.skip(skipped).take(limit).toList(),
      meta: PaginationMeta(
        page: page,
        limit: limit,
        total: listed.length,
        totalPages: (listed.length / limit).ceil(),
        hasMore: skipped + limit < listed.length,
      ),
    );
    if (holdChats case final hold?) await hold();
    if (error != null) return _fail(error);
    return _answer(answer);
  }

  Future<T> _aboutMutes<T>(T Function() answer) {
    final error = muteErrors.isEmpty ? null : muteErrors.removeAt(0);
    return error == null ? _answer(answer()) : _fail(error);
  }

  /// Mutes the attendee `att-<user id>`, and answers the mute.
  ChatMute muteOf(String attendeeId, {DateTime? until}) {
    final id = attendeeId.substring('att-'.length);
    final mute = ChatMute(
      attendeeId: attendeeId,
      mutedAt: start,
      mutedUntil: until,
      user: ChatAuthor(id: id, username: id),
    );
    mutes
      ..removeWhere((each) => each.attendeeId == attendeeId)
      ..insert(0, mute);
    return mute;
  }

  Future<Never> _refuse(int status, String code, {int? max}) => _fail(
    EventChatRefusedException(
      'refused',
      statusCode: status,
      code: code,
      max: max,
    ),
  );

  /// Writes a message, and answers it.
  ChatMessage post(
    String body, {
    ChatAuthor? by = ada,
    String? key,
    String? replyTo,
    String? date,
    bool frame = true,
    DateTime? at,
  }) {
    final sequence = rows.length + 1;
    final message = ChatMessage(
      id: 'm$sequence',
      eventId: eventId,
      sequence: sequence,
      revision: 1,
      body: body,
      author: by,
      replyTo: replyTo == null ? null : _quoteOf(replyTo),
      occurrence: date == null
          ? null
          : ChatOccurrenceTag(id: date, label: date, removed: false),
      mentions: const [],
      reactions: servesReactions ? const [] : null,
      clientRequestId: key,
      createdAt: at ?? start.add(Duration(minutes: sequence)),
    );
    rows.add(message);
    if (frame) _publish('chat:message_created', message);
    return message;
  }

  /// Writes [count] messages with no frame for any.
  void fill(int count, {ChatAuthor? by = ada, String? date}) {
    for (var i = 0; i < count; i++) {
      post('text ${rows.length + 1}', by: by, date: date, frame: false);
    }
  }

  /// Edits a message, whoever wrote it, and answers it.
  ChatMessage rewrite(int sequence, String body, {bool frame = true}) =>
      _change(
        rows[sequence - 1].copyWith(
          body: body,
          editedAt: start.add(const Duration(days: 1)),
        ),
        'chat:message_edited',
        frame: frame,
      );

  /// Adds or takes back a reaction, whoever's it is, and answers the message.
  /// Where it changes nothing there is no new revision, and no frame.
  ChatMessage reactAs(
    int sequence,
    String userId,
    String emoji, {
    bool on = true,
    bool frame = true,
  }) {
    final row = rows[sequence - 1];
    final held = row.reactions ?? const <ChatReaction>[];
    final has = held.any(
      (each) => each.emoji == emoji && each.userIds.contains(userId),
    );
    if (has == on) return row;
    final others = [
      for (final each in held)
        if (each.emoji != emoji)
          each
        else if (on)
          each.copyWith(userIds: [...each.userIds, userId])
        else if (each.userIds.length > 1)
          each.copyWith(
            userIds: [...each.userIds]..remove(userId),
          ),
    ];
    return _change(
      row.copyWith(
        reactions: [
          ...others,
          if (on && !held.any((each) => each.emoji == emoji))
            ChatReaction(emoji: emoji, userIds: [userId]),
        ],
      ),
      'chat:reaction_changed',
      frame: frame,
    );
  }

  /// Deletes a message, whoever wrote it, and answers what is left.
  ChatMessage remove(int sequence, {bool frame = true}) => _change(
    rows[sequence - 1].copyWith(
      body: null,
      mentions: const [],
      reactions: rows[sequence - 1].reactions == null ? null : const [],
      deletedAt: start.add(const Duration(days: 1)),
    ),
    'chat:message_deleted',
    frame: frame,
  );

  ChatMessage _change(ChatMessage next, String event, {required bool frame}) {
    final changed = next.copyWith(revision: next.revision + 1);
    final before = rows[changed.sequence - 1];
    if (before.body != changed.body) onChange?.call(before);
    rows[changed.sequence - 1] = changed;
    for (final (index, row) in rows.indexed) {
      if (row.replyTo?.id == changed.id) {
        rows[index] = row.copyWith(replyTo: _quoteOf(changed.id));
      }
    }
    if (frame) _publish(event, changed);
    return changed;
  }

  ChatQuote _quoteOf(String id) {
    final row = rows.firstWhere((row) => row.id == id);
    return ChatQuote(
      id: row.id,
      sequence: row.sequence,
      revision: row.revision,
      body: row.body,
      author: row.author,
      deletedAt: row.deletedAt,
    );
  }

  void _publish(String event, ChatMessage message) =>
      onFrame?.call(chatFrame(event, message));
}

/// The frame [event] of [message], as `LiveTopics` hands it over.
LiveTopicFrame chatFrame(String event, ChatMessage message) =>
    LiveTopicFrame(event: event, data: chatMessageJson(message));

/// [message] as the server writes it.
Map<String, Object?> chatMessageJson(ChatMessage message) => {
  'id': message.id,
  'eventId': message.eventId,
  'sequence': message.sequence,
  'revision': message.revision,
  'body': message.body,
  'author': _authorJson(message.author),
  'replyTo': switch (message.replyTo) {
    null => null,
    final quote => {
      'id': quote.id,
      'sequence': quote.sequence,
      'revision': quote.revision,
      'body': quote.body,
      'author': _authorJson(quote.author),
      'deletedAt': quote.deletedAt?.toIso8601String(),
    },
  },
  'occurrence': switch (message.occurrence) {
    null => null,
    final tag => {
      'id': tag.id,
      'label': tag.label,
      'startDate': tag.startDate?.toIso8601String(),
      'removed': tag.removed,
    },
  },
  'mentions': [
    for (final mention in message.mentions)
      {
        'userId': mention.userId,
        'username': mention.username,
        'displayName': mention.displayName,
      },
  ],
  if (message.reactions case final reactions?)
    'reactions': [
      for (final reaction in reactions)
        {'emoji': reaction.emoji, 'userIds': reaction.userIds},
    ],
  'clientRequestId': message.clientRequestId,
  'createdAt': message.createdAt.toIso8601String(),
  'editedAt': message.editedAt?.toIso8601String(),
  'deletedAt': message.deletedAt?.toIso8601String(),
};

Map<String, Object?>? _authorJson(ChatAuthor? author) => author == null
    ? null
    : {
        'id': author.id,
        'username': author.username,
        'displayName': author.displayName,
        'avatarUrl': author.avatarUrl,
      };

/// The state a join and `topic:state` carry.
Map<String, Object?> chatTopicJson({
  String? postRefusal,
  String? editRefusal,
  DateTime? mutedUntil,
  bool mayDeleteOwn = true,
  bool moderates = false,
}) {
  Map<String, Object?> permission(String? refusal) => refusal == null
      ? {'allowed': true}
      : {
          'allowed': false,
          'refusal': refusal,
          'mutedUntil': mutedUntil?.toIso8601String(),
        };
  return {
    'post': permission(postRefusal),
    'edit': permission(editRefusal ?? postRefusal),
    'mayDeleteOwn': mayDeleteOwn,
    'moderates': moderates,
  };
}
