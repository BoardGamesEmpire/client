import 'package:equatable/equatable.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:models/domain.dart';

/// [message] as a reply to it quotes it (#1128).
ChatQuote chatQuoteOf(ChatMessage message) => ChatQuote(
  id: message.id,
  sequence: message.sequence,
  revision: message.revision,
  body: message.body,
  author: message.author,
  deletedAt: message.deletedAt,
);

/// The messages of one event chat that are held, in order (#1128).
///
/// Copies of a message arrive from pages, live frames and writes, in any order,
/// and each reply carries a copy of the message it quotes. Whichever says a
/// message is deleted, its text goes from the message and from every quote of
/// it, its reactions go too, and no older copy brings any of it back.
final class ChatTimeline extends Equatable {
  const ChatTimeline.empty()
    : messages = const [],
      _copies = const {},
      _quotes = const {},
      _held = const {},
      _hasOlder = null;

  const ChatTimeline._(
    this.messages,
    this._copies,
    this._quotes,
    this._held,
    this._hasOlder,
  );

  /// The messages held, by sequence, oldest first.
  final List<ChatMessage> messages;

  /// The newest copy received of each message, held or not: one not held can
  /// still arrive again, older, in a page read before it changed.
  final Map<String, ChatMessage> _copies;

  /// Each message as its newest copy, or newest quote, shows it.
  final Map<String, ChatQuote> _quotes;

  /// The ids of [messages].
  final Set<String> _held;

  /// Null until a page says whether older messages remain.
  final bool? _hasOlder;

  int? get oldest => messages.firstOrNull?.sequence;

  int? get newest => messages.lastOrNull?.sequence;

  /// True while messages older than [oldest] remain unread.
  bool get hasOlder => _hasOlder ?? false;

  /// True once a page read backwards has arrived. Until then, any message held
  /// came from a frame or a write, and the history hasn't been read.
  bool get hasRead => _hasOlder != null;

  /// Whether it shows the edit of the message [id] to [body] as made, though
  /// its answer was lost: a newer revision than [since], the one edited, with
  /// that text. A no can be wrong, as the server may write the text its own
  /// way.
  bool showsEdit(String id, {required int since, required String body}) =>
      messages.any(
        (message) =>
            message.id == id &&
            message.revision > since &&
            message.body == ChatDraft.asStored(body),
      );

  /// The last sequence before the first hole above the sequence [from], or
  /// null. Meaningless under a date filter, which leaves holes of its own.
  ///
  /// A hole at or below [from] is the server's: it withholds a message from
  /// this reader, and reading it again would leave it.
  int? firstGapAfter(int from) {
    var last = from;
    for (final message in messages) {
      if (message.sequence <= from) continue;
      if (message.sequence > last + 1) return last;
      last = message.sequence;
    }
    return null;
  }

  /// With a page of history. [hasOlder] is what a page read backwards says;
  /// leave it null for a forward page, whose `hasMore` is about newer messages.
  ChatTimeline withPage(List<ChatMessage> page, {bool? hasOlder}) {
    final draft = _Draft(this);
    for (final message in page) {
      draft
        ..take(message)
        ..held.add(message.id);
    }
    // A frame that beat the first page can have left a row below it, which
    // isn't part of the history held.
    if (!hasRead && (hasOlder ?? false) && page.isNotEmpty) {
      final first = page
          .map((message) => message.sequence)
          .reduce((a, b) => a < b ? a : b);
      draft.held.removeWhere((id) => draft.copies[id]!.sequence < first);
    }
    return draft.build(hasOlder: hasOlder ?? _hasOlder);
  }

  /// With what [page] says of its messages known, and no row added: a message
  /// already held is updated, and so are quotes of it.
  ///
  /// For a page whose rows go in later, by [withRows], or never. What it says
  /// is taken as it arrives, so that it undoes nothing that arrives after it.
  ChatTimeline withKnown(List<ChatMessage> page) {
    final draft = _Draft(this);
    page.forEach(draft.take);
    return draft.build(hasOlder: _hasOlder);
  }

  /// With a row for each of [messages], which are known already, by
  /// [withKnown]. Each shows the newest copy known, not the one given.
  ChatTimeline withRows(List<ChatMessage> messages) => (_Draft(
    this,
  )..held.addAll(messages.map((each) => each.id))).build(hasOlder: _hasOlder);

  /// With no messages held and no history read, as for another date.
  ///
  /// What is known of every message is kept: the answer to a send from before
  /// a delete can still bring the deleted text, in its quote.
  ChatTimeline withoutRows() =>
      (_Draft(this)..held.clear()).build(hasOlder: null);

  /// With one message, from a frame or a write.
  ///
  /// It adds no row below [oldest] while older messages remain unread, nor any
  /// row when [addRow] is false, as for a message outside the date shown. A
  /// message held is updated either way, and so are quotes of it.
  ChatTimeline withMessage(ChatMessage message, {bool addRow = true}) {
    final draft = _Draft(this)..take(message);
    final from = oldest;
    final unread = hasOlder && from != null && message.sequence < from;
    if (addRow && !unread) draft.held.add(message.id);
    return draft.build(hasOlder: _hasOlder);
  }

  /// Starting again from the newest page, as when too much has arrived to
  /// read: only its rows are held, and any above it, which arrived after it
  /// was read.
  ///
  /// [asked] is the newest sequence held as the page was asked for. All up to
  /// it was in the chat by then, so what isn't on the page is no longer to be
  /// shown, even where the page is empty.
  ///
  /// What is known of every message is kept, so a delete heard while the page
  /// was on its way still holds.
  ChatTimeline withRestart(
    List<ChatMessage> page, {
    required bool hasOlder,
    int asked = 0,
  }) {
    final top = page.fold(
      asked,
      (top, message) => message.sequence > top ? message.sequence : top,
    );
    final draft = _Draft(this)
      ..held.removeWhere((id) => _copies[id]!.sequence <= top);
    for (final message in page) {
      draft
        ..take(message)
        ..held.add(message.id);
    }
    return draft.build(hasOlder: hasOlder);
  }

  @override
  List<Object?> get props => [_copies, _quotes, _held, _hasOlder];

  /// Names the messages held, and never their text.
  @override
  String toString() =>
      'ChatTimeline(messages: ${[for (final m in messages) m.id]}, '
      'hasOlder: $_hasOlder)';
}

/// A [ChatTimeline] being built from another.
class _Draft {
  _Draft(ChatTimeline from)
    : copies = {...from._copies},
      quotes = {...from._quotes},
      held = {...from._held};

  final Map<String, ChatMessage> copies;
  final Map<String, ChatQuote> quotes;
  final Set<String> held;

  /// Keeps the higher revision of [message], and at a tie this one, which
  /// arrived last.
  void take(ChatMessage message) {
    final known = copies[message.id];
    final wins = known == null || message.revision >= known.revision;
    // A copy that lost was read earlier, so its quote counts only if newer.
    if (message.replyTo case final quote?) _learn(quote, atTie: wins);
    if (!wins) return;
    copies[message.id] = message;
    _learn(chatQuoteOf(message), atTie: true);
  }

  void _learn(ChatQuote quote, {required bool atTie}) {
    final known = quotes[quote.id];
    if (known != null &&
        (quote.revision < known.revision ||
            (quote.revision == known.revision && !atTie))) {
      return;
    }
    quotes[quote.id] = quote;
  }

  ChatTimeline build({required bool? hasOlder}) {
    // No text of a deleted message is kept, in it or in a quote of it.
    quotes.updateAll(
      (_, quote) =>
          quote.deletedAt == null ? quote : quote.copyWith(body: null),
    );
    copies.updateAll((id, copy) {
      final deletedAt = copy.deletedAt ?? quotes[id]?.deletedAt;
      final replyTo = copy.replyTo;
      return copy.copyWith(
        body: deletedAt == null ? copy.body : null,
        mentions: deletedAt == null ? copy.mentions : const [],
        // Null says that the server serves none, deleted or not.
        reactions: deletedAt == null || copy.reactions == null
            ? copy.reactions
            : const [],
        deletedAt: deletedAt,
        replyTo: replyTo == null ? null : quotes[replyTo.id],
      );
    });
    final messages = [for (final id in held) copies[id]!]
      ..sort((a, b) => a.sequence.compareTo(b.sequence));
    return ChatTimeline._(
      List.unmodifiable(messages),
      copies,
      quotes,
      held,
      hasOlder,
    );
  }
}
