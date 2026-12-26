import 'package:models/domain.dart';

import 'package:network_interface/src/paginated_result.dart';
import 'package:network_interface/src/remote_failure.dart';

/// A page of an event chat's history. `hasMore` is about the direction the
/// page was read in.
typedef ChatPage = ({List<ChatMessage> messages, bool hasMore});

/// Remote data source for one event chat's messages, how far the user has read
/// them, and the host mutes in it (#1128), and for the list of the chats the
/// user takes part in (#1441). Online-only: nothing here stores anything on the
/// device.
///
/// Implementations run over a **per-server** authenticated transport.
///
/// ## Wire contract
///
/// Backend `libs/api/event/src/lib/chat`, under the `api` global prefix:
///
/// | Method | Path | Answer |
/// |---|---|---|
/// | [fetchMessages] | `GET /api/events/:eventId/chat/messages` | `{ messages, pagination: { hasMore, limit } }` |
/// | [send] | `POST /api/events/:eventId/chat/messages` | `{ message, chatMessage }` |
/// | [edit] | `PATCH /api/events/:eventId/chat/messages/:messageId` | `{ message, chatMessage }` |
/// | [delete] | `DELETE /api/events/:eventId/chat/messages/:messageId` | `{ message, chatMessage }` |
/// | [react] | `PUT /api/events/:eventId/chat/messages/:messageId/reactions/:emoji` | `{ message, chatMessage }` |
/// | [unreact] | `DELETE /api/events/:eventId/chat/messages/:messageId/reactions/:emoji` | `{ message, chatMessage }` |
/// | [markRead] | `PUT /api/events/:eventId/chat/read-position` | `{ message, chat: { lastReadSequence, unreadCount } }` |
/// | [fetchMutes] | `GET /api/events/:eventId/chat/mutes` | `{ mutes }` |
/// | [mute] | `PUT /api/events/:eventId/chat/mutes/:attendeeId` | `{ message, mute }` |
/// | [unmute] | `DELETE /api/events/:eventId/chat/mutes/:attendeeId` | `{ message }` |
/// | [fetchChats] | `GET /api/event-chats?page&limit&includeArchived` | `{ chats, pagination }` |
///
/// ## Failure classification
///
/// Every transport failure is wrapped as an [EventChatException]:
///
/// - [EventChatRefusedException]: a 400, 403, 404 or 409 carrying the API's
///   error envelope and a `code` starting `EVENT_CHAT_`.
/// - [EventChatTransientException]: no response, 401, 407, 408, 429, every
///   5xx, a 409 saying `retryable: true`, a 403 without the envelope, and a
///   404 with no such code, which a server without the route also answers.
/// - [EventChatPermanentException]: any other 4xx, and a 2xx whose body can't
///   be read.
///
/// A call that cannot produce a valid request throws [ArgumentError]
/// unwrapped. No error or exception here carries a message's text, or the
/// emoji of a reaction, in what it prints.
abstract interface class EventChatRemoteDataSource {
  /// The most messages, or chats, one page holds.
  static const int maxPageSize = 100;

  /// The most characters a message may be sent with, counted the server's way:
  /// see `serverStringLength`.
  static const int maxBodyLength = 4000;

  /// A page of [eventId]'s chat: the newest messages, newest first, with no
  /// cursor; those before the sequence [before], newest first; or those after
  /// [after], oldest first. [occurrenceId] keeps the messages sent from that
  /// date.
  Future<ChatPage> fetchMessages(
    String eventId, {
    int? before,
    int? after,
    String? occurrenceId,
    int limit = 50,
  });

  /// Sends [body], Markdown. A repeat with the same [clientRequestId] answers
  /// the message already sent, and sends nothing.
  Future<ChatMessage> send(
    String eventId, {
    required String body,
    required String clientRequestId,
    String? replyToId,
    String? occurrenceId,
  });

  /// Replaces the text of the caller's own message with [body], Markdown, and
  /// answers the message as it then stands. Sending the text it already has
  /// changes nothing, so a repeat is safe.
  Future<ChatMessage> edit(
    String eventId,
    String messageId, {
    required String body,
  });

  /// Deletes a message, and answers what is left of it: no text, and when it
  /// was deleted. A repeat answers the same.
  Future<ChatMessage> delete(String eventId, String messageId);

  /// Adds the caller's reaction with [emoji] to a message, and answers the
  /// message as it then stands (#1437). The caller may have several on one.
  ///
  /// The server stores one form of each emoji, so the one it answers with can
  /// differ from the one sent. A reaction the caller already has is no
  /// failure, so a repeat is safe.
  Future<ChatMessage> react(String eventId, String messageId, String emoji);

  /// Takes back the caller's own reaction with [emoji], and answers the
  /// message. One that isn't there is no failure, so a repeat is safe.
  Future<ChatMessage> unreact(String eventId, String messageId, String emoji);

  /// Marks the chat read up to [sequence], the highest the user has seen, and
  /// answers where they then stand (#1439). The read position never moves
  /// back, so a repeat or a late request is safe. The server allows 60 a minute
  /// for each user.
  Future<ChatStanding> markRead(String eventId, int sequence);

  /// The host mutes that hold now, newest first. Like [mute] and [unmute],
  /// only for someone who moderates the chat.
  Future<List<ChatMute>> fetchMutes(String eventId);

  /// Mutes an attendee until [until], or until a host lifts it, and answers
  /// the mute as it stands. On someone who is muted it moves the end alone,
  /// so a repeat is safe.
  ///
  /// [attendeeId] is the person's row on the event, not their user id.
  Future<ChatMute> mute(String eventId, String attendeeId, {DateTime? until});

  /// Lifts an attendee's host mute. One that isn't there is no failure, so a
  /// repeat is safe.
  Future<void> unmute(String eventId, String attendeeId);

  /// A page of the event chats the user takes part in, the one with the latest
  /// message first (#1441). A chat nobody has sent a message in is left out.
  /// An archived event's is listed only with [includeArchived]; a cancelled
  /// event's always is.
  ///
  /// [page] is 1-based and [limit] is at most [maxPageSize].
  Future<PaginatedResult<ChatListEntry>> fetchChats({
    int page = 1,
    int limit = 25,
    bool includeArchived = false,
  });
}

/// Why an event chat request failed (#1128).
sealed class EventChatException implements RemoteFailure {
  const EventChatException(this.message, {this.statusCode, this.cause});

  /// A description for logs, written by this client. Never shown to the user,
  /// and never holds a message's text.
  final String message;

  @override
  final int? statusCode;

  /// The underlying error, when there was one. It can hold the request or the
  /// response, text included, so [toString] leaves it out.
  final Object? cause;

  @override
  RemoteFailureKind get kind => remoteFailureKind(
    statusCode: statusCode,
    transient: this is EventChatTransientException,
  );

  @override
  String toString() =>
      // toString names the concrete subclass, so it needs the runtime type.
      // ignore: no_runtimetype_tostring
      '$runtimeType(message: $message, statusCode: $statusCode)';
}

/// The request got no answer that says anything about it. Trying again later
/// may work.
final class EventChatTransientException extends EventChatException {
  const EventChatTransientException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The server refused the request in a way the contract doesn't describe, or
/// answered one the client can't read. Sending it again won't change that.
final class EventChatPermanentException extends EventChatException {
  const EventChatPermanentException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The chat refused the request, saying why with a [code].
final class EventChatRefusedException extends EventChatException {
  const EventChatRefusedException(
    super.message, {
    required int super.statusCode,
    this.code,
    this.mutedUntil,
    this.max,
    super.cause,
  });

  /// The chat is turned off.
  static const String off = 'EVENT_CHAT_OFF';

  /// The reader may not read the chat.
  static const String readNotAllowed = 'EVENT_CHAT_READ_NOT_ALLOWED';

  /// The caller isn't a user signed in as themself.
  static const String userRequired = 'EVENT_CHAT_USER_REQUIRED';

  /// There is no such chat for this reader to find.
  static const String notFound = 'EVENT_CHAT_NOT_FOUND';

  /// The event is cancelled or archived.
  static const String readOnly = 'EVENT_CHAT_READ_ONLY';

  /// The reader's role or answer doesn't let them post.
  static const String postNotAllowed = 'EVENT_CHAT_POST_NOT_ALLOWED';

  /// The reader is under a host mute, until [mutedUntil].
  static const String muted = 'EVENT_CHAT_MUTED';

  /// Nothing of the text can be shown.
  static const String messageEmpty = 'EVENT_CHAT_MESSAGE_EMPTY';

  /// More than [max] people are mentioned.
  static const String tooManyMentions = 'EVENT_CHAT_TOO_MANY_MENTIONS';

  /// The message replied to isn't in this chat, or can't be read.
  static const String replyNotFound = 'EVENT_CHAT_REPLY_NOT_FOUND';

  /// The date sent from isn't one of the event's.
  static const String occurrenceNotFound = 'EVENT_CHAT_OCCURRENCE_NOT_FOUND';

  /// The caller's role on the event doesn't let them edit their messages.
  static const String editNotAllowed = 'EVENT_CHAT_EDIT_NOT_ALLOWED';

  /// The message to edit is someone else's.
  static const String notAuthor = 'EVENT_CHAT_NOT_AUTHOR';

  /// The message isn't the caller's to delete.
  static const String deleteNotAllowed = 'EVENT_CHAT_DELETE_NOT_ALLOWED';

  /// The message to edit, delete or react to isn't in this chat.
  static const String messageNotFound = 'EVENT_CHAT_MESSAGE_NOT_FOUND';

  /// The message to edit, or to react to, was deleted.
  static const String messageDeleted = 'EVENT_CHAT_MESSAGE_DELETED';

  /// The reaction isn't one emoji that the server knows.
  static const String reactionInvalid = 'EVENT_CHAT_REACTION_INVALID';

  /// The message has [max] different emoji already. Adding one of those still
  /// works.
  static const String tooManyReactions = 'EVENT_CHAT_TOO_MANY_REACTIONS';

  /// The caller doesn't moderate the chat, so has no mutes to see or set.
  static const String muteNotAllowed = 'EVENT_CHAT_MUTE_NOT_ALLOWED';

  /// The person to mute or unmute isn't on the event, or has no account.
  static const String attendeeNotFound = 'EVENT_CHAT_ATTENDEE_NOT_FOUND';

  /// The person to mute or unmute moderates the chat.
  static const String attendeeNotMutable = 'EVENT_CHAT_ATTENDEE_NOT_MUTABLE';

  /// The end of the mute has passed.
  static const String muteEndPast = 'EVENT_CHAT_MUTE_END_PAST';

  /// The body's `code`.
  final String? code;

  /// When a host mute ends, or null while it holds until lifted, and for
  /// every other refusal.
  final DateTime? mutedUntil;

  /// The limit a [tooManyMentions] or a [tooManyReactions] refusal names.
  final int? max;
}
