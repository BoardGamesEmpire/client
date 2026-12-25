import 'dart:math';

import 'package:events/src/chat/chat_timeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

/// One message as the model server holds it.
class _Row {
  _Row(this.sequence, this.body, this.authorId, this.parent, {this.date});

  final int sequence;
  int revision = 1;
  String? body;
  String? authorId;
  final int? parent;
  String? date;

  /// Who reacted, by emoji.
  final Map<String, List<String>> reactions = {};
  DateTime? editedAt;
  DateTime? deletedAt;

  void unreact(String emoji, String userId) {
    final users = reactions[emoji]!..remove(userId);
    if (users.isEmpty) reactions.remove(emoji);
  }
}

/// The server's side of one event chat. Every text it ever holds starts
/// `SECRET-<sequence>-`.
class _Server {
  _Server(this.random);

  final Random random;
  final List<_Row> rows = [];
  final Set<String> accounts = {'u1', 'u2', 'u3'};
  int _texts = 0;

  String _text(int sequence) => 'SECRET-$sequence-${_texts++}';

  _Row? pick(bool Function(_Row) test) {
    final matching = rows.where(test).toList();
    return matching.isEmpty ? null : matching[random.nextInt(matching.length)];
  }

  _Row send() {
    final sequence = rows.length + 1;
    final row = _Row(
      sequence,
      _text(sequence),
      accounts.isEmpty
          ? null
          : accounts.elementAt(random.nextInt(accounts.length)),
      random.nextBool() ? pick((_) => true)?.sequence : null,
      date: random.nextBool() ? 'd${random.nextInt(2)}' : null,
    );
    rows.add(row);
    return row;
  }

  _Row? edit() {
    final row = pick((r) => r.deletedAt == null);
    if (row == null) return null;
    row
      ..revision += 1
      ..body = _text(row.sequence)
      ..editedAt = DateTime.utc(2026, 12, 21);
    return row;
  }

  _Row? delete() {
    final row = pick((r) => r.deletedAt == null);
    if (row == null) return null;
    row
      ..revision += 1
      ..body = null
      ..deletedAt = DateTime.utc(2026, 12, 22)
      ..reactions.clear();
    return row;
  }

  /// Someone adds a reaction, or takes theirs back.
  _Row? react() {
    final row = pick((r) => r.deletedAt == null);
    if (row == null || accounts.isEmpty) return null;
    final emoji = 'emoji-${random.nextInt(3)}';
    final user = accounts.elementAt(random.nextInt(accounts.length));
    if (row.reactions[emoji]?.contains(user) ?? false) {
      row.unreact(emoji, user);
    } else {
      (row.reactions[emoji] ??= []).add(user);
    }
    row.revision += 1;
    return row;
  }

  /// Deletes an account, which raises no revision. Answers the rows changed.
  List<_Row> deleteAccount() {
    if (accounts.isEmpty) return const [];
    final gone = accounts.elementAt(random.nextInt(accounts.length));
    accounts.remove(gone);
    final changed = rows
        .where(
          (r) =>
              r.authorId == gone ||
              r.reactions.values.any((users) => users.contains(gone)),
        )
        .toList();
    for (final row in changed) {
      if (row.authorId == gone) row.authorId = null;
      for (final emoji in [...row.reactions.keys]) {
        row.unreact(emoji, gone);
      }
    }
    return changed;
  }

  /// Removes a date, which raises no revision. Answers the rows changed.
  List<_Row> removeDate() {
    final date = 'd${random.nextInt(2)}';
    final changed = rows.where((r) => r.date == date).toList();
    for (final row in changed) {
      row.date = null;
    }
    return changed;
  }

  ChatAuthor? _author(_Row row) => row.authorId == null
      ? null
      : ChatAuthor(id: row.authorId!, username: row.authorId!);

  ChatQuote _quote(_Row row) => ChatQuote(
    id: 'm${row.sequence}',
    sequence: row.sequence,
    revision: row.revision,
    body: row.body,
    author: _author(row),
    deletedAt: row.deletedAt,
  );

  /// The message as it stands now.
  ChatMessage copy(_Row row) => ChatMessage(
    id: 'm${row.sequence}',
    eventId: 'e1',
    sequence: row.sequence,
    revision: row.revision,
    body: row.body,
    author: _author(row),
    replyTo: row.parent == null ? null : _quote(rows[row.parent! - 1]),
    occurrence: ChatOccurrenceTag(id: row.date, removed: row.date == null),
    mentions: const [],
    reactions: [
      for (final MapEntry(key: emoji, value: users) in row.reactions.entries)
        ChatReaction(emoji: emoji, userIds: [...users]),
    ],
    createdAt: DateTime.utc(2026, 12, 20),
    editedAt: row.editedAt,
    deletedAt: row.deletedAt,
  );
}

enum _Kind { frame, firstPage, olderPage, restart }

/// One thing the client receives.
class _Delivery {
  _Delivery(this.kind, this.copies, {this.hasOlder});

  final _Kind kind;
  final List<ChatMessage> copies;
  final bool? hasOlder;

  /// The same copies received again. A page repeated says nothing of older
  /// ones.
  _Delivery repeat() =>
      _Delivery(kind == _Kind.frame ? kind : _Kind.olderPage, copies);

  ChatTimeline apply(ChatTimeline timeline) => switch (kind) {
    _Kind.frame => timeline.withMessage(copies.single),
    _Kind.restart => timeline.withRestart(copies, hasOlder: hasOlder!),
    _Kind.firstPage ||
    _Kind.olderPage => timeline.withPage(copies, hasOlder: hasOlder),
  };
}

/// What one run delivers, and what the timeline must hold at the end of it.
class _Run {
  _Run(int seed) {
    final random = Random(seed);
    final server = _Server(random);

    // An epoch ends at each change that raises no revision: copies on either
    // side of one tie on their revision, and the later must arrive later.
    // Within an epoch any order will do.
    final epochs = <List<_Delivery>>[[]];
    final steps = 10 + random.nextInt(50);
    final openAt = random.nextInt(steps);
    final pageAt = openAt + random.nextInt(4);
    final olderAt = pageAt + random.nextInt(8);
    final pageSize = 1 + random.nextInt(8);
    // Sometimes the client starts again from the newest page.
    final restartAt = random.nextInt(3) == 0
        ? olderAt + 1 + random.nextInt(10)
        : null;

    var subscribed = false;
    int? firstHeld;
    var hasOlder = false;

    void frame(_Row row) {
      if (subscribed) {
        epochs.last.add(_Delivery(_Kind.frame, [server.copy(row)]));
      }
    }

    for (var step = 0; step <= max(steps, restartAt ?? olderAt); step++) {
      if (step == openAt) subscribed = true;
      if (step == pageAt) {
        final newest = server.rows.reversed.take(pageSize).toList();
        hasOlder = server.rows.length > newest.length;
        firstHeld = hasOlder ? newest.last.sequence : 1;
        epochs.last.add(
          _Delivery(
            _Kind.firstPage,
            [for (final row in newest) server.copy(row)],
            hasOlder: hasOlder,
          ),
        );
      }
      if (step == olderAt && hasOlder && random.nextInt(3) > 0) {
        final older = server.rows
            .take(firstHeld! - 1)
            .toList()
            .reversed
            .take(pageSize)
            .toList();
        firstHeld = older.last.sequence;
        hasOlder = firstHeld > 1;
        epochs.last.add(
          _Delivery(
            _Kind.olderPage,
            [for (final row in older) server.copy(row)],
            hasOlder: hasOlder,
          ),
        );
      }

      if (step == restartAt) {
        final newest = server.rows.reversed.take(pageSize).toList();
        hasOlder = server.rows.length > newest.length;
        firstHeld = hasOlder ? newest.last.sequence : 1;
        epochs.last.add(
          _Delivery(
            _Kind.restart,
            [for (final row in newest) server.copy(row)],
            hasOlder: hasOlder,
          ),
        );
      }

      final roll = random.nextInt(100);
      if (roll < 30) {
        frame(server.send());
      } else if (roll < 40) {
        if (server.react() case final row?) frame(row);
      } else if (roll < 55) {
        if (server.edit() case final row?) frame(row);
      } else if (roll < 75) {
        if (server.delete() case final row?) frame(row);
      } else if (roll < 90) {
        // A copy read again, as a rejoin does.
        if (server.pick((_) => true) case final row?) frame(row);
      } else {
        final changed = roll < 95
            ? server.deleteAccount()
            : server.removeDate();
        if (changed.isNotEmpty) {
          epochs.add([]);
          // Nothing announces these, so they are read again.
          final sequences = {for (final row in changed) row.sequence};
          for (final row in server.rows) {
            if (sequences.contains(row.sequence) ||
                sequences.contains(row.parent)) {
              frame(row);
            }
          }
        }
      }
    }

    bool isStale(_Delivery delivery) => delivery.copies.every((copy) {
      final quote = copy.replyTo;
      return server.rows[copy.sequence - 1].revision > copy.revision &&
          (quote == null ||
              server.rows[quote.sequence - 1].revision > quote.revision);
    });

    for (final epoch in epochs) {
      // Repeats within the epoch.
      epoch
        ..addAll([
          for (final delivery in epoch)
            if (random.nextInt(4) == 0) delivery.repeat(),
        ])
        ..shuffle(random);
    }
    deliveries = [for (final epoch in epochs) ...epoch];

    // Very late repeats of copies every message in which has moved on since,
    // such as a page answered after the delete's frame.
    final stale = [
      for (final delivery in deliveries)
        if (isStale(delivery) && random.nextInt(3) == 0) delivery,
    ];
    for (final delivery in stale) {
      final from = deliveries.indexOf(delivery) + 1;
      deliveries.insert(
        from + random.nextInt(deliveries.length - from + 1),
        delivery.repeat(),
      );
    }

    // A client asks for no older page before the first arrives.
    final first = deliveries.indexWhere((d) => d.kind == _Kind.firstPage);
    final older = deliveries.indexWhere(
      (d) => d.kind == _Kind.olderPage && d.hasOlder != null,
    );
    if (older >= 0 && older < first) {
      final page = deliveries.removeAt(older);
      deliveries.insert(first, page);
    }

    final restart = deliveries.indexWhere((d) => d.kind == _Kind.restart);
    if (restart >= 0) {
      // A restart follows the reads it replaces.
      final read = deliveries.lastIndexWhere((d) => d.hasOlder != null);
      final at = max(restart, read);
      deliveries.insert(at, deliveries.removeAt(restart));
      // A page answered after it is merged a message at a time.
      deliveries.replaceRange(at + 1, deliveries.length, [
        for (final delivery in deliveries.skip(at + 1))
          if (delivery.kind == _Kind.frame)
            delivery
          else
            for (final copy in delivery.copies) _Delivery(_Kind.frame, [copy]),
      ]);
    }

    expected = [
      for (final row in server.rows)
        if (row.sequence >= firstHeld!) server.copy(row),
    ];
    expectedHasOlder = hasOlder;
  }

  late final List<_Delivery> deliveries;
  late final List<ChatMessage> expected;
  late final bool expectedHasOlder;
}

void main() {
  test('ends equal to the server, whatever order copies arrive in, and never '
      "shows a deleted message's text or reactions", () {
    for (var seed = 0; seed < 3000; seed++) {
      final run = _Run(seed);
      final deleted = <String>{};
      var timeline = const ChatTimeline.empty();

      for (final (step, delivery) in run.deliveries.indexed) {
        for (final copy in delivery.copies) {
          if (copy.isDeleted) deleted.add(copy.id);
          if (copy.replyTo case final quote? when quote.deletedAt != null) {
            deleted.add(quote.id);
          }
        }
        timeline = delivery.apply(timeline);

        final shown = [
          for (final message in timeline.messages) ...[
            if (deleted.contains(message.id)) message.body,
            if (message.replyTo case final quote?
                when deleted.contains(quote.id))
              quote.body,
          ],
        ];
        expect(
          shown.nonNulls,
          isEmpty,
          reason: 'deleted text shown: seed $seed, step $step',
        );
        expect(
          [
            for (final message in timeline.messages)
              if (deleted.contains(message.id)) ...?message.reactions,
          ],
          isEmpty,
          reason: 'deleted reactions shown: seed $seed, step $step',
        );
      }

      expect(timeline.messages, run.expected, reason: 'seed $seed');
      expect(timeline.hasOlder, run.expectedHasOlder, reason: 'seed $seed');
      expect(
        timeline.firstGapAfter((timeline.oldest ?? 1) - 1),
        isNull,
        reason: 'seed $seed',
      );
    }
  });
}
