import 'dart:async';

import 'package:bge_test_support/live_topics.dart';
import 'package:events/src/bloc/event_chat_bloc.dart';
import 'package:events/src/bloc/event_chat_event.dart';
import 'package:events/src/bloc/event_chat_state.dart';
import 'package:events/src/chat/chat_draft.dart';
import 'package:events/src/chat/chat_reactions.dart';
import 'package:events/src/chat/chat_timeline.dart';
import 'package:events/src/chat/chat_topic.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_event_chat_server.dart';

const _offline = EventChatTransientException('offline');

const _up = '\u{1F44D}';
const _dice = '\u{1F3B2}';

EventChatRefusedException _refused(
  String code, {
  int statusCode = 403,
  DateTime? mutedUntil,
}) => EventChatRefusedException(
  'refused',
  statusCode: statusCode,
  code: code,
  mutedUntil: mutedUntil,
);

/// One chat open on a fake clock, with its server and its live topic.
class _Chat {
  _Chat(
    this.async, {
    bool live = true,
    this.confirm,
    this.moderatesByRole = false,
    String? date,
  }) : topics = live ? FakeLiveTopics() : null {
    server.onFrame = (frame) {
      if (topics?.isFollowed ?? false) topics!.hear(frame);
    };
    var keys = 0;
    bloc = EventChatBloc(
      eventId: 'e1',
      remote: server,
      liveTopics: topics,
      confirmSession: confirm == null ? null : () async => confirm!(),
      viewerUserId: () => 'me',
      moderatesByRole: () => moderatesByRole,
      occurrenceId: date,
      now: now,
      newKey: () => 'key-${++keys}',
    );
    bloc.stream.listen(states.add);
  }

  final FakeAsync async;
  final FakeLiveTopics? topics;
  final FakeEventChatServer server = FakeEventChatServer();
  final bool Function()? confirm;
  bool moderatesByRole;
  final List<EventChatState> states = [];
  late final EventChatBloc bloc;

  static final DateTime _start = DateTime.utc(2026, 12, 22, 12);
  DateTime now() => _start.add(async.elapsed);

  EventChatState get state => bloc.state;
  List<int> get shown => [
    for (final message in state.timeline.messages) message.sequence,
  ];

  void add(EventChatEvent event) {
    bloc.add(event);
    async.flushMicrotasks();
  }

  void hear(LiveTopicEvent event) {
    topics!.hear(event);
    async.flushMicrotasks();
  }

  void join({Map<String, Object?>? state, bool resumed = false}) =>
      hear(LiveTopicJoined(state: state ?? chatTopicJson(), resumed: resumed));

  /// Opens the chat, joins its live topic, and forgets the requests that
  /// took.
  void open() {
    add(const EventChatOpened());
    if (topics != null) join();
    server.reads.clear();
    states.clear();
  }

  void react(String id, String emoji, {bool on = true}) =>
      add(EventChatReactionToggled(id, emoji, on: on));

  /// Who has reacted to the message at [sequence], by emoji, as it is shown.
  Map<String, List<String>> reactionsOf(int sequence) => {
    for (final reaction in shownReactions(
      state.timeline.messages.singleWhere((m) => m.sequence == sequence),
      viewerId: 'me',
      reacting: state.reacting,
    )!)
      reaction.emoji: reaction.userIds,
  };

  /// Holds each reaction before the server has it. Calling what is answered
  /// lets the first one held go.
  void Function() holdReactions() =>
      _holdEach((hold) => server.holdReaction = hold);

  /// Holds each edit and delete, as [holdReactions] does.
  void Function() holdChanges() =>
      _holdEach((hold) => server.holdChange = hold);

  void Function() _holdEach(void Function(Future<void> Function()) hold) {
    final gates = <Completer<void>>[];
    hold(() {
      final gate = Completer<void>();
      gates.add(gate);
      return gate.future;
    });
    return () {
      gates.removeAt(0).complete();
      async.flushMicrotasks();
    };
  }

  /// Closes the chat, as when the host turns it off, and opens it again.
  void reopen() {
    hear(const LiveTopicLost(code: EventChatRefusedException.off));
    expect(state.access, ChatAccess.off);
    add(const EventChatRefreshed());
    join();
  }

  void send(String body, {ChatMessage? replyTo, String? date}) => add(
    EventChatSent(
      ChatDraft(body),
      replyTo: replyTo == null ? null : chatQuoteOf(replyTo),
      occurrenceId: date,
    ),
  );

  /// Holds the server's answers until the function answered is called.
  void Function() hold() {
    final gate = Completer<void>();
    server.hold = () => gate.future;
    return () {
      server.hold = null;
      gate.complete();
      async.flushMicrotasks();
    };
  }
}

/// A test of a chat [build] makes, or one with a live topic.
void _chatTest(
  String description,
  void Function(_Chat chat) body, {
  _Chat Function(FakeAsync async)? build,
}) => test(description, () {
  fakeAsync((async) {
    final chat = build == null ? _Chat(async) : build(async);
    body(chat);
    unawaited(chat.bloc.close());
    async.flushMicrotasks();
    expect(async.pendingTimers, isEmpty, reason: 'a timer outlived the bloc');
  });
});

ChatRead _read({int? before, int? after, String? date, int limit = 50}) =>
    (before: before, after: after, occurrenceId: date, limit: limit);

void main() {
  group('opening', () {
    _chatTest('reads the newest 50 and follows the topic at once', (chat) {
      chat.server.fill(60);
      chat.add(const EventChatOpened());

      expect(chat.topics!.current.topic, 'event:e1:chat');
      expect(chat.server.reads, [_read()]);
      expect(chat.shown.first, 11);
      expect(chat.state.timeline.hasOlder, isTrue);
      expect(chat.state.access, ChatAccess.open);
      expect(chat.state.live, ChatLive.connecting);
      expect(chat.state.arrived, 0);
    });

    _chatTest('is connecting before anything has run', (chat) {
      expect(chat.state.live, ChatLive.connecting);
    });

    _chatTest('with no live topics it starts with none', (chat) {
      expect(chat.state.live, ChatLive.none);
    }, build: (async) => _Chat(async, live: false));

    _chatTest('neither the read nor the join waits for the other', (chat) {
      chat.server.fill(3);
      final release = chat.hold();
      chat
        ..add(const EventChatOpened())
        ..join();

      expect(chat.state.live, ChatLive.live);
      expect(chat.state.access, ChatAccess.open);
      expect(chat.state.reading, isTrue);

      release();
      expect(chat.shown, [1, 2, 3]);
      expect(chat.state.reading, isFalse);
    });

    _chatTest('what changed between the first read and the join is read', (
      chat,
    ) {
      chat.server.fill(3);
      chat.add(const EventChatOpened());
      chat.server
        ..remove(2, frame: false)
        ..fill(1);
      chat.join();

      expect(chat.shown, [1, 2, 3, 4]);
      expect(chat.state.timeline.messages[1].isDeleted, isTrue);
      expect(chat.server.reads, [_read(), _read(after: 0, limit: 100)]);
    });

    _chatTest('a first read that fails is tried again by a refresh', (chat) {
      chat.server
        ..fill(2)
        ..readErrors.add(_offline);
      chat.add(const EventChatOpened());

      expect(chat.state.readFailure, _offline);
      expect(chat.state.access, ChatAccess.unknown);
      expect(chat.state.reading, isFalse);

      chat.add(const EventChatRefreshed());

      expect(chat.shown, [1, 2]);
      expect(chat.state.readFailure, isNull);
    });

    _chatTest(
      'with no live topics it still reads and sends',
      (chat) {
        chat.server.fill(2);
        chat.open();
        expect(chat.state.live, ChatLive.none);
        expect(chat.state.post.allowed, isTrue);

        chat.send('hi');
        expect(chat.shown, [1, 2, 3]);
        expect(chat.state.pending, isEmpty);
      },
      build: (async) => _Chat(async, live: false),
    );

    _chatTest('a session that has ended leaves a chat with none', (chat) {
      unawaited(chat.topics!.close());
      chat.add(const EventChatOpened());

      expect(chat.state.live, ChatLive.none);
    });
  });

  group('catching up', () {
    _chatTest(
      'a rejoin reads forward once from the oldest message held',
      (chat) {
        chat.server.fill(60);
        chat.open();
        chat.server
          ..remove(20, frame: false)
          ..fill(2);
        chat.join(resumed: true);

        expect(chat.server.reads, [_read(after: 10, limit: 100)]);
        expect(chat.shown.last, 62);
        expect(
          chat.state.timeline.messages
              .singleWhere((m) => m.sequence == 20)
              .isDeleted,
          isTrue,
        );
      },
    );

    _chatTest('a chat held from its first message is read after 0', (chat) {
      chat.server.fill(2);
      chat
        ..open()
        ..join(resumed: true);

      expect(chat.server.reads, [_read(after: 0, limit: 100)]);
    });

    _chatTest('reads a page after another while there are more', (chat) {
      chat.server.fill(2);
      chat.open();
      chat.server.fill(250);
      chat.join(resumed: true);

      expect(chat.server.reads, [
        _read(after: 0, limit: 100),
        _read(after: 100, limit: 100),
        _read(after: 200, limit: 100),
      ]);
      expect(chat.shown, hasLength(252));
      expect(chat.state.arrived, 250);
      expect(chat.state.restarted, isFalse);
    });

    _chatTest('after 5 full pages it starts again from the newest', (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server.fill(600);
      chat.join(resumed: true);

      expect(chat.server.reads, hasLength(6));
      expect(chat.server.reads.last, _read());
      expect(chat.shown, hasLength(50));
      expect(chat.shown.last, 603);
      expect(chat.state.timeline.hasOlder, isTrue);
      expect(chat.state.restarted, isTrue);
      expect(chat.state.arrived, 50);

      chat.add(const EventChatOlderRequested());
      expect(chat.state.restarted, isFalse);
      expect(chat.shown.first, 504);
    });

    _chatTest("a delete heard while it starts again isn't forgotten", (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server.fill(600);
      final before = chat.server.rows[599];
      final release = chat.hold();
      chat
        ..join(resumed: true)
        // The held page has the message; its delete is heard first.
        ..hear(
          chatFrame(
            'chat:message_deleted',
            before.copyWith(
              body: null,
              revision: 2,
              deletedAt: DateTime.utc(2026, 12, 22),
            ),
          ),
        );
      release();

      expect(chat.state.restarted, isTrue);
      expect(
        chat.state.timeline.messages.singleWhere((m) => m.sequence == 600).body,
        isNull,
      );
    });

    _chatTest("what is heard between two pages isn't undone by the first", (
      chat,
    ) {
      final parent = chat.server.post('hello');
      chat.server.post('reply', replyTo: parent.id);
      chat.open();
      chat.server.fill(150);
      final second = Completer<void>();
      chat.server.hold = () =>
          chat.server.reads.length == 2 ? second.future : Future.value();
      chat.join(resumed: true);
      expect(chat.server.reads, hasLength(2));

      // The parent's author deletes their account, which raises no revision.
      chat.server.rows[0] = chat.server.rows[0].copyWith(author: null);
      chat.server.post('another', replyTo: parent.id);
      second.complete();
      chat.async.flushMicrotasks();

      expect(chat.shown, hasLength(153));
      for (final sequence in [2, 153]) {
        final reply = chat.state.timeline.messages[sequence - 1];
        expect(reply.replyTo!.author, isNull, reason: '$sequence');
      }
    });

    _chatTest('adds the rows of its pages together, and a delete at once', (
      chat,
    ) {
      chat.server.fill(2);
      chat.open();
      chat.server
        ..remove(1, frame: false)
        ..fill(150);
      final second = Completer<void>();
      chat.server.hold = () =>
          chat.server.reads.length == 2 ? second.future : Future.value();
      chat.join(resumed: true);

      expect(chat.shown, [1, 2]);
      expect(chat.state.timeline.messages.first.body, isNull);
      expect(chat.state.arrived, 0);

      second.complete();
      chat.async.flushMicrotasks();
      expect(chat.shown, hasLength(152));
      expect(chat.state.arrived, 150);
    });

    _chatTest('a page that fails keeps the pages before it', (chat) {
      chat.server.fill(2);
      chat.open();
      chat.server
        ..remove(1, frame: false)
        ..fill(150)
        ..readErrors.addAll([null, _offline]);
      chat.join(resumed: true);

      expect(chat.shown.last, 100);
      expect(chat.state.timeline.messages.first.isDeleted, isTrue);
      expect(chat.state.readFailure, _offline);

      chat.add(const EventChatRefreshed());
      expect(chat.shown.last, 152);
      expect(chat.state.readFailure, isNull);
      expect(chat.state.arrived, 150);
    });

    _chatTest('a refresh reads forward, and has the topic try again', (chat) {
      chat.server.fill(2);
      chat
        ..open()
        ..add(const EventChatRefreshed());

      expect(chat.topics!.retries, 1);
      expect(chat.server.reads, [_read(after: 0, limit: 100)]);
    });

    _chatTest('a refresh with nothing held reads the newest', (chat) {
      chat.open();
      chat.server.fill(1);
      chat.add(const EventChatRefreshed());

      expect(chat.server.reads, [_read()]);
      expect(chat.shown, [1]);
      expect(chat.state.arrived, 1);
    });

    _chatTest('a refresh is reading from its first change to its last', (chat) {
      chat.server.fill(1);
      chat
        ..open()
        ..hear(const LiveTopicLost(code: 'LIVE_TOPIC_GONE'))
        ..server.sendErrors.add(_refused(EventChatRefusedException.readOnly))
        ..send('hello');
      expect(chat.state.post.allowed, isFalse);
      chat.states.clear();
      final release = chat.hold();
      chat.add(const EventChatRefreshed());

      expect(chat.state.post.allowed, isTrue);
      expect(chat.state.live, ChatLive.connecting);
      expect(chat.states.map((state) => state.reading), everyElement(isTrue));
      release();
      expect(chat.state.reading, isFalse);
    });

    _chatTest('a refresh that opens a closed chat is reading at once', (chat) {
      chat
        ..open()
        ..hear(const LiveTopicLost(code: EventChatRefusedException.off));
      expect(chat.state.access, ChatAccess.off);
      chat.states.clear();
      final release = chat.hold();
      chat.add(const EventChatRefreshed());

      expect(chat.states.map((state) => state.reading), everyElement(isTrue));
      release();
      expect(chat.state.access, ChatAccess.open);
    });

    _chatTest('cues during a pass run one more after it', (chat) {
      chat.server.fill(2);
      chat.open();
      final release = chat.hold();
      chat
        ..join(resumed: true)
        ..add(const EventChatRefreshed())
        ..add(const EventChatRefreshed())
        ..add(const EventChatRefreshed());
      expect(chat.server.reads, hasLength(1));
      expect(chat.state.reading, isTrue);

      release();
      expect(chat.server.reads, hasLength(2));
      expect(chat.state.reading, isFalse);
    });

    _chatTest('older messages asked for during a pass are read after it', (
      chat,
    ) {
      chat.server.fill(120);
      chat.open();
      final release = chat.hold();
      chat
        ..join(resumed: true)
        ..add(const EventChatOlderRequested())
        ..add(const EventChatOlderRequested());
      expect(chat.state.readingOlder, isTrue);

      release();
      expect(chat.server.reads, [
        _read(after: 70, limit: 100),
        _read(before: 71),
      ]);
      expect(chat.shown.first, 21);
      expect(chat.state.readingOlder, isFalse);
    });

    _chatTest('a rejoin while older messages are read covers them too', (chat) {
      chat.server.fill(60);
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatOlderRequested());
      // After the older page was read, and before it came.
      chat.server.remove(5, frame: false);
      chat.join(resumed: true);
      release();

      expect(chat.shown.first, 1);
      expect(chat.state.timeline.messages[4].body, isNull);
    });
  });

  group('older messages', () {
    _chatTest('are read before the oldest held, until there are none', (chat) {
      chat.server.fill(60);
      chat
        ..open()
        ..add(const EventChatOlderRequested());

      expect(chat.server.reads, [_read(before: 11)]);
      expect(chat.shown.first, 1);
      expect(chat.state.timeline.hasOlder, isFalse);
      expect(chat.state.arrived, 0);

      chat.add(const EventChatOlderRequested());
      expect(chat.server.reads, hasLength(1));
    });

    _chatTest('that fail say so, apart from the newest', (chat) {
      chat.server.fill(60);
      chat.open();
      chat.server.readErrors.add(_offline);
      chat.add(const EventChatOlderRequested());

      expect(chat.state.olderFailure, _offline);
      expect(chat.state.readFailure, isNull);
      expect(chat.state.readingOlder, isFalse);

      chat.add(const EventChatOlderRequested());
      expect(chat.state.olderFailure, isNull);
      expect(chat.shown.first, 1);
    });
  });

  group('a gap', () {
    _chatTest('still open after 2 seconds is read once, from the hole', (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server
        ..fill(2)
        ..post('hi');
      chat.async.elapse(const Duration(milliseconds: 1900));
      expect(chat.server.reads, isEmpty);

      chat.async.elapse(const Duration(seconds: 5));
      expect(chat.server.reads, [_read(after: 3, limit: 100)]);
      expect(chat.shown, [1, 2, 3, 4, 5, 6]);
      expect(chat.state.arrived, 3);
    });

    _chatTest('that closes by itself reads nothing', (chat) {
      chat.server.fill(3);
      chat.open();
      final late = chat.server.post('first', frame: false);
      chat.server.post('second');
      chat.async.elapse(const Duration(seconds: 1));
      chat.hear(chatFrame('chat:message_created', late));
      chat.async.elapse(const Duration(seconds: 5));

      expect(chat.server.reads, isEmpty);
      expect(chat.shown, [1, 2, 3, 4, 5]);
      expect(chat.state.arrived, 2);
    });

    _chatTest('before the first message of an empty chat is read too', (chat) {
      chat.open();
      chat.server
        ..fill(1)
        ..post('second');
      chat.async.elapse(const Duration(seconds: 3));

      expect(chat.server.reads, [_read(after: 0, limit: 100)]);
      expect(chat.shown, [1, 2]);
    });

    _chatTest('the server leaves is not read again', (chat) {
      chat.server.fill(3);
      chat.open();
      chat.hear(
        chatFrame(
          'chat:message_created',
          chat.server.post('hi', frame: false).copyWith(id: 'm9', sequence: 9),
        ),
      );
      chat.async.elapse(const Duration(minutes: 1));
      expect(chat.server.reads, hasLength(1));

      // The next is told from it.
      chat.hear(
        chatFrame(
          'chat:message_created',
          chat.server
              .post('hi', frame: false)
              .copyWith(id: 'm10', sequence: 10),
        ),
      );
      chat.async.elapse(const Duration(minutes: 1));
      expect(chat.server.reads, hasLength(1));
    });

    _chatTest('whose read fails is not read by itself again', (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server
        ..readsRefused = _offline
        ..fill(1)
        ..post('hi');
      chat.async.elapse(const Duration(seconds: 3));
      chat.server.post('hi again');
      chat.async.elapse(const Duration(minutes: 1));

      expect(chat.server.reads, hasLength(1));
      expect(chat.state.readFailure, _offline);
    });

    _chatTest("doesn't stand in for a catch-up that failed", (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server
        ..remove(1, frame: false)
        ..fill(1)
        ..post('hi')
        ..readErrors.add(_offline);
      final release = chat.hold();
      chat.join(resumed: true);
      // The gap comes due during the pass.
      chat.async.elapse(const Duration(seconds: 3));
      release();

      expect(chat.server.reads, [
        _read(after: 0, limit: 100),
        _read(after: 0, limit: 100),
      ]);
      expect(chat.state.timeline.messages.first.isDeleted, isTrue);
      expect(chat.state.readFailure, isNull);
    });

    _chatTest('changing the date cancels its read', (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server
        ..fill(1)
        ..post('hi');
      chat.add(const EventChatDateChosen('o1'));
      chat.async.elapse(const Duration(minutes: 1));

      expect(chat.server.reads, [_read(date: 'o1')]);
    });
  });

  group('a date', () {
    _chatTest('empties the chat and reads it alone', (chat) {
      chat.server
        ..fill(2)
        ..fill(2, date: 'o1')
        ..fill(1, date: 'o2');
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatDateChosen('o1'));
      expect(chat.shown, isEmpty);
      expect(chat.state.occurrenceId, 'o1');
      expect(chat.state.reading, isTrue);

      release();
      expect(chat.server.reads, [_read(date: 'o1')]);
      expect(chat.shown, [3, 4]);
      expect(chat.state.arrived, 0);

      chat.add(const EventChatDateChosen(null));
      expect(chat.shown, [1, 2, 3, 4, 5]);
    });

    _chatTest('adds only its own messages', (chat) {
      chat.server.fill(1, date: 'o1');
      chat
        ..open()
        ..add(const EventChatDateChosen('o1'));
      chat.server
        ..post('other')
        ..post('its own', date: 'o1');
      chat.async.elapse(const Duration(minutes: 1));

      expect(chat.shown, [1, 3]);
      expect(chat.state.arrived, 1);
      expect(chat.server.reads, hasLength(1), reason: 'a hole is no gap');
    });

    _chatTest('has a quote of another date follow its delete', (chat) {
      final parent = chat.server.post('SECRET', date: 'o2');
      chat.server.post('reply', date: 'o1', replyTo: parent.id);
      chat
        ..open()
        ..add(const EventChatDateChosen('o1'));
      expect(chat.state.timeline.messages.single.replyTo!.body, 'SECRET');

      chat.server.remove(1);
      chat.async.flushMicrotasks();
      expect(chat.shown, [2]);
      expect(chat.state.timeline.messages.single.replyTo!.body, isNull);
    });

    _chatTest('keeps a delete heard before it, for the answer to a send from '
        'before that', (chat) {
      final parent = chat.server.post('SECRET');
      chat.open();
      final release = chat.hold();
      chat.send('reply', replyTo: parent, date: 'o1');
      chat.server.hold = null;
      chat.server.remove(1);
      chat.async.flushMicrotasks();
      // No page tells of the delete again.
      chat.server.readErrors.add(_offline);
      chat.add(const EventChatDateChosen('o1'));
      expect(chat.state.timeline.messages, isEmpty);

      release();
      expect(chat.state.pending, isEmpty);
      expect(chat.shown, [2]);
      expect(chat.state.timeline.messages.single.replyTo!.body, isNull);
    });

    for (final (which, held) in [('before', 2), ('as', 1)]) {
      _chatTest('keeps a delete read $which it was chosen, for the answer to a '
          'send from before that', (chat) {
        final parent = chat.server.post('SECRET');
        chat.open();
        final answer = chat.hold();
        chat.send('reply', replyTo: parent, date: 'o1');
        final page = Completer<void>();
        chat.server
          ..remove(1, frame: false)
          ..fill(150)
          ..hold = () =>
              chat.server.reads.length == held ? page.future : Future.value();
        chat.add(const EventChatRefreshed());
        expect(chat.server.reads, hasLength(held));

        // No page of the date's tells of the delete.
        chat.server.readErrors.add(_offline);
        chat.add(const EventChatDateChosen('o1'));
        page.complete();
        chat.async.flushMicrotasks();
        expect(chat.state.timeline.messages, isEmpty);

        answer();
        expect(chat.shown, [2]);
        expect(chat.state.timeline.messages.single.replyTo!.body, isNull);
      });
    }

    _chatTest('drops what was read for the last one, and does not wait', (
      chat,
    ) {
      chat.server
        ..fill(2, date: 'o1')
        ..fill(2, date: 'o2');
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatDateChosen('o1'));
      chat.server.hold = null;
      chat.add(const EventChatDateChosen('o2'));
      expect(chat.shown, [3, 4]);

      release();
      expect(chat.shown, [3, 4]);
      expect(chat.state.reading, isFalse);
    });

    _chatTest('has one written while its first page was read, whose frame was '
        'lost', (chat) {
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatDateChosen('o1'));
      chat.server
        ..post('lost', date: 'o1', frame: false)
        ..post('heard', date: 'o1');
      chat.async.flushMicrotasks();
      release();
      expect(chat.shown, [2]);

      chat.join(resumed: true);
      expect(chat.shown, [1, 2]);
    });

    _chatTest('a send can be for another than the one shown', (chat) {
      chat
        ..open()
        ..send('hi', date: 'o1')
        ..send('all');

      expect(
        [for (final send in chat.server.sends) send.occurrenceId],
        ['o1', null],
      );
    });

    _chatTest(
      'that goes while too much is read again leaves nothing held',
      (chat) {
        chat.server.fill(2, date: 'o1');
        chat.open();
        chat.server
          ..fill(600, date: 'o1')
          ..hold = () async {
            // After the last page the pass reads, and before the newest.
            if (chat.server.reads.length != EventChatBloc.maxForwardPages) {
              return;
            }
            final rows = chat.server.rows;
            for (final (index, row) in rows.indexed) {
              rows[index] = row.copyWith(
                occurrence: const ChatOccurrenceTag(removed: true),
              );
            }
          };
        chat.join(resumed: true);

        expect(chat.server.reads.last, _read(date: 'o1'));
        expect(chat.shown, isEmpty);
      },
      build: (async) => _Chat(async, date: 'o1'),
    );

    _chatTest('tags what is sent, and shows a send of another date', (chat) {
      chat.server.fill(1);
      chat
        ..open()
        ..add(const EventChatDateChosen('o1'));
      final release = chat.hold();
      chat
        ..send('hi')
        ..add(const EventChatDateChosen('o2'));
      release();

      expect(chat.server.sends.single.occurrenceId, 'o1');
      expect(chat.state.pending, isEmpty);
      expect(chat.shown, isEmpty);
    });

    _chatTest(
      'can be the one opened on',
      (chat) {
        chat.server
          ..fill(1)
          ..fill(1, date: 'o1');
        chat.add(const EventChatOpened());

        expect(chat.server.reads, [_read(date: 'o1')]);
        expect(chat.shown, [2]);
      },
      build: (async) => _Chat(async, date: 'o1'),
    );
  });

  group('what has arrived', () {
    _chatTest("counts each of other people's once", (chat) {
      chat.server.fill(3);
      chat.open();
      chat.server
        ..post('one')
        ..rewrite(4, 'one!')
        ..remove(1)
        ..post('mine', by: FakeEventChatServer.me);
      chat
        ..async.flushMicrotasks()
        ..send('mine too');

      expect(chat.shown, [1, 2, 3, 4, 5, 6]);
      expect(chat.state.arrived, 1);
    });

    _chatTest(
      "messages read again on a rejoin aren't counted as new, and a missed "
      'one is',
      (chat) {
        chat.server.fill(3);
        chat.open();
        chat.server.post('heard');
        chat.async.flushMicrotasks();
        expect(chat.state.arrived, 1);

        chat.server.fill(1);
        chat.join(resumed: true);
        expect(chat.state.arrived, 2);

        chat.join(resumed: true);
        expect(chat.state.arrived, 2);
      },
    );

    _chatTest('counts nothing for a change to a message not held', (chat) {
      chat.server.fill(60);
      chat.open();
      chat.server.rewrite(2, 'changed');
      chat.async.flushMicrotasks();

      expect(chat.shown.first, 11);
      expect(chat.state.arrived, 0);
    });
  });

  group('sending', () {
    _chatTest('shows it waiting, then in the chat, once', (chat) {
      chat.open();
      final release = chat.hold();
      chat.send('hi');
      // Its own frame arrives before its answer.
      expect(chat.state.pending, isEmpty);
      expect(chat.shown, [1]);

      release();
      expect(chat.shown, [1]);
      expect(chat.state.pending, isEmpty);
      for (final state in chat.states) {
        final inChat = state.timeline.messages.length;
        expect(inChat + state.pending.length, lessThanOrEqualTo(1));
      }
    });

    _chatTest(
      'settles on its answer where that comes first',
      (chat) {
        chat.open();
        final release = chat.hold();
        chat.send('hi');
        expect(chat.state.pending.single.draft.text, 'hi');
        expect(chat.state.pending.single.failure, isNull);

        release();
        expect(chat.state.pending, isEmpty);
        expect(chat.shown, [1]);
        expect(chat.state.arrived, 0);
      },
      build: (async) => _Chat(async)..server.onFrame = null,
    );

    _chatTest("someone else's message with its key settles nothing", (chat) {
      chat.open();
      chat.server.sendErrors.add(_offline);
      chat.send('hi');
      chat.server.post('stolen', key: 'key-1');
      chat.async.flushMicrotasks();

      expect(chat.state.pending, hasLength(1));
      expect(chat.state.arrived, 1);
    });

    _chatTest(
      'whose answer was lost is retried with the same key and shows once',
      (chat) {
        chat.open();
        chat.server.lostAnswers = 1;
        chat.send('hi');
        expect(chat.state.pending.single.failure, isNotNull);

        chat.add(const EventChatSendRetried('key-1'));
        expect(chat.server.sends.map((send) => send.key), ['key-1', 'key-1']);
        expect(chat.server.rows, hasLength(1));
        expect(chat.shown, [1]);
        expect(chat.state.pending, isEmpty);
      },
      build: (async) => _Chat(async)..server.onFrame = null,
    );

    _chatTest(
      'whose answer was lost is settled by a read that brings it',
      (chat) {
        chat.open();
        chat.server.lostAnswers = 1;
        chat
          ..send('hi')
          ..add(const EventChatRefreshed());

        expect(chat.state.pending, isEmpty);
        expect(chat.shown, [1]);
      },
      build: (async) => _Chat(async)..server.onFrame = null,
    );

    for (final (what, failure, may) in [
      ('no answer', _offline, true),
      (
        'a 503',
        const EventChatTransientException('x', statusCode: 503),
        true,
      ),
      (
        "an answer that can't be read",
        const EventChatPermanentException('x', statusCode: 201),
        true,
      ),
      (
        'a 429',
        const EventChatTransientException('x', statusCode: 429),
        false,
      ),
      (
        'a 401',
        const EventChatTransientException('x', statusCode: 401),
        false,
      ),
      ('a refusal', _refused(EventChatRefusedException.messageEmpty), false),
    ]) {
      _chatTest('that ends in $what ${may ? 'may' : "can't"} be in the chat', (
        chat,
      ) {
        chat.open();
        chat.server.sendErrors.add(failure);
        chat.send('hi');

        expect(chat.state.pending.single.failure, failure);
        expect(chat.state.pending.single.mayBeSent, may);
      });
    }

    _chatTest(
      'whose answer was lost may be in the chat until the server says not',
      (chat) {
        chat.open();
        chat.server
          ..lostAnswers = 1
          ..sendErrors.addAll([
            null,
            const EventChatTransientException('x', statusCode: 429),
            _refused(EventChatRefusedException.messageEmpty),
          ]);
        chat
          ..send('hi')
          ..add(const EventChatSendRetried('key-1'));
        // Turned away before the server looked for it.
        expect(chat.state.pending.single.mayBeSent, isTrue);

        // It looks for one with the key first, so a refusal says there is none.
        chat.add(const EventChatSendRetried('key-1'));
        expect(chat.state.pending.single.mayBeSent, isFalse);
      },
      build: (async) => _Chat(async)..server.onFrame = null,
    );

    _chatTest('that mentions someone is retried with the same text', (chat) {
      chat.open();
      chat.server.sendErrors.add(_offline);
      final draft = const ChatDraft(
        'hi @',
      ).withMention(at: 3, end: 4, userId: 'ada', name: '*Ada*');
      chat.add(EventChatSent(draft));
      expect(chat.state.pending.single.draft, draft);

      chat.add(const EventChatSendRetried('key-1'));
      expect(chat.server.sends.map((send) => (send.key, send.body)), [
        ('key-1', r'hi <@ada\|\*Ada\*>'),
        ('key-1', r'hi <@ada\|\*Ada\*>'),
      ]);
    });

    _chatTest('goes one at a time, in the order pressed', (chat) {
      chat.server.onFrame = null;
      chat.open();
      final release = chat.hold();
      chat
        ..send('one')
        ..send('two')
        ..send('three');
      expect(chat.server.sends, hasLength(1));
      expect(chat.state.pending, hasLength(3));

      release();
      expect(chat.server.sends.map((send) => send.body), [
        'one',
        'two',
        'three',
      ]);
      expect(chat.shown, [1, 2, 3]);
    });

    _chatTest("a failure doesn't hold up the ones after it", (chat) {
      chat.server.onFrame = null;
      chat.open();
      chat.server.sendErrors.add(_offline);
      final release = chat.hold();
      chat
        ..send('one')
        ..send('two');
      release();

      expect(chat.server.rows.single.body, 'two');
      expect(chat.state.pending.single.draft.text, 'one');
      expect(chat.state.pending.single.failure, _offline);

      chat.add(const EventChatSendDiscarded('key-1'));
      expect(chat.state.pending, isEmpty);
    });

    _chatTest('an error the source never documented fails it too', (chat) {
      chat.open();
      chat.server.sendErrors.add(ArgumentError.value('SECRET', 'body'));
      chat.send('SECRET');

      final failure = chat.state.pending.single.failure;
      expect(failure, isA<EventChatPermanentException>());
      expect('$failure', isNot(contains('SECRET')));
    });

    _chatTest('a reply to a message not found goes again without it', (chat) {
      final parent = chat.server.post('parent');
      chat.open();
      chat.server.sendErrors.add(
        _refused(EventChatRefusedException.replyNotFound, statusCode: 400),
      );
      chat
        ..send('hi', replyTo: parent)
        ..add(const EventChatSendRetried('key-1'));

      expect(chat.server.sends.map((send) => (send.key, send.replyToId)), [
        ('key-1', 'm1'),
        ('key-1', null),
      ]);
    });

    _chatTest('a date not found goes again without it', (chat) {
      chat
        ..open()
        ..add(const EventChatDateChosen('o1'));
      chat.server.sendErrors.add(
        _refused(EventChatRefusedException.occurrenceNotFound, statusCode: 400),
      );
      chat
        ..send('hi')
        ..add(const EventChatSendRetried('key-1'));

      expect(chat.server.sends.map((send) => (send.key, send.occurrenceId)), [
        ('key-1', 'o1'),
        ('key-1', null),
      ]);
      expect(chat.state.pending, isEmpty);
    });

    _chatTest('a waiting reply follows what it answers', (chat) {
      final parent = chat.server.post('SECRET');
      chat.open();
      chat.server.sendErrors.add(_offline);
      chat.send('hi', replyTo: parent);
      expect(chat.state.pending.single.replyTo!.body, 'SECRET');

      chat.server.remove(1);
      chat.async.flushMicrotasks();
      expect(chat.state.pending.single.replyTo!.body, isNull);
      expect(chat.state.pending.single.replyTo!.deletedAt, isNotNull);
    });

    _chatTest("a waiting reply keeps no text it can't check", (chat) {
      final parent = chat.server.post('SECRET');
      chat.open();
      chat.server.sendErrors.add(_offline);
      chat
        ..send('hi', replyTo: parent)
        ..add(const EventChatDateChosen('o1'));
      expect(chat.state.pending.single.replyTo!.isUnavailable, isTrue);

      chat.add(const EventChatDateChosen(null));
      expect(chat.state.pending.single.replyTo!.body, 'SECRET');
    });
  });

  group('editing and deleting', () {
    _chatTest('an edit is on its way, then shows, there and where it is '
        'quoted', (chat) {
      chat.server
        ..post('one', by: FakeEventChatServer.me)
        ..post('answer', replyTo: 'm1');
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatEdited('m1', 'two'));
      expect(chat.state.writing, {'m1'});

      release();
      expect(chat.server.changes.single, (id: 'm1', body: 'two'));
      expect(chat.state.writing, isEmpty);
      expect(chat.state.writeFailure, isNull);
      expect(chat.state.timeline.messages.first.body, 'two');
      expect(chat.state.timeline.messages.last.replyTo!.body, 'two');
    }, build: (async) => _Chat(async)..server.onFrame = null);

    _chatTest('a delete takes the text, there and where it is quoted', (chat) {
      chat.server
        ..post('one', by: FakeEventChatServer.me)
        ..post('answer', replyTo: 'm1');
      chat
        ..open()
        ..add(const EventChatDeleted('m1'));

      expect(chat.server.changes.single, (id: 'm1', body: null));
      expect(chat.state.writing, isEmpty);
      expect(chat.state.timeline.messages.first.isDeleted, isTrue);
      expect(chat.state.timeline.messages.last.replyTo!.body, isNull);
    }, build: (async) => _Chat(async)..server.onFrame = null);

    _chatTest('an answer older than what has arrived changes nothing', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatEdited('m1', 'two'));
      // From another device, after it.
      chat.server.rewrite(1, 'three');
      chat.async.flushMicrotasks();
      release();

      expect(chat.state.timeline.messages.single.body, 'three');
      expect(chat.state.writing, isEmpty);
    });

    _chatTest('an edit whose answer was lost has failed, and can be made '
        'again', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.lostAnswers = 1;
      chat.add(const EventChatEdited('m1', 'two'));
      expect(chat.state.writing, isEmpty);
      expect(chat.state.writeFailure!.messageId, 'm1');
      expect(chat.state.writeFailure!.write, ChatWrite.edit);

      chat.add(const EventChatEdited('m1', 'two'));
      expect(chat.state.writeFailure, isNull);
      expect(chat.state.timeline.messages.single.revision, 2);
    }, build: (async) => _Chat(async)..server.onFrame = null);

    for (final (moment, frame) in [
      ('before the failure', true),
      ('after the failure', false),
    ]) {
      _chatTest('an edit whose answer was lost has not failed where the chat '
          'shows it $moment', (chat) {
        chat.server.post('one', by: FakeEventChatServer.me);
        chat.open();
        if (!frame) chat.server.onFrame = null;
        // The server drops a mention's label.
        chat.server.onStore = (body) => body.replaceAll(r'\|Ada>', '>');
        chat.server.lostAnswers = 1;
        chat.add(const EventChatEdited('m1', r'two <@ada\|Ada>'));
        if (!frame) {
          expect(chat.state.writeFailure!.write, ChatWrite.edit);
          chat.add(const EventChatRefreshed());
        }

        expect(chat.state.timeline.messages.single.body, 'two <@ada>');
        expect(chat.state.writing, isEmpty);
        expect(chat.state.writeFailure, isNull);
      });

      _chatTest('a delete whose answer was lost has not failed where the chat '
          'says so $moment', (chat) {
        chat.server.post('one', by: FakeEventChatServer.me);
        chat.open();
        if (!frame) chat.server.onFrame = null;
        chat.server.lostAnswers = 1;
        chat.add(const EventChatDeleted('m1'));
        if (!frame) {
          expect(chat.state.writeFailure!.write, ChatWrite.delete);
          chat.add(const EventChatRefreshed());
        }

        expect(chat.state.timeline.messages.single.isDeleted, isTrue);
        expect(chat.state.writing, isEmpty);
        expect(chat.state.writeFailure, isNull);
      });
    }

    _chatTest('a message is written once at a time, and others meanwhile', (
      chat,
    ) {
      chat.server
        ..post('one', by: FakeEventChatServer.me)
        ..post('two', by: FakeEventChatServer.me);
      chat.open();
      final release = chat.hold();
      chat
        ..add(const EventChatEdited('m1', 'x'))
        ..add(const EventChatDeleted('m1'))
        ..add(const EventChatDeleted('m2'));
      expect(chat.server.changes, hasLength(2));

      release();
      expect(chat.state.writing, isEmpty);
      expect(chat.state.timeline.messages.first.body, 'x');
      expect(chat.state.timeline.messages.last.isDeleted, isTrue);
    });

    for (final (why, body) in [
      ('the text it had', 'one'),
      ('other text', 'three'),
    ]) {
      _chatTest('an edit has failed while the chat shows $why', (chat) {
        chat.server.post('one', by: FakeEventChatServer.me);
        chat.open();
        chat.server.changeErrors.add(_offline);
        chat.add(const EventChatEdited('m1', 'two'));
        if (body != 'one') chat.server.rewrite(1, body);
        chat.add(const EventChatRefreshed());

        expect(chat.state.timeline.messages.single.body, body);
        expect(chat.state.writeFailure!.exception, _offline);
      });
    }

    _chatTest('an edit back to the text the chat still shows has failed', (
      chat,
    ) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.changeErrors.add(_offline);
      chat
        ..add(const EventChatEdited('m1', 'one'))
        ..add(const EventChatRefreshed());

      expect(chat.state.writeFailure!.exception, _offline);
    });

    _chatTest('a failure stays until it is dismissed', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.changeErrors.add(_offline);
      chat
        ..add(const EventChatEdited('m1', 'two'))
        ..add(const EventChatRefreshed());
      expect(chat.state.writeFailure!.exception, _offline);

      chat.add(const EventChatWriteFailureDismissed());
      expect(chat.state.writeFailure, isNull);
    });

    _chatTest('an edit of a message found deleted reads what it missed', (
      chat,
    ) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.remove(1, frame: false);
      chat.add(const EventChatEdited('m1', 'two'));

      expect(chat.server.reads, hasLength(1));
      expect(chat.state.timeline.messages.single.isDeleted, isTrue);
      expect(
        chat.state.writeFailure!.exception,
        isA<EventChatRefusedException>().having(
          (e) => e.code,
          'code',
          EventChatRefusedException.messageDeleted,
        ),
      );
    });

    _chatTest('one still out when the chat has closed and opened again holds '
        'back the next of its message, so that the last text wins', (chat) {
      chat.server
        ..post('first', by: FakeEventChatServer.me)
        ..post('other', by: FakeEventChatServer.me);
      chat.open();
      final release = chat.holdChanges();
      chat
        ..add(const EventChatEdited('m1', 'second'))
        ..reopen()
        ..add(const EventChatEdited('m1', 'third'))
        ..add(const EventChatEdited('m2', 'another'));
      expect(chat.server.changes, [
        (id: 'm1', body: 'second'),
        (id: 'm2', body: 'another'),
      ]);
      expect(chat.state.writing, {'m1', 'm2'});

      release();
      expect(chat.server.changes.last, (id: 'm1', body: 'third'));
      expect(chat.state.writing, {'m1', 'm2'});

      release();
      release();
      expect(chat.state.writing, isEmpty);
      expect(chat.state.timeline.messages.first.body, 'third');
      expect(chat.server.rows.first.body, 'third');
    });

    _chatTest('a refusal that ends the chat closes it, and nothing is left '
        'on its way', (chat) {
      chat.server
        ..post('one', by: FakeEventChatServer.me)
        ..post('two', by: FakeEventChatServer.me);
      chat.open();
      final release = chat.hold();
      chat.add(const EventChatEdited('m1', 'x'));
      chat.server
        ..hold = null
        ..changeErrors.add(_refused(EventChatRefusedException.off));
      chat.add(const EventChatDeleted('m2'));
      expect(chat.state.access, ChatAccess.off);
      expect(chat.state.writing, isEmpty);
      expect(chat.state.writeFailure, isNull);

      release();
      expect(chat.state.timeline.messages, isEmpty);
      expect(chat.state.writeFailure, isNull);

      chat.add(const EventChatDeleted('m2'));
      expect(chat.server.changes, hasLength(2), reason: 'closed');
    });

    _chatTest('an edit refused for a mute stops posting too, and its end '
        'allows both', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.changeErrors.add(
        _refused(
          EventChatRefusedException.muted,
          mutedUntil: chat.now().add(const Duration(hours: 1)),
        ),
      );
      chat.add(const EventChatEdited('m1', 'two'));
      expect(chat.state.edit.refusal, EventChatRefusedException.muted);
      expect(chat.state.post.refusal, EventChatRefusedException.muted);

      chat.async.elapse(const Duration(hours: 1));
      expect(chat.state.edit.allowed, isTrue);
      expect(chat.state.post.allowed, isTrue);
    });

    _chatTest("an edit's late refusal changes nothing the topic has said "
        'since', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.changeErrors.add(
        _refused(
          EventChatRefusedException.muted,
          mutedUntil: chat.now().add(const Duration(hours: 1)),
        ),
      );
      final release = chat.hold();
      final longer = chat.now().add(const Duration(hours: 3));
      chat
        ..add(const EventChatEdited('m1', 'two'))
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(
              postRefusal: EventChatRefusedException.muted,
              mutedUntil: longer,
            ),
          ),
        );
      release();
      expect(chat.state.writeFailure, isNotNull);
      expect(chat.state.edit.mutedUntil, longer);
      expect(chat.state.post.mutedUntil, longer);
    });

    _chatTest('a mute of edits alone ends while posting is allowed', (chat) {
      chat
        ..open()
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(
              editRefusal: EventChatRefusedException.muted,
              mutedUntil: chat.now().add(const Duration(hours: 1)),
            ),
          ),
        );
      expect(chat.state.edit.allowed, isFalse);
      expect(chat.state.post.allowed, isTrue);

      chat.async.elapse(const Duration(hours: 1));
      expect(chat.state.edit.allowed, isTrue);
      expect(chat.state.topicState!.edit.allowed, isTrue);
      expect(chat.async.pendingTimers, isEmpty);
    });

    _chatTest('a role that may not edit still posts', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      chat.open();
      chat.server.changeErrors.add(
        _refused(EventChatRefusedException.editNotAllowed),
      );
      chat.add(const EventChatEdited('m1', 'two'));
      expect(chat.state.edit.allowed, isFalse);
      expect(chat.state.post.allowed, isTrue);

      chat.add(const EventChatRefreshed());
      expect(chat.state.edit.allowed, isTrue);
    });

    test('nothing is written for a session that moved', () {
      fakeAsync((async) {
        var confirmed = true;
        final chat = _Chat(async, confirm: () => confirmed);
        chat.server.post('one', by: FakeEventChatServer.me);
        chat.open();
        confirmed = false;
        chat.add(const EventChatDeleted('m1'));

        expect(chat.server.changes, isEmpty);
        expect(chat.state.writing, isEmpty);
        expect(chat.state.writeFailure, isNotNull);
        unawaited(chat.bloc.close());
        async.flushMicrotasks();
      });
    });
  });

  group('reacting', () {
    const muted = EventChatRefusedException.muted;
    ChatReacted asked(String emoji, {bool on = true, String id = 'm1'}) =>
        (id: id, emoji: emoji, on: on);

    _chatTest('shows at once, and stays once the server has it', (chat) {
      chat.server.post('hi');
      chat.open();
      final release = chat.holdReactions();

      chat.react('m1', _up);
      expect(chat.reactionsOf(1), {
        _up: ['me'],
      });
      expect(chat.server.rows.single.reactions, isEmpty);
      expect(chat.state.writing, isEmpty);

      release();
      expect(chat.server.rows.single.reactions, hasLength(1));
      expect(chat.state.reacting, isEmpty);
      expect(
        chat.states.every((state) {
          final shown = shownReactions(
            state.timeline.messages.single,
            viewerId: 'me',
            reacting: state.reacting,
          );
          return shown!.length == 1;
        }),
        isTrue,
        reason: 'it went away for a moment',
      );
    });

    _chatTest('one taken back goes at once', (chat) {
      chat.server
        ..post('hi')
        ..reactAs(1, 'me', _up);
      chat.open();
      final release = chat.holdReactions();

      chat.react('m1', _up, on: false);
      expect(chat.reactionsOf(1), isEmpty);

      release();
      expect(chat.server.rows.single.reactions, isEmpty);
      expect(chat.state.reacting, isEmpty);
    });

    for (final (what, error) in <(String, EventChatException)>[
      ('that got no answer', _offline),
      (
        'refused',
        _refused(EventChatRefusedException.tooManyReactions, statusCode: 409),
      ),
    ]) {
      _chatTest('one $what goes back, and says why', (chat) {
        chat.server.post('hi');
        chat.open();
        chat.server.reactionErrors.add(error);
        chat.react('m1', _up);

        expect(chat.reactionsOf(1), isEmpty);
        expect(chat.state.reacting, isEmpty);
        expect(
          chat.state.writeFailure,
          ChatWriteFailure(
            messageId: 'm1',
            write: ChatWrite.react,
            exception: error,
            emoji: _up,
          ),
        );
      });
    }

    _chatTest('a failure to take one back says so, and goes with the next '
        'reaction', (chat) {
      chat.server
        ..post('hi')
        ..reactAs(1, 'me', _up);
      chat.open();
      chat.server.reactionErrors.add(_offline);
      chat.react('m1', _up, on: false);

      expect(chat.reactionsOf(1), {
        _up: ['me'],
      });
      expect(chat.state.writeFailure!.write, ChatWrite.unreact);

      final release = chat.holdReactions();
      chat.react('m1', _dice);
      expect(chat.state.writeFailure, isNull);
      release();
    });

    _chatTest("leaves an edit's failure to be read", (chat) {
      chat.server.post('hi', by: FakeEventChatServer.me);
      chat.open();
      chat.server.changeErrors.add(_offline);
      chat
        ..add(const EventChatEdited('m1', 'ho'))
        ..react('m1', _up);

      expect(chat.reactionsOf(1), hasLength(1));
      expect(chat.state.writeFailure!.write, ChatWrite.edit);
    });

    _chatTest('on, off and on again while the first is out sends one', (chat) {
      chat.server.post('hi');
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..react('m1', _up, on: false)
        ..react('m1', _up);
      release();

      expect(chat.server.reacted, [asked(_up)]);
      expect(chat.reactionsOf(1), hasLength(1));
      expect(chat.state.reacting, isEmpty);
    });

    _chatTest('on and off while the first is out sends two, in turn', (chat) {
      chat.server.post('hi');
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..react('m1', _up, on: false);
      expect(chat.server.reacted, [asked(_up)]);
      expect(chat.reactionsOf(1), isEmpty);

      release();
      expect(chat.server.reacted, [asked(_up), asked(_up, on: false)]);
      expect(chat.reactionsOf(1), isEmpty);

      release();
      expect(chat.server.rows.single.reactions, isEmpty);
      expect(chat.state.reacting, isEmpty);
      expect(chat.server.reacted, hasLength(2));
    });

    _chatTest('two emoji on one message go at once, beside an edit of it', (
      chat,
    ) {
      chat.server.post('hi', by: FakeEventChatServer.me);
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..react('m1', _dice)
        ..add(const EventChatEdited('m1', 'ho'));

      expect(chat.server.reacted, [asked(_up), asked(_dice)]);
      expect(chat.server.rows.single.body, 'ho');
      release();
      expect(chat.reactionsOf(1).keys, [_up, _dice]);
      release();
      expect(chat.reactionsOf(1).keys, [_up, _dice]);
      expect(chat.state.reacting, isEmpty);
    });

    _chatTest('an older copy that lands meanwhile takes nothing away', (chat) {
      final before = chat.server.post('hi');
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..hear(chatFrame('chat:message_created', before));
      expect(chat.reactionsOf(1), hasLength(1));

      release();
      chat.hear(chatFrame('chat:message_created', before));
      expect(chat.reactionsOf(1), hasLength(1));
    });

    _chatTest("someone else's lands beside it", (chat) {
      chat.server.post('hi');
      chat.open();
      final release = chat.holdReactions();
      chat.react('m1', _up);
      chat.server.reactAs(1, 'ada', _up);
      chat.async.flushMicrotasks();
      expect(chat.reactionsOf(1), {
        _up: ['ada', 'me'],
      });
      release();
      expect(chat.reactionsOf(1), {
        _up: ['ada', 'me'],
      });
    });

    _chatTest('a mute refusal stops posting', (chat) {
      chat.server.post('hi');
      chat.open();
      chat.server.reactionErrors.add(_refused(muted));
      chat.react('m1', _up);

      expect(chat.state.post.refusal, muted);
      expect(chat.state.writeFailure!.write, ChatWrite.react);
    });

    _chatTest('one refused because there is no chat closes it', (chat) {
      chat.server.post('hi');
      chat.open();
      chat.server.reactionErrors.add(_refused(EventChatRefusedException.off));
      chat.react('m1', _up);

      expect(chat.state.access, ChatAccess.off);
      expect(chat.state.reacting, isEmpty);
      expect(chat.state.writeFailure, isNull);
    });

    for (final late in [false, true]) {
      _chatTest(
        'a lost answer whose frame arrives ${late ? 'after' : 'before'} it '
        'is no failure',
        (chat) {
          chat.server
            ..post('hi')
            ..lostAnswers = 1;
          chat.open();
          final onFrame = chat.server.onFrame!;
          final frames = <LiveTopicFrame>[];
          if (late) chat.server.onFrame = frames.add;
          chat.react('m1', _up);

          if (late) {
            expect(chat.state.writeFailure, isNotNull);
            frames.forEach(onFrame);
            chat.async.flushMicrotasks();
          }
          expect(chat.reactionsOf(1), hasLength(1));
          expect(chat.state.writeFailure, isNull);
        },
      );
    }

    _chatTest('a failure goes once the message is deleted', (chat) {
      chat.server.post('hi');
      chat.open();
      chat.server.reactionErrors.add(_offline);
      chat.react('m1', _up);
      expect(chat.state.writeFailure, isNotNull);

      chat.server.remove(1);
      chat.async.flushMicrotasks();
      expect(chat.state.writeFailure, isNull);
    });

    _chatTest('one to a message that was deleted reads what is left', (chat) {
      chat.server
        ..post('hi')
        ..reactAs(1, 'ada', _dice);
      chat.open();
      chat.server.remove(1, frame: false);
      chat.react('m1', _up);

      expect(chat.server.reads, isNotEmpty);
      expect(chat.state.timeline.messages.single.isDeleted, isTrue);
      expect(chat.reactionsOf(1), isEmpty);
      expect(chat.state.writeFailure, isNull);
    });

    group('on, then off while the first is out', () {
      _chatTest('sends nothing more where the first was refused', (chat) {
        chat.server.post('hi');
        chat.open();
        chat.server.reactionErrors.add(
          _refused(EventChatRefusedException.tooManyReactions, statusCode: 409),
        );
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..react('m1', _up, on: false);
        release();

        expect(chat.server.reacted, [asked(_up)]);
        expect(chat.state.reacting, isEmpty);
        expect(chat.state.writeFailure, isNull);
        expect(chat.reactionsOf(1), isEmpty);
      });

      _chatTest("still learns of a mute from the first's refusal", (chat) {
        chat.server.post('hi');
        chat.open();
        chat.server.reactionErrors.add(_refused(muted));
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..react('m1', _up, on: false);
        release();

        expect(chat.state.post.refusal, muted);
        expect(chat.state.writeFailure, isNull);
      });

      _chatTest('sends the second where the answer to the first was lost', (
        chat,
      ) {
        chat.server
          ..post('hi')
          ..lostAnswers = 1;
        chat.open();
        chat.server.onFrame = null;
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..react('m1', _up, on: false);
        release();
        expect(chat.server.reacted, [asked(_up), asked(_up, on: false)]);

        release();
        expect(chat.server.rows.single.reactions, isEmpty);
        expect(chat.state.reacting, isEmpty);
        expect(chat.state.writeFailure, isNull);
      });
    });

    _chatTest('on, off and on again sends the last, where nobody knows what '
        'became of the first and the second was not taken', (chat) {
      chat.server
        ..post('hi')
        ..reactionErrors.addAll(const [
          _offline,
          EventChatTransientException('throttled', statusCode: 429),
        ]);
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..react('m1', _up, on: false);
      release();
      chat.react('m1', _up);
      release();
      release();

      expect(chat.server.reacted, [
        asked(_up),
        asked(_up, on: false),
        asked(_up),
      ]);
      expect(chat.server.rows.single.reactions, hasLength(1));
      expect(chat.state.reacting, isEmpty);
      expect(chat.state.writeFailure, isNull);
    });

    group('changed while the first is out, whose answer and frame are lost, '
        'and then not taken,', () {
      for (final (name, before, on) in [
        ('taking it back', false, true),
        ('adding it again', true, false),
      ]) {
        _chatTest('$name says that it failed, and still does once the chat '
            'shows what became of the first', (chat) {
          chat.server.post('hi');
          if (before) chat.server.reactAs(1, 'me', _up);
          chat.open();
          chat.server
            ..onFrame = null
            ..lostAnswers = 1
            ..reactionErrors.addAll([null, _offline]);
          final release = chat.holdReactions();
          chat
            ..react('m1', _up, on: on)
            ..react('m1', _up, on: !on);
          release();
          release();

          final wrote = on ? ChatWrite.unreact : ChatWrite.react;
          expect(chat.server.reacted, [
            asked(_up, on: on),
            asked(_up, on: !on),
          ]);
          expect(chat.state.reacting, isEmpty);
          expect(chat.state.writeFailure?.write, wrote);

          void hearIt() => chat.hear(
            chatFrame('chat:reaction_changed', chat.server.rows.single),
          );
          hearIt();
          expect(chat.reactionsOf(1), hasLength(on ? 1 : 0));
          expect(chat.state.writeFailure?.write, wrote);

          chat.server.reactAs(1, 'me', _up, on: !on);
          hearIt();
          expect(chat.reactionsOf(1), hasLength(on ? 0 : 1));
          expect(chat.state.writeFailure, isNull);
        });
      }

      _chatTest("isn't settled by a change of someone else's from before it", (
        chat,
      ) {
        chat.server.post('hi');
        chat.open();
        chat.server
          ..lostAnswers = 1
          ..reactionErrors.addAll([null, _offline]);
        final release = chat.holdReactions();
        chat.react('m1', _up);
        chat.server
          ..reactAs(1, 'ada', _dice)
          ..onFrame = null;
        chat.react('m1', _up, on: false);
        release();
        release();

        expect(chat.reactionsOf(1).keys, [_dice]);
        expect(chat.state.writeFailure?.write, ChatWrite.unreact);
      });
    });

    _chatTest('one the chat has already, asked for again in vain, is no '
        'failure', (chat) {
      chat.server
        ..post('hi')
        ..reactAs(1, 'me', _up);
      chat.open();
      chat.server.reactionErrors.add(_offline);
      chat.react('m1', _up);

      expect(chat.server.reacted, hasLength(1));
      expect(chat.reactionsOf(1), hasLength(1));
      expect(chat.state.writeFailure, isNull);
    });

    _chatTest('learns of a mute from a refusal it goes on after', (chat) {
      chat.server
        ..post('hi')
        ..reactionErrors.addAll([_offline, _refused(muted)]);
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..react('m1', _up, on: false);
      release();
      chat.react('m1', _up);
      release();

      expect(chat.server.reacted, hasLength(3));
      expect(chat.state.post.refusal, muted);
      release();
    });

    group('one still out when the chat has closed and opened again', () {
      _chatTest('is no longer shown, and its answer changes nothing', (chat) {
        chat.server
          ..post('hi')
          ..onFrame = null;
        chat.open();
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..reopen();
        expect(chat.state.reacting, isEmpty);
        expect(chat.reactionsOf(1), isEmpty);

        release();
        expect(chat.server.rows.single.reactions, hasLength(1));
        expect(chat.state.reacting, isEmpty);
        expect(chat.reactionsOf(1), isEmpty);
      });

      _chatTest('holds back the next for it, so that the last wish wins', (
        chat,
      ) {
        chat.server.post('hi');
        chat.open();
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..reopen()
          ..react('m1', _up)
          ..react('m1', _up, on: false);
        expect(chat.server.reacted, hasLength(1));
        expect(chat.reactionsOf(1), isEmpty);

        release();
        expect(chat.server.reacted, [
          (id: 'm1', emoji: _up, on: true),
          (id: 'm1', emoji: _up, on: false),
        ]);
        expect(chat.reactionsOf(1), isEmpty);

        release();
        expect(chat.server.rows.single.reactions, isEmpty);
        expect(chat.state.reacting, isEmpty);
        expect(chat.reactionsOf(1), isEmpty);
      });

      _chatTest('lets the next go once it has failed', (chat) {
        chat.server.post('hi');
        chat.open();
        chat.server.reactionErrors.add(_offline);
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..reopen()
          ..react('m1', _up);
        expect(chat.server.reacted, hasLength(1));

        release();
        expect(chat.server.reacted, hasLength(2));
        expect(chat.state.writeFailure, isNull);

        release();
        expect(chat.state.reacting, isEmpty);
        expect(chat.reactionsOf(1), hasLength(1));
      });

      _chatTest('holds back nothing of another emoji', (chat) {
        chat.server.post('hi');
        chat.open();
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..reopen()
          ..react('m1', _dice);
        expect(chat.server.reacted, hasLength(2));
        release();
        release();
        expect(chat.reactionsOf(1), hasLength(2));
      });

      _chatTest('sends nothing held back for it once the chat closes again', (
        chat,
      ) {
        chat.server.post('hi');
        chat.open();
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..reopen()
          ..react('m1', _up, on: false)
          ..reopen();
        release();

        expect(chat.server.reacted, hasLength(1));
        expect(chat.state.reacting, isEmpty);
        expect(chat.reactionsOf(1), hasLength(1));
      });
    });

    _chatTest('one out is kept while the date changes', (chat) {
      chat.server.post('hi', date: 'o1');
      chat.open();
      final release = chat.holdReactions();
      chat
        ..react('m1', _up)
        ..add(const EventChatDateChosen('o1'));
      expect(chat.reactionsOf(1), hasLength(1));
      release();
      expect(chat.reactionsOf(1), hasLength(1));
      expect(chat.state.reacting, isEmpty);
    });

    _chatTest('does nothing to a message that takes none', (chat) {
      chat.server
        ..post('deleted')
        ..remove(1)
        ..servesReactions = false
        ..post('from an older server');
      chat
        ..open()
        ..react('m1', _up)
        ..react('m2', _up)
        ..react('m9', _up);

      expect(chat.server.reacted, isEmpty);
      expect(chat.states, isEmpty);
    });

    test('does nothing for a viewer nobody can name', () {
      fakeAsync((async) {
        final server = FakeEventChatServer()..post('hi');
        final bloc = EventChatBloc(
          eventId: 'e1',
          remote: server,
          viewerUserId: () => null,
          moderatesByRole: () => false,
        )..add(const EventChatOpened());
        async.flushMicrotasks();
        bloc.add(const EventChatReactionToggled('m1', _up, on: true));
        async.flushMicrotasks();

        expect(server.reacted, isEmpty);
        expect(bloc.state.reacting, isEmpty);
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    test('sends nothing for a session that moved, or after close', () {
      fakeAsync((async) {
        var yours = true;
        final chat = _Chat(async, confirm: () => yours);
        chat.server.post('hi');
        chat.open();
        yours = false;
        chat.react('m1', _up);
        expect(chat.server.reacted, isEmpty);
        expect(chat.state.writeFailure, isNotNull);

        yours = true;
        final release = chat.holdReactions();
        chat
          ..react('m1', _up)
          ..react('m1', _up, on: false);
        unawaited(chat.bloc.close());
        async.flushMicrotasks();
        final last = chat.states.length;
        release();
        expect(chat.server.reacted, [asked(_up)]);
        expect(chat.states, hasLength(last));
      });
    });

    _chatTest('prints no emoji', (chat) {
      chat.server.post('hi');
      chat.open();
      chat.server.reactionErrors.add(_offline);
      chat.react('m1', _up);
      final release = chat.holdReactions();
      final failure = chat.state.writeFailure!;
      chat.react('m1', _dice);

      expect('${chat.state}', contains('reacting: 1'));
      for (final object in [
        const EventChatReactionToggled('m1', _up, on: true),
        failure,
        chat.state,
        chat.states,
      ]) {
        expect('$object', isNot(anyOf(contains(_up), contains(_dice))));
      }
      release();
    });
  });

  group('access', () {
    for (final (code, access) in [
      (EventChatRefusedException.off, ChatAccess.off),
      (EventChatRefusedException.readNotAllowed, ChatAccess.notAllowed),
      (EventChatRefusedException.userRequired, ChatAccess.notAllowed),
      (EventChatRefusedException.notFound, ChatAccess.notFound),
    ]) {
      _chatTest('a read or a send refused $code closes the chat', (chat) {
        chat.server.fill(60);
        chat.open();
        chat.server.readErrors.add(_refused(code));
        chat.add(const EventChatRefreshed());
        expect(chat.state.access, access);
        expect(chat.shown, isEmpty);

        chat.add(const EventChatRefreshed());
        expect(chat.state.access, ChatAccess.open);
        chat.server.readErrors.add(_refused(code));
        chat.add(const EventChatOlderRequested());
        expect(chat.state.access, access);

        chat
          ..add(const EventChatRefreshed())
          ..server.sendErrors.add(_refused(code))
          ..send('hi');
        expect(chat.state.access, access);
        expect(chat.state.pending, isEmpty);
      });
    }

    for (final (code, access) in [
      (EventChatRefusedException.off, ChatAccess.off),
      ('LIVE_TOPIC_NOT_FOUND', ChatAccess.notFound),
    ]) {
      _chatTest('the topic lost with $code closes the chat', (chat) {
        chat.server.fill(2);
        chat
          ..open()
          ..hear(LiveTopicLost(code: code));

        expect(chat.state.access, access);
        expect(chat.state.live, ChatLive.none);
        expect(chat.shown, isEmpty);
        expect(chat.server.reads, isEmpty);
      });
    }

    _chatTest('losing the chat clears its messages and those still sending', (
      chat,
    ) {
      final parent = chat.server.post('SECRET');
      chat.server.onFrame = null;
      chat.open();
      final release = chat.hold();
      chat
        ..send('SECRET', replyTo: parent)
        ..send('SECRET')
        ..hear(const LiveTopicLost(code: EventChatRefusedException.off));

      expect(chat.state.timeline.messages, isEmpty);
      expect(chat.state.pending, isEmpty);
      expect(chat.topics!.isFollowed, isFalse);

      release();
      expect(chat.state.timeline.messages, isEmpty);
      expect(chat.server.sends, hasLength(1), reason: 'the second never went');
    });

    _chatTest('a page that arrives after the chat closed leaves nothing', (
      chat,
    ) {
      chat.server.fill(2);
      chat.open();
      final release = chat.hold();
      chat
        ..add(const EventChatRefreshed())
        ..hear(const LiveTopicLost(code: EventChatRefusedException.off));
      release();

      expect(chat.state.access, ChatAccess.off);
      expect(chat.state.timeline, const ChatTimeline.empty());
    });

    _chatTest('a topic that refuses the reader asks REST, which decides', (
      chat,
    ) {
      chat.server.fill(2);
      chat
        ..open()
        ..hear(
          const LiveTopicLost(code: EventChatRefusedException.readNotAllowed),
        );
      expect(chat.server.reads, [_read(after: 0, limit: 100)]);
      expect(chat.state.access, ChatAccess.open);
      expect(chat.state.live, ChatLive.none);
      expect(chat.shown, [1, 2]);

      chat.server.readErrors.add(
        _refused(EventChatRefusedException.readNotAllowed),
      );
      chat.add(const EventChatRefreshed());
      expect(chat.state.access, ChatAccess.notAllowed);
    });

    _chatTest('any other loss leaves the chat open, and a refresh follows', (
      chat,
    ) {
      chat.server.fill(2);
      chat
        ..open()
        ..hear(const LiveTopicLost(code: 'LIVE_TOPIC_LIMIT_REACHED'));

      expect(chat.state.live, ChatLive.none);
      expect(chat.state.access, ChatAccess.open);
      expect(chat.shown, [1, 2]);
      expect(chat.state.topicState, isNull);

      chat.add(const EventChatRefreshed());
      expect(chat.topics!.isFollowed, isTrue);
      expect(chat.state.live, ChatLive.connecting);
    });

    _chatTest('an interruption keeps the messages and the composer', (chat) {
      chat.server.fill(2);
      chat.open();
      final before = chat.state;
      chat.hear(const LiveTopicInterrupted(statusCode: 401));

      expect(chat.state, before.copyWith(live: ChatLive.interrupted));
    });

    _chatTest(
      'a session not confirmed reads and sends nothing',
      (chat) {
        chat
          ..add(const EventChatOpened())
          ..send('hi');

        expect(chat.server.reads, isEmpty);
        expect(chat.server.sends, isEmpty);
        expect(chat.state.readFailure, isNotNull);
        expect(chat.state.pending.single.failure, isNotNull);
      },
      build: (async) => _Chat(async, confirm: () => false),
    );

    test('an answer of a session that moved is not used', () {
      fakeAsync((async) {
        var yours = true;
        final chat = _Chat(async, confirm: () => yours);
        chat.server.fill(2);
        final release = chat.hold();
        chat.add(const EventChatOpened());
        yours = false;
        release();

        expect(chat.shown, isEmpty);
        expect(chat.state.readFailure, isNotNull);
        unawaited(chat.bloc.close());
        async.flushMicrotasks();
      });
    });
  });

  group('posting', () {
    const muted = EventChatRefusedException.muted;

    _chatTest('follows the topic state, before the first join too', (chat) {
      chat
        ..add(const EventChatOpened())
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(
              postRefusal: EventChatRefusedException.readOnly,
              moderates: true,
            ),
          ),
        );
      expect(chat.state.post.allowed, isFalse);
      expect(chat.state.post.refusal, EventChatRefusedException.readOnly);
      expect(chat.state.moderates, isTrue);
      expect(chat.state.live, ChatLive.connecting);

      chat
        ..hear(const LiveTopicStateChanged(state: {'post': 'what'}))
        ..hear(const LiveTopicStateChanged(state: null));
      expect(chat.state.post.allowed, isFalse);

      chat.join();
      expect(chat.state.post.allowed, isTrue);
      expect(chat.state.moderates, isFalse);
    });

    _chatTest(
      'moderating follows the role until the topic says',
      (chat) {
        chat.add(const EventChatOpened());
        expect(chat.state.moderates, isTrue);
        chat.join();
        expect(chat.state.moderates, isFalse);
      },
      build: (async) => _Chat(async, moderatesByRole: true),
    );

    _chatTest('a role heard of late says who moderates, until the topic does', (
      chat,
    ) {
      chat.add(const EventChatOpened());
      expect(chat.state.moderates, isFalse);

      chat
        ..moderatesByRole = true
        ..add(const EventChatRoleHeard());
      expect(chat.state.moderates, isTrue);

      chat
        ..join()
        ..add(const EventChatRoleHeard());
      expect(chat.state.moderates, isFalse);
    });

    _chatTest("a refusal that crossed the topic's unmute stops neither posting "
        'nor editing', (chat) {
      chat.server.post('one', by: FakeEventChatServer.me);
      for (final (errors, write) in [
        (chat.server.sendErrors, () => chat.send('hi')),
        (
          chat.server.changeErrors,
          () => chat.add(const EventChatEdited('m1', 'two')),
        ),
      ]) {
        chat
          ..open()
          ..hear(
            LiveTopicStateChanged(state: chatTopicJson(postRefusal: muted)),
          );
        errors.add(_refused(muted));
        final release = chat.hold();
        write();
        chat.hear(LiveTopicStateChanged(state: chatTopicJson()));
        release();
        expect(chat.state.post.allowed, isTrue);
        expect(chat.state.edit.allowed, isTrue);
      }
      expect(chat.state.pending.single.failure, isNotNull);
      expect(chat.state.writeFailure, isNotNull);
    });

    _chatTest('a refusal newer than what the topic said counts, until a '
        'refresh', (chat) {
      chat.open();
      chat.server.sendErrors.add(_refused(muted));
      chat.send('hi');
      expect(chat.state.post.refusal, muted);
      expect(chat.state.edit.refusal, muted);

      chat.add(const EventChatRefreshed());
      expect(chat.state.post.allowed, isTrue);
    });

    _chatTest('a refusal counts where the topic spoke during the send and was '
        'then interrupted', (chat) {
      chat.open();
      chat.server.sendErrors.add(_refused(muted));
      final release = chat.hold();
      chat
        ..send('hi')
        ..hear(LiveTopicStateChanged(state: chatTopicJson()))
        ..hear(const LiveTopicInterrupted());
      release();
      expect(chat.state.post.refusal, muted);
    });

    _chatTest('a refresh keeps the end of the mute the topic told of', (chat) {
      final end = chat.now().add(const Duration(hours: 1));
      chat
        ..open()
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(postRefusal: muted, mutedUntil: end),
          ),
        );
      chat.server.sendErrors.add(_refused(muted));
      chat
        ..send('hi')
        ..add(const EventChatRefreshed());
      expect(chat.state.post.mutedUntil, end);

      chat.async.elapse(const Duration(hours: 1));
      expect(chat.state.post.allowed, isTrue);
    });

    for (final code in [
      muted,
      EventChatRefusedException.readOnly,
      EventChatRefusedException.postNotAllowed,
    ]) {
      _chatTest(
        'a send refused $code says so, until a refresh with no topic',
        (chat) {
          chat.open();
          chat.server.sendErrors.add(_refused(code));
          chat.send('hi');

          expect(
            chat.state.post,
            ChatPermission(allowed: false, refusal: code),
          );
          expect(chat.state.pending.single.draft.text, 'hi');

          chat.add(const EventChatRefreshed());
          expect(chat.state.post.allowed, isTrue);
        },
        build: (async) => _Chat(async, live: false),
      );
    }

    _chatTest('at the end of a host mute posting is allowed with no frame', (
      chat,
    ) {
      chat
        ..open()
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(
              postRefusal: muted,
              mutedUntil: chat.now().add(const Duration(hours: 1)),
            ),
          ),
        );
      chat.async.elapse(const Duration(minutes: 59));
      expect(chat.state.post.allowed, isFalse);
      expect(chat.state.topicState!.edit.allowed, isFalse);

      chat.async.elapse(const Duration(minutes: 1));
      expect(chat.state.post.allowed, isTrue);
      expect(chat.state.topicState!.edit.allowed, isTrue);
    });

    _chatTest('a late refusal changes nothing the topic has said since', (
      chat,
    ) {
      final first = chat.now().add(const Duration(hours: 1));
      for (final since in [
        chatTopicJson(
          postRefusal: muted,
          mutedUntil: chat.now().add(const Duration(hours: 3)),
        ),
        chatTopicJson(postRefusal: muted),
        chatTopicJson(postRefusal: EventChatRefusedException.readOnly),
      ]) {
        chat.open();
        chat.server.sendErrors.add(_refused(muted, mutedUntil: first));
        final release = chat.hold();
        chat
          ..send('hi')
          ..hear(LiveTopicStateChanged(state: since));
        final said = chat.state.post;
        release();
        expect(chat.state.pending.last.failure, isNotNull);
        expect(chat.state.post, said);
        chat.hear(LiveTopicStateChanged(state: chatTopicJson()));
      }
    });

    _chatTest("a late refusal's end doesn't lift the longer mute the topic "
        'told of before it was interrupted', (chat) {
      final first = chat.now().add(const Duration(hours: 1));
      final longer = chat.now().add(const Duration(hours: 3));
      chat.open();
      chat.server.sendErrors.add(_refused(muted, mutedUntil: first));
      final release = chat.hold();
      chat
        ..send('hi')
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(postRefusal: muted, mutedUntil: longer),
          ),
        )
        ..hear(const LiveTopicInterrupted());
      release();
      expect(chat.state.post.mutedUntil, first);

      chat.async.elapse(const Duration(hours: 1));
      expect(chat.state.post.mutedUntil, longer);
      expect(chat.state.topicState!.post.mutedUntil, longer);
      expect(chat.state.topicState!.edit.mutedUntil, longer);

      chat.async.elapse(const Duration(hours: 2));
      expect(chat.state.post.allowed, isTrue);
      expect(chat.state.topicState!.post.allowed, isTrue);
      expect(chat.state.topicState!.edit.allowed, isTrue);
      expect(chat.async.pendingTimers, isEmpty);
    });

    _chatTest("a host mute ending in 30 days doesn't end today", (chat) {
      chat.open();
      chat.server.sendErrors.add(
        _refused(muted, mutedUntil: chat.now().add(const Duration(days: 30))),
      );
      chat.send('hi');

      for (var day = 0; day < 30; day++) {
        expect(chat.state.post.allowed, isFalse, reason: 'day $day');
        expect(
          chat.async.pendingTimers.map((timer) => timer.duration),
          [EventChatBloc.muteStep],
          reason: 'day $day',
        );
        chat.async.elapse(const Duration(days: 1));
      }
      expect(chat.state.post.allowed, isTrue);
      expect(chat.async.pendingTimers, isEmpty);
    });

    _chatTest('a mute lifted by a state change starts no second timer', (chat) {
      LiveTopicStateChanged mute(Duration length) => LiveTopicStateChanged(
        state: chatTopicJson(
          postRefusal: muted,
          mutedUntil: chat.now().add(length),
        ),
      );
      chat
        ..open()
        ..hear(mute(const Duration(hours: 2)))
        ..hear(mute(const Duration(hours: 5)));
      expect(chat.async.pendingTimers, hasLength(1));

      chat.hear(LiveTopicStateChanged(state: chatTopicJson()));
      expect(chat.async.pendingTimers, isEmpty);
      expect(chat.state.post.allowed, isTrue);
    });

    test('waking after the end allows posting at once', () {
      fakeAsync((async) {
        var slept = Duration.zero;
        final start = DateTime.utc(2026, 12, 22);
        final topics = FakeLiveTopics();
        final bloc = EventChatBloc(
          eventId: 'e1',
          remote: FakeEventChatServer(),
          liveTopics: topics,
          viewerUserId: () => 'me',
          moderatesByRole: () => false,
          now: () => start.add(async.elapsed + slept),
        )..add(const EventChatOpened());
        async.flushMicrotasks();
        topics.hear(
          LiveTopicJoined(
            state: chatTopicJson(
              postRefusal: muted,
              mutedUntil: start.add(const Duration(days: 3)),
            ),
            resumed: false,
          ),
        );
        async.flushMicrotasks();
        expect(bloc.state.post.allowed, isFalse);

        // The clock went on while the tab's timers stood still.
        slept = const Duration(days: 9);
        async.elapse(EventChatBloc.muteStep);
        expect(bloc.state.post.allowed, isTrue);
        expect(async.pendingTimers, isEmpty);
        unawaited(bloc.close());
        async.flushMicrotasks();
      });
    });

    _chatTest('an end already past starts no timer', (chat) {
      chat
        ..open()
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(postRefusal: muted, mutedUntil: chat.now()),
          ),
        );

      expect(chat.state.post.allowed, isTrue);
      expect(chat.async.pendingTimers, isEmpty);
    });
  });

  group('typing', () {
    LiveTopicFrame typing(String userId) =>
        LiveTopicFrame(event: 'chat:typing', data: {'userId': userId});

    List<String> sent(_Chat chat) => chat.topics!.current.signals;

    void typed(_Chat chat) => chat.add(const EventChatTyped());

    _chatTest("tells of the viewer's typing at most every 3 s", (chat) {
      chat.open();
      typed(chat);
      expect(sent(chat), ['typing']);

      chat.async.elapse(const Duration(milliseconds: 2900));
      typed(chat);
      expect(sent(chat), ['typing']);

      chat.async.elapse(const Duration(milliseconds: 100));
      typed(chat);
      expect(sent(chat), ['typing', 'typing']);
    });

    _chatTest('tells of none before the join, nor while interrupted', (chat) {
      chat.add(const EventChatOpened());
      typed(chat);
      expect(sent(chat), isEmpty);

      chat.join();
      typed(chat);
      expect(sent(chat), ['typing'], reason: 'the one before cost nothing');

      chat
        ..hear(const LiveTopicInterrupted())
        ..async.elapse(const Duration(seconds: 3));
      typed(chat);
      expect(sent(chat), ['typing']);
    });

    _chatTest('tells of none while the topic has not said they may post', (
      chat,
    ) {
      chat
        ..add(const EventChatOpened())
        ..hear(const LiveTopicJoined(state: null, resumed: false));
      expect(chat.state.live, ChatLive.live);

      typed(chat);
      expect(sent(chat), isEmpty);
    });

    _chatTest('throws nothing with no live topic to tell', (chat) {
      chat.open();
      typed(chat);
      expect(chat.state.live, ChatLive.none);
    }, build: (async) => _Chat(async, live: false));

    _chatTest('tells of none once the live topic is lost', (chat) {
      chat.open();
      final followed = chat.topics!.current;
      chat.hear(const LiveTopicLost(code: 'LIVE_TOPIC_LIMIT_REACHED'));
      typed(chat);
      expect(followed.signals, isEmpty);
    });

    _chatTest('a muted viewer tells of none', (chat) {
      chat
        ..open()
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(
              postRefusal: EventChatRefusedException.muted,
              mutedUntil: chat.now().add(const Duration(hours: 1)),
            ),
          ),
        );
      typed(chat);
      expect(sent(chat), isEmpty);

      chat.async.elapse(const Duration(hours: 1));
      typed(chat);
      expect(sent(chat), ['typing'], reason: 'the mute has ended');
    });

    _chatTest('nor one a send was refused as muted, though the topic still '
        'says they may post', (chat) {
      chat.open();
      chat.server.sendErrors.add(_refused(EventChatRefusedException.muted));
      chat.send('hi');
      expect(chat.state.topicState!.post.allowed, isTrue);

      typed(chat);
      expect(sent(chat), isEmpty);
    });

    _chatTest('shows someone for 6 s from their last frame', (chat) {
      chat
        ..open()
        ..hear(typing('ada'));
      expect(chat.state.typing, ['ada']);

      chat.async.elapse(const Duration(seconds: 5));
      chat.hear(typing('ada'));
      expect(chat.state.typing, ['ada'], reason: 'one entry');

      chat.async.elapse(const Duration(milliseconds: 5999));
      expect(chat.state.typing, ['ada']);

      chat.async.elapse(const Duration(milliseconds: 1));
      expect(chat.state.typing, isEmpty);
      expect(chat.async.pendingTimers, isEmpty);
    });

    _chatTest('keeps them in the order they began', (chat) {
      chat
        ..open()
        ..hear(typing('bo'))
        ..hear(typing('ada'))
        ..hear(typing('bo'));
      expect(chat.state.typing, ['bo', 'ada']);

      chat.async.elapse(const Duration(seconds: 3));
      chat.hear(typing('ada'));
      chat.async.elapse(const Duration(seconds: 3));
      expect(chat.state.typing, ['ada']);

      chat.hear(typing('bo'));
      expect(chat.state.typing, ['ada', 'bo']);
    });

    _chatTest('the end of an earlier frame ends nothing', (chat) {
      chat
        ..open()
        ..hear(typing('ada'))
        ..hear(typing('ada'))
        ..add(const EventChatTypingEnded('ada', 1));
      expect(chat.state.typing, ['ada']);
    });

    _chatTest('a message of theirs ends it at once', (chat) {
      chat
        ..open()
        ..hear(typing('ada'))
        ..hear(typing('bo'));
      chat.server.post('done');
      chat.async.flushMicrotasks();

      expect(chat.state.typing, ['bo']);
      expect(chat.shown, [1]);
      expect(chat.async.pendingTimers, hasLength(1));
    });

    _chatTest('an edit of theirs ends nothing', (chat) {
      chat.server.post('one');
      chat
        ..open()
        ..hear(typing('ada'))
        ..server.rewrite(1, 'two')
        ..async.flushMicrotasks();

      expect(chat.state.typing, ['ada']);
    });

    _chatTest("ignores the viewer's own, and one that doesn't read", (chat) {
      chat
        ..open()
        ..hear(typing('me'))
        ..hear(const LiveTopicFrame(event: 'chat:typing', data: null))
        ..hear(
          const LiveTopicFrame(event: 'chat:typing', data: {'userId': 3}),
        );

      expect(chat.state.typing, isEmpty);
      expect(chat.async.pendingTimers, isEmpty);
    });

    for (final (name, end) in <(String, void Function(_Chat chat))>[
      (
        'an interruption',
        (chat) => chat.hear(const LiveTopicInterrupted()),
      ),
      (
        'a lost topic',
        (chat) => chat.hear(const LiveTopicLost(code: 'X')),
      ),
      (
        'a shut chat',
        (chat) => chat.hear(
          const LiveTopicLost(code: EventChatRefusedException.off),
        ),
      ),
      (
        'a closed bloc',
        (chat) {
          unawaited(chat.bloc.close());
          chat.async.flushMicrotasks();
        },
      ),
    ]) {
      _chatTest('$name leaves no timer, and nobody typing', (chat) {
        chat
          ..open()
          ..hear(typing('ada'))
          ..hear(typing('bo'));
        end(chat);

        expect(chat.async.pendingTimers, isEmpty);
        if (!chat.bloc.isClosed) expect(chat.state.typing, isEmpty);
      });
    }

    _chatTest('one heard while the topic is interrupted is not shown', (chat) {
      chat
        ..open()
        ..hear(const LiveTopicInterrupted())
        ..hear(typing('ada'));

      expect(chat.state.typing, isEmpty);
      expect(chat.async.pendingTimers, isEmpty);
    });

    _chatTest('prints no ids of who is typing', (chat) {
      chat
        ..open()
        ..hear(typing('SECRET'));

      expect('${chat.state}', contains('typing: 1'));
      expect('${chat.state}', isNot(contains('SECRET')));
      expect(
        '${const EventChatTypingEnded('SECRET', 1)}',
        isNot(contains('SECRET')),
      );
    });
  });

  group('closing the bloc', () {
    _chatTest('an answer after close emits nothing', (chat) {
      chat.server.fill(2);
      chat.open();
      final release = chat.hold();
      chat
        ..join(resumed: true)
        ..send('hi');
      unawaited(chat.bloc.close());
      chat.async.flushMicrotasks();
      final last = chat.states.length;
      release();

      expect(chat.states, hasLength(last));
      expect(chat.topics!.isFollowed, isFalse);
    });

    _chatTest('leaves no timer', (chat) {
      chat.server.fill(1);
      chat
        ..open()
        ..hear(
          LiveTopicStateChanged(
            state: chatTopicJson(
              postRefusal: EventChatRefusedException.muted,
              mutedUntil: chat.now().add(const Duration(hours: 1)),
            ),
          ),
        );
      chat.server
        ..fill(1)
        ..post('hi');
      chat.async.flushMicrotasks();
      expect(chat.async.pendingTimers, hasLength(2));
      // The harness closes it, and looks.
    });
  });

  test("nothing it prints carries anyone's words", () {
    fakeAsync((async) {
      final chat = _Chat(async);
      final parent = chat.server.post('SECRET');
      chat.server.post('SECRET', replyTo: parent.id);
      chat.open();
      chat.server.sendErrors.add(_offline);
      chat.server.changeErrors.add(ArgumentError.value('SECRET', 'body'));
      chat
        ..send('SECRET', replyTo: parent)
        ..add(const EventChatEdited('m1', 'SECRET'));

      expect(chat.state.pending, hasLength(1));
      expect(chat.state.writeFailure, isNotNull);
      for (final object in [
        chat.state,
        chat.state.pending.single,
        EventChatSent(const ChatDraft('SECRET'), replyTo: chatQuoteOf(parent)),
        const EventChatEdited('m1', 'SECRET'),
        EventChatLiveHeard(
          chatFrame('chat:message_created', parent),
          follow: 1,
        ),
      ]) {
        expect('$object', isNot(contains('SECRET')));
      }
      unawaited(chat.bloc.close());
      async.flushMicrotasks();
    });
  });
}
