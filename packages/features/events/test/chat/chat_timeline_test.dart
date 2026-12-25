import 'package:events/src/chat/chat_timeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

const _ana = ChatAuthor(id: 'u1', username: 'ana');
final _sent = DateTime.utc(2026, 12, 20, 10);
final _later = DateTime.utc(2026, 12, 20, 11);

/// The message at [sequence], with `m<sequence>` for its id. Its text is null
/// once [deleted].
ChatMessage _message(
  int sequence, {
  int revision = 1,
  String? body,
  ChatAuthor? author = _ana,
  ChatQuote? replyTo,
  List<ChatReaction>? reactions,
  bool deleted = false,
}) => ChatMessage(
  id: 'm$sequence',
  eventId: 'e1',
  sequence: sequence,
  revision: revision,
  body: deleted ? null : body ?? 'text $sequence',
  author: author,
  replyTo: replyTo,
  mentions: const [],
  reactions: reactions,
  createdAt: _sent,
  deletedAt: deleted ? _later : null,
);

/// The quote of the message at [sequence], as a reply carries it.
ChatQuote _quote(
  int sequence, {
  int revision = 1,
  String? body,
  ChatAuthor? author = _ana,
  bool deleted = false,
}) => ChatQuote(
  id: 'm$sequence',
  sequence: sequence,
  revision: revision,
  body: deleted ? null : body ?? 'text $sequence',
  author: author,
  deletedAt: deleted ? _later : null,
);

List<int> _sequences(ChatTimeline timeline) => [
  for (final message in timeline.messages) message.sequence,
];

ChatMessage _at(ChatTimeline timeline, int sequence) =>
    timeline.messages.singleWhere((m) => m.sequence == sequence);

/// The quote the reply at [sequence] shows.
ChatQuote _quoteAt(ChatTimeline timeline, int sequence) =>
    _at(timeline, sequence).replyTo!;

void main() {
  const empty = ChatTimeline.empty();

  test('starts empty, with nothing read', () {
    expect(empty.messages, isEmpty);
    expect(empty.oldest, isNull);
    expect(empty.newest, isNull);
    expect(empty.hasOlder, isFalse);
    expect(empty.hasRead, isFalse);
    expect(empty.firstGapAfter(0), isNull);
  });

  test('holds messages by sequence, oldest first', () {
    final timeline = empty
        .withPage([_message(3), _message(2)], hasOlder: true)
        .withMessage(_message(4));

    expect(_sequences(timeline), [2, 3, 4]);
    expect(timeline.oldest, 2);
    expect(timeline.newest, 4);
    expect(timeline.hasOlder, isTrue);
    expect(timeline.hasRead, isTrue);
  });

  group('the reactions of a deleted message are gone', () {
    const thumbs = [
      ChatReaction(emoji: '\u{1F44D}', userIds: ['u1']),
    ];

    test('once an older copy that has them arrives', () {
      final timeline = empty
          .withPage([
            _message(1, revision: 3, reactions: const [], deleted: true),
          ], hasOlder: false)
          .withMessage(_message(1, revision: 2, reactions: thumbs));

      expect(_at(timeline, 1).reactions, isEmpty);
    });

    test('where only a reply to it says that it was deleted', () {
      final timeline = empty.withPage([
        _message(2, replyTo: _quote(1, revision: 3, deleted: true)),
        _message(1, revision: 2, reactions: thumbs),
      ], hasOlder: false);

      expect(_at(timeline, 1).reactions, isEmpty);
    });

    test('and stay unserved where the server serves none', () {
      final timeline = empty.withMessage(_message(1, deleted: true));

      expect(_at(timeline, 1).reactions, isNull);
    });
  });

  test('is a value that no change alters', () {
    final first = empty.withPage([_message(1)], hasOlder: false);

    final second = first.withMessage(_message(2));

    expect(_sequences(first), [1]);
    expect(_sequences(second), [1, 2]);
    expect(second.messages.clear, throwsUnsupportedError);
  });

  test('equals another holding the same, and not one that knows more', () {
    final page = [
      _message(2, replyTo: _quote(1)),
    ];
    final timeline = empty.withPage(page, hasOlder: true);

    expect(empty.withPage(page, hasOlder: true), timeline);
    expect(timeline.withMessage(page.single), timeline);
    expect(empty.withPage(page, hasOlder: false), isNot(timeline));
    // No row changes, but a late copy of message 1 must now lose.
    expect(
      timeline.withMessage(_message(1, revision: 2)),
      isNot(timeline),
    );
  });

  group('two copies of a message', () {
    test('keep the higher revision, whatever order they arrive in', () {
      final old = _message(1, body: 'old');
      final edit = _message(1, revision: 2, body: 'new');

      expect(
        empty.withMessage(old).withMessage(edit).messages.single.body,
        'new',
      );
      expect(
        empty.withMessage(edit).withMessage(old).messages.single.body,
        'new',
      );
    });

    test('at a tie keep the one that arrived last', () {
      // Deleting an account raises no revision.
      final timeline = empty
          .withMessage(_message(1))
          .withMessage(_message(1, author: null));

      expect(timeline.messages.single.author, isNull);
    });
  });

  group('quotes', () {
    test('a merged message updates the quotes of it, at its revision too', () {
      for (final revision in [1, 2]) {
        final timeline = empty
            .withMessage(_message(2, replyTo: _quote(1, body: 'old')))
            .withMessage(
              _message(1, revision: revision, body: 'new', author: null),
            );

        expect(_quoteAt(timeline, 2).body, 'new', reason: '$revision');
        expect(_quoteAt(timeline, 2).author, isNull);
        expect(_quoteAt(timeline, 2).revision, revision);
      }
    });

    test('a quote newer than the message is left alone', () {
      final timeline = empty
          .withMessage(_message(2, replyTo: _quote(1, revision: 3, body: 'c')))
          .withMessage(_message(1, revision: 2, body: 'b'));

      expect(_quoteAt(timeline, 2).body, 'c');
    });

    test('a quote older than the held message takes its text and author', () {
      final timeline = empty
          .withMessage(_message(1, revision: 2, body: 'new', author: null))
          .withMessage(_message(2, replyTo: _quote(1, body: 'old')));

      expect(_quoteAt(timeline, 2).body, 'new');
      expect(_quoteAt(timeline, 2).author, isNull);
      expect(_quoteAt(timeline, 2).revision, 2);
    });

    test(
      'an older copy of a reply, arriving late, changes no quote at a tie',
      () {
        // Message 1's author deleted their account between the two reads.
        final timeline = empty
            .withMessage(
              _message(2, revision: 2, replyTo: _quote(1, author: null)),
            )
            .withMessage(_message(2, replyTo: _quote(1)));

        expect(_quoteAt(timeline, 2).author, isNull);
      },
    );

    test('two quotes of a message not held agree on the newer', () {
      final timeline = empty
          .withPage([
            _message(5, replyTo: _quote(1, revision: 2, body: 'new')),
          ], hasOlder: true)
          .withMessage(_message(6, replyTo: _quote(1, body: 'old')));

      expect(_quoteAt(timeline, 5).body, 'new');
      expect(_quoteAt(timeline, 6).body, 'new');
    });
  });

  group('a page known before its rows go in', () {
    test('adds no row, and changes what is held and quoted', () {
      final known = empty
          .withPage([
            _message(1, body: 'SECRET'),
            _message(2, replyTo: _quote(1, body: 'SECRET')),
          ], hasOlder: false)
          .withKnown([_message(1, revision: 2, deleted: true), _message(3)]);

      expect([for (final m in known.messages) m.sequence], [1, 2]);
      expect(_at(known, 1).body, isNull);
      expect(_quoteAt(known, 2).body, isNull);
      expect(known.hasRead, isTrue);
      expect(empty.withKnown([_message(1)]).hasRead, isFalse);
    });

    test('its rows undo nothing that arrived since', () {
      final page = [_message(2, replyTo: _quote(1))];
      final timeline = empty
          .withKnown(page)
          .withMessage(_message(3, replyTo: _quote(1, author: null)))
          .withRows(page);

      expect([for (final m in timeline.messages) m.sequence], [2, 3]);
      expect(_quoteAt(timeline, 2).author, isNull);
    });
  });

  group("a deleted message's text", () {
    test('goes from its quotes, whether the delete arrives before the reply '
        'or after it', () {
      final original = _message(1, body: 'SECRET');
      final delete = _message(1, revision: 2, deleted: true);
      final reply = _message(2, replyTo: _quote(1, body: 'SECRET'));

      for (final copies in [
        [original, delete, reply],
        [original, reply, delete],
        [delete, reply, original],
        [reply, delete, original],
      ]) {
        var timeline = empty;
        for (final copy in copies) {
          timeline = timeline.withMessage(copy);
        }

        expect(_quoteAt(timeline, 2).body, isNull);
        expect(_quoteAt(timeline, 2).deletedAt, _later);
        expect(_at(timeline, 1).body, isNull);
      }
    });

    test("doesn't come back with an edit that arrives after the delete", () {
      final timeline = empty
          .withMessage(_message(2, replyTo: _quote(1, body: 'SECRET')))
          .withMessage(_message(1, revision: 3, deleted: true))
          .withMessage(_message(1, revision: 2, body: 'SECRET edited'));

      expect(_at(timeline, 1).body, isNull);
      expect(_at(timeline, 1).isDeleted, isTrue);
      expect(_quoteAt(timeline, 2).body, isNull);
    });

    test("doesn't come back with a page read before the delete, for a message "
        'not held when it arrived', () {
      final timeline = empty
          .withPage([_message(5)], hasOlder: true)
          .withMessage(_message(1, revision: 2, deleted: true))
          .withPage([
            _message(1, body: 'SECRET'),
            _message(2, replyTo: _quote(1, body: 'SECRET')),
          ], hasOlder: false);

      expect(_at(timeline, 1).body, isNull);
      expect(_quoteAt(timeline, 2).body, isNull);
    });

    test('goes from the message and every quote once any quote says it is '
        'deleted', () {
      final timeline = empty
          .withMessage(_message(1, body: 'SECRET'))
          .withMessage(_message(2, replyTo: _quote(1, body: 'SECRET')))
          .withMessage(
            _message(3, replyTo: _quote(1, revision: 2, deleted: true)),
          );

      expect(_at(timeline, 1).body, isNull);
      expect(_at(timeline, 1).deletedAt, _later);
      expect(_quoteAt(timeline, 2).body, isNull);
    });

    test('goes from a late older quote of a message never held', () {
      final timeline = empty
          .withPage([_message(5)], hasOlder: true)
          .withMessage(_message(1, revision: 2, deleted: true))
          .withMessage(_message(6, replyTo: _quote(1, body: 'SECRET')));

      expect(_quoteAt(timeline, 6).body, isNull);
      expect(_quoteAt(timeline, 6).deletedAt, _later);
    });
  });

  group('rows', () {
    test('a message below the oldest held, with older ones unread, adds no '
        'row but updates quotes', () {
      final timeline = empty
          .withPage([_message(5, replyTo: _quote(1))], hasOlder: true)
          .withMessage(_message(1, revision: 2, body: 'new'));

      expect(_sequences(timeline), [5]);
      expect(_quoteAt(timeline, 5).body, 'new');
    });

    test('with the whole history held, one below the oldest is added', () {
      final timeline = empty
          .withPage([_message(5)], hasOlder: false)
          .withMessage(_message(4));

      expect(_sequences(timeline), [4, 5]);
    });

    test('without addRow, only what is held changes', () {
      final timeline = empty
          .withPage([
            _message(1),
            _message(2, replyTo: _quote(1)),
          ], hasOlder: false)
          .withMessage(_message(3), addRow: false)
          .withMessage(
            _message(1, revision: 2, deleted: true),
            addRow: false,
          );

      expect(_sequences(timeline), [1, 2]);
      expect(_at(timeline, 1).isDeleted, isTrue);
      expect(_quoteAt(timeline, 2).body, isNull);
    });

    test('a frame that beats the first page leaves no row below it', () {
      final timeline = empty
          .withMessage(_message(3, revision: 2, deleted: true))
          .withMessage(_message(10))
          .withPage([
            _message(9, replyTo: _quote(3, body: 'SECRET')),
            _message(8),
          ], hasOlder: true);

      expect(_sequences(timeline), [8, 9, 10]);
      expect(_quoteAt(timeline, 9).body, isNull);
    });
  });

  group('pages', () {
    test('messages 1, 2, 4 have a gap after 2, and 3 closes it', () {
      final timeline = empty.withPage([
        _message(1),
        _message(2),
        _message(4),
      ], hasOlder: false);

      expect(timeline.firstGapAfter(1), 2);
      expect(timeline.withMessage(_message(3)).firstGapAfter(1), isNull);
    });

    test('a hole the history was read past is not a gap', () {
      final timeline = empty.withPage([
        _message(1),
        _message(3),
      ], hasOlder: false);

      expect(timeline.firstGapAfter(3), isNull);
      expect(timeline.withMessage(_message(5)).firstGapAfter(3), 3);
    });

    test('a first message above the history read has a gap before it', () {
      expect(
        empty
            .withPage([], hasOlder: false)
            .withMessage(_message(3))
            .firstGapAfter(0),
        0,
      );
    });

    test('a forward page leaves hasOlder as it was', () {
      for (final hasOlder in [true, false]) {
        final timeline = empty
            .withPage([_message(2)], hasOlder: hasOlder)
            .withPage([_message(3)]);

        expect(timeline.hasOlder, hasOlder);
        expect(_sequences(timeline), [2, 3]);
      }
    });

    test('an older page adds its rows and says whether more remain', () {
      final timeline = empty.withPage([_message(3)], hasOlder: true).withPage([
        _message(2),
        _message(1),
      ], hasOlder: false);

      expect(_sequences(timeline), [1, 2, 3]);
      expect(timeline.hasOlder, isFalse);
    });

    test('an empty first page counts as read', () {
      expect(empty.withPage([], hasOlder: false).hasRead, isTrue);
    });
  });

  group('starting again from the newest page', () {
    test('holds that page, and what arrived above it while it was read', () {
      final timeline = empty
          .withPage([_message(1), _message(2)], hasOlder: false)
          .withMessage(_message(9))
          .withRestart([_message(8), _message(7)], hasOlder: true);

      expect(_sequences(timeline), [7, 8, 9]);
      expect(timeline.hasOlder, isTrue);
    });

    test('drops what was held as an empty page was asked for, and keeps what '
        'arrived since', () {
      final timeline = empty
          .withPage([_message(2), _message(1)], hasOlder: false)
          .withMessage(_message(3))
          .withRestart(const [], hasOlder: false, asked: 2);

      expect(_sequences(timeline), [3]);
      expect(timeline.hasRead, isTrue);
    });

    test('keeps a delete heard while it was read', () {
      final timeline = empty
          .withPage([_message(1)], hasOlder: false)
          .withMessage(_message(7, revision: 2, deleted: true))
          .withRestart([
            _message(8, replyTo: _quote(7, body: 'SECRET')),
            _message(7, body: 'SECRET'),
          ], hasOlder: true);

      expect(_at(timeline, 7).body, isNull);
      expect(_quoteAt(timeline, 8).body, isNull);
    });
  });

  test('without its rows, it starts unread, and a delete it heard still '
      'holds', () {
    final timeline = empty
        .withPage([_message(1, body: 'SECRET')], hasOlder: true)
        .withMessage(_message(1, revision: 2, deleted: true))
        .withoutRows();

    expect(timeline.messages, isEmpty);
    expect(timeline.hasRead, isFalse);
    expect(timeline.hasOlder, isFalse);

    final after = timeline.withMessage(
      _message(2, replyTo: _quote(1, body: 'SECRET')),
    );
    expect(_sequences(after), [2]);
    expect(_quoteAt(after, 2).body, isNull);
  });

  test('toString names ids, and no text', () {
    final timeline = empty.withMessage(
      _message(
        2,
        body: 'SECRET',
        replyTo: _quote(1, body: 'SECRET'),
      ),
    );

    expect('$timeline', contains('m2'));
    expect('$timeline', isNot(contains('SECRET')));
  });
}
