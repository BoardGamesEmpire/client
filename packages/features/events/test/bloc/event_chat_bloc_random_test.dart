import 'dart:async';
import 'dart:math';

import 'package:bge_test_support/live_topics.dart';
import 'package:events/src/bloc/event_chat_bloc.dart';
import 'package:events/src/bloc/event_chat_event.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:events/src/chat/chat_reactions.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_event_chat_server.dart';

const _dates = ['o1', 'o2'];

const _emoji = ['\u{1F44D}', '\u{1F3B2}'];

/// A chat's server that notes the reactions of the viewer's that are out.
class _Server extends FakeEventChatServer {
  final Set<(String, String)> out = {};

  /// The reactions a request for failed, whatever the server made of it.
  final Set<(String, String)> troubled = {};

  /// The reactions asked for while a request for them was out. The bloc takes
  /// whatever a request throws for a failure of its own, so an `expect` in one
  /// would fail nothing.
  final List<(String, String)> overlaps = [];

  Future<ChatMessage> _noting(
    String messageId,
    String emoji,
    Future<ChatMessage> Function() request,
  ) async {
    final key = (messageId, emoji);
    if (!out.add(key)) overlaps.add(key);
    try {
      return await request();
    } on Object {
      troubled.add(key);
      rethrow;
    } finally {
      out.remove(key);
    }
  }

  @override
  Future<ChatMessage> react(String eventId, String messageId, String emoji) =>
      _noting(
        messageId,
        emoji,
        () => super.react(eventId, messageId, emoji),
      );

  @override
  Future<ChatMessage> unreact(String eventId, String messageId, String emoji) =>
      _noting(
        messageId,
        emoji,
        () => super.unreact(eventId, messageId, emoji),
      );
}

/// A chat used at random: by its viewer, by others, and over a connection
/// that is slow, that loses frames and answers, and that drops.
class _Run {
  _Run(this.async, int seed) : random = Random(seed) {
    server
      ..fill(random.nextInt(130))
      ..hold = _delay
      ..holdReaction = (() => _delay(6000))
      ..onChange = ((before) => gone.add(before.body!))
      ..onFrame = _deliver;
    bloc = EventChatBloc(
      eventId: 'e1',
      remote: server,
      liveTopics: topics,
      viewerUserId: () => 'me',
      moderatesByRole: () => false,
      now: () => FakeEventChatServer.start.add(async.elapsed),
      newKey: () => 'key-${++keys}',
    );
    bloc.stream.listen(_check);
  }

  final FakeAsync async;
  final Random random;
  final _Server server = _Server();
  final FakeLiveTopics topics = FakeLiveTopics();
  late final EventChatBloc bloc;
  int keys = 0;
  int texts = 0;
  bool up = false;
  int arrived = 0;

  /// The texts of deleted messages, and those an edit replaced.
  final Set<String> gone = {};

  String text() => '<text ${++texts}>';
  int writes = 0;
  int reopened = 0;

  /// What the viewer last wished of each reaction.
  final Map<(String, String), bool> wished = {};

  /// The message each of the viewer's edits was of, by its text.
  final Map<String, String> edited = {};

  bool chance(double of) => random.nextDouble() < of;

  Future<void> _delay([int most = 3000]) =>
      Future.delayed(Duration(milliseconds: random.nextInt(most)));

  /// Frames arrive late, out of order, or never.
  void _deliver(LiveTopicFrame frame) {
    if (!up || chance(0.15)) return;
    Timer(Duration(milliseconds: random.nextInt(2500)), () {
      if (up) topics.hear(frame);
    });
  }

  void _check(EventChatState state) {
    final sequences = [for (final m in state.timeline.messages) m.sequence];
    expect(sequences, sequences.toSet().toList()..sort());

    final shown = {
      for (final message in state.timeline.messages)
        if (message.author?.id == 'me') message.clientRequestId,
    };
    for (final message in state.pending) {
      expect(shown, isNot(contains(message.key)), reason: 'shown twice');
    }
    expect(state.arrived, greaterThanOrEqualTo(arrived));
    arrived = state.arrived;
  }

  void step() {
    final rows = server.rows;
    final date = chance(0.5) ? null : _dates[random.nextInt(2)];
    switch (random.nextInt(22)) {
      case 0 || 1:
        final held = bloc.state.timeline.messages;
        bloc.add(
          EventChatSent(
            ChatDraft(text()),
            replyTo: held.isEmpty || chance(0.5)
                ? null
                : chatQuoteOf(held[random.nextInt(held.length)]),
          ),
        );
      case 2:
        server.lostAnswers++;
      case 3 || 4:
        server.post(
          text(),
          date: date,
          replyTo: rows.isEmpty || chance(0.5)
              ? null
              : rows[random.nextInt(rows.length)].id,
        );
      case 5 when rows.isNotEmpty:
        final row = rows[random.nextInt(rows.length)];
        if (row.isDeleted) return;
        server.rewrite(row.sequence, text());
      case 6 when rows.isNotEmpty:
        final row = rows[random.nextInt(rows.length)];
        if (row.isDeleted) return;
        server.remove(row.sequence);
      case 7:
        server.readErrors.add(const EventChatTransientException('offline'));
      case 8:
        if (up) topics.hear(const LiveTopicInterrupted());
        up = false;
      case 9:
        up = true;
        topics.hear(LiveTopicJoined(state: chatTopicJson(), resumed: true));
      case 10:
        bloc.add(EventChatDateChosen(date));
      case 11:
        bloc.add(const EventChatOlderRequested());
      case 12:
        for (final message in bloc.state.pending) {
          bloc.add(
            chance(0.8)
                ? EventChatSendRetried(message.key)
                : EventChatSendDiscarded(message.key),
          );
        }
      case 13 when chance(0.2):
        // Enough to miss that catching up gives up and starts again.
        server.fill(520);
      case 14 || 15 || 16:
        final own = [
          for (final message in bloc.state.timeline.messages)
            if (message.author?.id == 'me' && !message.isDeleted) message,
        ];
        if (own.isEmpty) return;
        final message = own[random.nextInt(own.length)];
        if (bloc.state.writing.contains(message.id)) return;
        // The server may refuse it, as someone may have deleted it since.
        writes++;
        if (chance(0.6)) {
          final next = text();
          edited[next] = message.id;
          bloc.add(EventChatEdited(message.id, next));
        } else {
          bloc.add(EventChatDeleted(message.id));
        }
      case 17 || 18:
        final held = [
          for (final message in bloc.state.timeline.messages.reversed.take(4))
            if (!message.isDeleted) message,
        ];
        if (held.isEmpty) return;
        var message = held[random.nextInt(held.length)];
        var emoji = _emoji[random.nextInt(_emoji.length)];
        // Often one whose request is still out.
        if (server.out.lastOrNull case (final id, final again)
            when chance(0.5)) {
          final its = held.where((each) => each.id == id).firstOrNull;
          if (its != null) (message, emoji) = (its, again);
        }
        final on = !shownReactions(
          message,
          viewerId: 'me',
          reacting: bloc.state.reacting,
        )!.any((each) => each.emoji == emoji && each.userIds.contains('me'));
        wished[(message.id, emoji)] = on;
        bloc.add(EventChatReactionToggled(message.id, emoji, on: on));
      case 19 when rows.isNotEmpty:
        final row = rows[random.nextInt(rows.length)];
        if (row.isDeleted) return;
        server.reactAs(
          row.sequence,
          'ada',
          _emoji[random.nextInt(_emoji.length)],
          on: random.nextBool(),
        );
      case 20 when chance(0.3):
        server.reactionErrors.add(const EventChatTransientException('lost'));
      case 21 when chance(0.3):
        // The chat closes and opens again, with whatever was out still out. A
        // wish that waited for its turn goes with it.
        for (final (:messageId, :emoji) in bloc.state.reacting.keys) {
          server.troubled.add((messageId, emoji));
        }
        reopened++;
        topics.hear(const LiveTopicLost(code: EventChatRefusedException.off));
        up = false;
        async.flushMicrotasks();
        bloc.add(const EventChatRefreshed());
        async.flushMicrotasks();
    }
  }

  void settle() {
    server
      ..readErrors.clear()
      ..reactionErrors.clear()
      ..lostAnswers = 0;
    up = true;
    topics.hear(LiveTopicJoined(state: chatTopicJson(), resumed: true));
    async.elapse(const Duration(minutes: 2));
  }
}

/// Every text [timeline] holds, its quotes' included.
List<String> _textsOf(ChatTimeline timeline) => [
  for (final message in timeline.messages) ...[
    ?message.body,
    ?message.replyTo?.body,
  ],
];

void main() {
  test('ends equal to the server, with nothing twice, nothing deleted, and '
      'nothing waiting that was sent', () {
    var restarts = 0;
    var settledPending = 0;
    var writes = 0;
    var kept = 0;
    var failures = 0;
    var reopened = 0;
    for (var seed = 0; seed < 200; seed++) {
      fakeAsync((async) {
        final run = _Run(async, seed);
        run.bloc.stream.listen((state) {
          restarts += state.restarted ? 1 : 0;
          failures += state.writeFailure == null ? 0 : 1;
        });
        run.bloc.add(const EventChatOpened());
        async.flushMicrotasks();
        for (var step = 0; step < 120; step++) {
          run.step();
          async.elapse(Duration(milliseconds: run.random.nextInt(1500)));
        }
        run.settle();

        final state = run.bloc.state;
        final date = state.occurrenceId;
        final reason = 'seed $seed';
        expect(state.readFailure, isNull, reason: reason);
        expect(state.reading, isFalse, reason: reason);
        expect(state.readingOlder, isFalse, reason: reason);
        expect(
          state.timeline.messages,
          [
            for (final ChatMessage row in run.server.rows)
              if ((date == null || row.occurrence?.id == date) &&
                  row.sequence >= (state.timeline.oldest ?? 0))
                row,
          ],
          reason: reason,
        );
        expect(
          state.timeline.hasOlder,
          run.server.rows.any(
            (row) =>
                (date == null || row.occurrence?.id == date) &&
                row.sequence < (state.timeline.oldest ?? 0),
          ),
          reason: reason,
        );

        writes += run.writes;
        reopened += run.reopened;
        for (final (:id, :body) in run.server.changes) {
          if (body != null) expect(id, run.edited[body], reason: reason);
        }
        expect(state.writing, isEmpty, reason: reason);
        expect(state.reacting, isEmpty, reason: reason);
        expect(
          run.server.overlaps,
          isEmpty,
          reason: '$reason: two requests at once for a reaction',
        );
        for (final MapEntry(key: (id, emoji), value: on)
            in run.wished.entries) {
          final row = run.server.rows.firstWhere((row) => row.id == id);
          if (row.isDeleted || run.server.troubled.contains((id, emoji))) {
            continue;
          }
          kept++;
          expect(
            row.reactions!.any(
              (each) => each.emoji == emoji && each.userIds.contains('me'),
            ),
            on,
            reason: '$reason: the last wish of a reaction',
          );
        }
        final failure = state.writeFailure;
        expect(
          failure != null &&
              failure.write == ChatWrite.delete &&
              state.timeline.messages.any(
                (message) =>
                    message.id == failure.messageId && message.isDeleted,
              ),
          isFalse,
          reason: reason,
        );

        final sent = {for (final row in run.server.rows) row.clientRequestId};
        for (final message in state.pending) {
          settledPending++;
          expect(message.failure, isNotNull, reason: reason);
          // One of another date, or above the oldest held, can't be seen to
          // have arrived.
          final row = run.server.rows
              .where((row) => row.clientRequestId == message.key)
              .firstOrNull;
          expect(
            sent.contains(message.key) &&
                (date == null || row!.occurrence?.id == date) &&
                row!.sequence >= state.timeline.oldest!,
            isFalse,
            reason: reason,
          );
        }
        final quoted = [
          for (final message in state.pending) ?message.replyTo?.body,
        ];
        expect(
          {
            ..._textsOf(state.timeline),
            ...quoted,
          }.intersection(run.gone),
          isEmpty,
          reason: reason,
        );
        expect(
          state.arrived,
          lessThanOrEqualTo(
            run.server.rows.where((row) => row.author?.id != 'me').length,
          ),
          reason: reason,
        );

        unawaited(run.bloc.close());
        async.elapse(const Duration(minutes: 1));
        expect(async.pendingTimers, isEmpty, reason: reason);
      });
    }
    // The runs reached what they are for.
    expect(restarts, isPositive);
    expect(settledPending, isPositive);
    expect(writes, greaterThan(500));
    expect(kept, greaterThan(500));
    expect(failures, isPositive);
    expect(reopened, isPositive);
  });
}
