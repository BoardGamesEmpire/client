import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/live_topics.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:server_logs/server_logs.dart';

import '../support/log_records.dart';

const _joined = LiveTopicJoined(state: null, resumed: false);
const _rejoined = LiveTopicJoined(state: null, resumed: true);
const _interrupted = LiveTopicInterrupted();
const _denied = LiveTopicLost(code: 'LIVE_TOPIC_NOT_FOUND', statusCode: 404);
const _overLimit = LiveTopicLost(code: 'LIVE_TOPIC_LIMIT_REACHED');

const _flush = Duration(milliseconds: 250);

/// Live topics whose [retry] stays out until the test ends it.
class _HeldRetryTopics extends FakeLiveTopics {
  Completer<void> held = Completer<void>();

  @override
  Future<void> retry() {
    unawaited(super.retry());
    return held.future;
  }
}

/// A bloc on topics the test speaks for, in a clock the test moves.
class _Page {
  _Page(this.async, {FakeLiveTopics? topics, int maxRecords = 1000})
    : topics = topics ?? FakeLiveTopics() {
    bloc = ServerLogsBloc(
      topics: this.topics,
      access: access,
      now: () => sampleTime,
      maxRecords: maxRecords,
    )..add(const ServerLogsOpened());
    bloc.stream.listen(states.add);
    async.flushMicrotasks();
  }

  final FakeAsync async;
  final FakeLiveTopics topics;
  final FakeCallerAccessRepository access = FakeCallerAccessRepository();
  final List<ServerLogsState> states = [];
  late final ServerLogsBloc bloc;

  ServerLogsState get state => bloc.state;

  List<String> get followed => [
    for (final follow in topics.follows)
      if (!follow.cancelled) follow.topic,
  ];

  /// What the list shows, newest first.
  List<String> get shown => [
    for (final entry in state.entries)
      switch (entry) {
        ServerLogRecordEntry(:final record) => record.message!,
        ServerLogDroppedEntry(:final count) => 'dropped $count',
        ServerLogGapEntry(level: null) => 'gap',
        ServerLogGapEntry(:final level?) => '${level.name} was off',
        ServerLogSkippedEntry(:final count) => 'skipped $count',
      },
  ];

  void add(ServerLogsEvent event) {
    bloc.add(event);
    async.flushMicrotasks();
  }

  void hear(ServerLogLevel level, LiveTopicEvent event) {
    topics.followOf(serverLogTopic(level)).hear(event);
    async.flushMicrotasks();
  }

  void hearAll(LiveTopicEvent event) {
    for (final level in state.levels) {
      topics.followOf(serverLogTopic(level)).hear(event);
    }
    async.flushMicrotasks();
  }

  LiveTopicFrame frame(
    ServerLogLevel level,
    List<String> messages, {
    String processRole = 'api',
    int dropped = 0,
  }) => LiveTopicFrame(
    event: 'server-logs:records',
    data: {
      'level': level.name,
      'processRole': processRole,
      'instance': '3f2a',
      'dropped': dropped,
      'records': [
        for (final message in messages)
          {
            'time': sampleTime.millisecondsSinceEpoch,
            'message': message,
            'fields': <String, Object?>{},
            'truncated': false,
          },
      ],
    },
  );

  /// Sends a frame of [messages], and doesn't wait for it to show.
  void log(
    ServerLogLevel level,
    List<String> messages, {
    String processRole = 'api',
    int dropped = 0,
  }) => hear(
    level,
    frame(level, messages, processRole: processRole, dropped: dropped),
  );

  void flush() => async.elapse(_flush);
}

void _run(
  String description,
  void Function(_Page page) body, {
  FakeLiveTopics Function()? topics,
  int maxRecords = 1000,
}) => test(description, () {
  fakeAsync((async) {
    final page = _Page(async, topics: topics?.call(), maxRecords: maxRecords);
    body(page);
    unawaited(page.bloc.close());
    async.flushMicrotasks();
    expect(async.pendingTimers, isEmpty, reason: 'a closed page waits on none');
    expect(page.followed, isEmpty, reason: 'a closed page follows nothing');
  });
});

void main() {
  group('following', () {
    _run('opening follows Info and up, a live topic each', (page) {
      expect(page.followed, [
        'server:logs:info',
        'server:logs:warn',
        'server:logs:error',
        'server:logs:fatal',
      ]);
      expect(page.state.levels, {
        ServerLogLevel.info,
        ServerLogLevel.warn,
        ServerLogLevel.error,
        ServerLogLevel.fatal,
      });
      expect(page.state.connection, ServerLogsConnection.connecting);
    });

    _run('a level turned on is followed, and turned off is not', (page) {
      page.add(const ServerLogsLevelToggled(ServerLogLevel.debug));
      expect(page.followed, contains('server:logs:debug'));
      expect(page.followed, hasLength(5));

      page.add(const ServerLogsLevelToggled(ServerLogLevel.debug));
      expect(page.followed, isNot(contains('server:logs:debug')));
      expect(page.followed, hasLength(4));
    });

    _run('is live once any level has joined', (page) {
      page.hear(ServerLogLevel.warn, _joined);

      expect(page.state.connection, ServerLogsConnection.live);
    });

    _run('a level turned off and on again hears only its new follow', (page) {
      final old = page.topics.followOf('server:logs:info');
      page
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
        ..hearAll(_joined);
      old.hear(_denied);
      page.async.flushMicrotasks();

      expect(page.state.standing, ServerLogsStanding.watching);
    });

    _run('the session ending is no loss, and nothing is followed after', (
      page,
    ) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['before'])
        ..flush();
      unawaited(page.topics.close());
      page
        ..add(const ServerLogsLevelToggled(ServerLogLevel.debug))
        ..async.flushMicrotasks()
        ..add(const ServerLogsLevelToggled(ServerLogLevel.trace));

      expect(page.state.standing, ServerLogsStanding.watching);
      expect(page.shown, ['before']);
      expect(page.topics.follows, hasLength(4));
    });
  });

  group('records', () {
    _run('show 250 ms after they come, together', (page) {
      final before = page.states.length;
      page.log(ServerLogLevel.info, ['a']);
      page.async.elapse(const Duration(milliseconds: 200));
      page.log(ServerLogLevel.error, ['b']);
      expect(page.states, hasLength(before));

      page.async.elapse(const Duration(milliseconds: 50));
      expect(page.states, hasLength(before + 1));
      expect(page.shown, ['b', 'a']);
      // They came before any level had joined.
      expect(page.state.connection, ServerLogsConnection.connecting);
    });

    _run('a frame that is not log records shows nothing', (page) {
      final before = page.states.length;
      page
        ..hear(
          ServerLogLevel.info,
          const LiveTopicFrame(event: 'other', data: null),
        )
        ..flush();

      expect(page.states, hasLength(before));
    });

    _run('a flood stays bounded', (page) {
      for (var i = 0; i < 10; i++) {
        page.log(ServerLogLevel.info, List.filled(500, 'x'));
      }
      page.flush();

      expect(page.state.entries, hasLength(1000));
    });

    // A hidden tab's timers can wait a minute.
    _run('a flood shows at once, without its timer', (page) {
      page
        ..log(ServerLogLevel.info, List.filled(500, 'x'))
        ..log(ServerLogLevel.info, List.filled(500, 'x'));

      expect(page.state.entries, hasLength(1000));
    });
  });

  group('holding', () {
    _run('paused, records wait and are counted by the filters', (page) {
      page
        ..log(ServerLogLevel.info, ['shown'])
        ..flush()
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, ['a', 'b', 'c'])
        ..log(ServerLogLevel.info, ['d', 'e'], processRole: 'worker')
        ..flush();
      expect(page.state.paused, isTrue);
      expect(page.state.waiting, 5);

      page.add(const ServerLogsRoleToggled('worker'));
      expect(page.state.waiting, 3);
      expect(page.shown, ['shown']);

      page.add(const ServerLogsPauseToggled());
      expect(page.state.waiting, 0);
      expect(page.shown, ['c', 'b', 'a', 'shown']);
    });

    _run('resuming while still reading keeps the list held', (page) {
      page
        ..add(const ServerLogsPauseToggled())
        ..add(const ServerLogsReadingChanged(reading: true))
        ..log(ServerLogLevel.info, ['a'])
        ..flush()
        ..add(const ServerLogsPauseToggled());
      expect(page.state.waiting, 1);

      page.add(const ServerLogsReadingChanged(reading: false));
      expect(page.state.waiting, 0);
      expect(page.shown, ['a']);
    });

    _run('showing the waiting ones while paused shows those and no more', (
      page,
    ) {
      page
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, ['a'])
        ..flush()
        ..add(const ServerLogsWaitingShown());
      expect(page.shown, ['a']);

      page
        ..log(ServerLogLevel.info, ['b'])
        ..flush();
      expect(page.shown, ['a']);
      expect(page.state.waiting, 1);
      expect(page.state.paused, isTrue);
    });

    _run('waiting records let go leave a line', (page) {
      page
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, ['a', 'b', 'c', 'd'])
        ..flush()
        ..add(const ServerLogsWaitingShown());

      expect(page.shown, ['d', 'c', 'skipped 2']);
    }, maxRecords: 2);

    _run('says how many waiting records were let go while it holds', (page) {
      page
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, ['a', 'b', 'c', 'd'])
        ..flush();
      expect(page.state.waiting, 2);
      expect(page.state.letGo, 2);

      page.add(const ServerLogsWaitingShown());
      expect(page.state.letGo, 0);
    }, maxRecords: 2);

    _run('a note alone waits too, unless the filters hide it', (page) {
      page
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, [], dropped: 4)
        ..flush();
      expect(page.state.waiting, 0);
      expect(page.state.notesWait, isTrue);

      page.add(const ServerLogsRoleToggled('api'));
      expect(page.state.notesWait, isFalse);

      page
        ..add(const ServerLogsRoleToggled('api'))
        ..add(const ServerLogsWaitingShown());
      expect(page.state.notesWait, isFalse);
      expect(page.shown, ['dropped 4']);
    });
  });

  group('filters', () {
    _run('a search is by any case, and spaces round it do not count', (page) {
      page
        ..log(ServerLogLevel.info, ['Imported a game', 'Signed in'])
        ..flush()
        ..add(const ServerLogsQueryChanged(' IMPORTED '));
      expect(page.shown, ['Imported a game']);

      page.add(const ServerLogsQueryChanged(''));
      expect(page.shown, ['Signed in', 'Imported a game']);
    });

    _run('records of a level turned off are hidden, not lost', (page) {
      page
        ..log(ServerLogLevel.info, ['a'])
        ..flush()
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info));
      expect(page.shown, isEmpty);
      expect(page.state.holdsAny, isTrue);

      page.add(const ServerLogsLevelToggled(ServerLogLevel.info));
      expect(page.shown, ['a']);
    });

    _run('what the server left out goes by level and process role, and no '
        'search hides it', (page) {
      page
        ..log(ServerLogLevel.info, [], dropped: 4)
        ..flush()
        ..add(const ServerLogsQueryChanged('nothing'));
      expect(page.shown, ['dropped 4']);

      page.add(const ServerLogsRoleToggled('api'));
      expect(page.shown, isEmpty);
    });

    _run('offers the four process roles, and others as they are heard', (page) {
      expect(page.state.roles, [
        'api',
        'worker',
        'gateway-worker',
        'coordinator',
      ]);

      page
        ..log(ServerLogLevel.info, ['a'], processRole: 'plugin-host')
        ..log(ServerLogLevel.info, ['b'], processRole: 'worker')
        ..flush();
      expect(page.state.roles.skip(4), ['plugin-host']);
    });
  });

  group('the connection', () {
    _run('four levels dropped and back are one outage and one line', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['before'])
        ..hearAll(_interrupted);
      expect(page.state.connection, ServerLogsConnection.interrupted);

      page.hear(ServerLogLevel.info, _rejoined);
      expect(page.state.connection, ServerLogsConnection.interrupted);
      expect(page.shown, isEmpty);
      page
        ..hearAll(_rejoined)
        ..log(ServerLogLevel.info, ['after'])
        ..flush();
      expect(page.state.connection, ServerLogsConnection.live);
      expect(page.shown, ['after', 'gap', 'before']);
    });

    // One read of the socket can hold all of these.
    _run('what comes in the same turn as the levels coming back goes above '
        'the line', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['before']);
      final info = page.topics.followOf('server:logs:info');
      for (final level in page.state.levels) {
        page.topics.followOf(serverLogTopic(level))
          ..hear(_interrupted)
          ..hear(_rejoined);
      }
      info.hear(page.frame(ServerLogLevel.info, ['after']));
      page.async.flushMicrotasks();
      page.flush();

      expect(page.shown, ['after', 'gap', 'before']);
    });

    _run('a second outage has a line of its own', (page) {
      page
        ..hearAll(_joined)
        ..hearAll(_interrupted)
        ..hearAll(_rejoined)
        ..log(ServerLogLevel.info, ['between'])
        ..flush()
        ..hearAll(_interrupted)
        ..hearAll(_rejoined);

      expect(page.shown, ['gap', 'between', 'gap']);
    });

    _run('a level that had never joined missed nothing', (page) {
      page
        ..hearAll(_interrupted)
        ..hearAll(_rejoined);

      expect(page.state.connection, ServerLogsConnection.live);
      expect(page.shown, isEmpty);
    });

    // The server can send records before it says that the level has joined.
    _run('a level that had sent records before it joined missed some', (page) {
      page
        ..log(ServerLogLevel.info, ['before'])
        ..hearAll(_interrupted)
        ..hearAll(_rejoined)
        ..log(ServerLogLevel.info, ['after'])
        ..flush();

      expect(page.shown, ['after', 'gap', 'before']);
    });

    _run('a level whose first records come after an interruption missed '
        'nothing', (page) {
      page
        ..hearAll(_interrupted)
        ..log(ServerLogLevel.info, ['first'])
        ..hearAll(_rejoined)
        ..flush();

      expect(page.shown, ['first']);
    });

    _run('turning off the only level that is down ends the outage', (page) {
      page
        ..hearAll(_joined)
        ..hear(ServerLogLevel.info, _interrupted)
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info));

      expect(page.state.connection, ServerLogsConnection.live);
      expect(page.shown, isEmpty);
    });

    _run('turning off the last level that is down marks what the others '
        'missed', (page) {
      page
        ..hearAll(_joined)
        ..hear(ServerLogLevel.info, _interrupted)
        ..hear(ServerLogLevel.warn, _interrupted)
        ..hear(ServerLogLevel.info, _rejoined)
        ..add(const ServerLogsLevelToggled(ServerLogLevel.warn));

      expect(page.state.connection, ServerLogsConnection.live);
      expect(page.shown, ['gap']);
    });

    test('trying again asks once at a time', () {
      fakeAsync((async) {
        final topics = _HeldRetryTopics();
        final page = _Page(async, topics: topics)
          ..hearAll(_interrupted)
          ..add(const ServerLogsRetried())
          ..add(const ServerLogsRetried());
        expect(page.state.retrying, isTrue);
        expect(topics.retries, 1);

        topics.held.complete();
        async.flushMicrotasks();
        expect(page.state.retrying, isFalse);

        page.add(const ServerLogsRetried());
        expect(topics.retries, 2);
        unawaited(page.bloc.close());
        async.flushMicrotasks();
      });
    });

    test('a page closed while it tries again says nothing more', () {
      fakeAsync((async) {
        final topics = _HeldRetryTopics();
        final page = _Page(async, topics: topics)
          ..hearAll(_interrupted)
          ..add(const ServerLogsRetried());
        final said = page.states.length;
        unawaited(page.bloc.close());
        async.flushMicrotasks();
        topics.held.complete();
        async.flushMicrotasks();

        expect(page.states, hasLength(said));
        expect(topics.isFollowed, isFalse);
      });
    });

    for (final (what, event) in [
      ('is opened', const ServerLogsOpened()),
      ('chooses a level', const ServerLogsLevelToggled(ServerLogLevel.debug)),
    ]) {
      test('a page closed as it $what follows nothing', () {
        fakeAsync((async) {
          final topics = FakeLiveTopics();
          final bloc = ServerLogsBloc(topics: topics)..add(event);
          unawaited(bloc.close());
          async.flushMicrotasks();

          expect(topics.isFollowed, isFalse);
        });
      });
    }
  });

  group('a loss', () {
    _run('a denial leaves nothing behind', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['shown'])
        ..flush();
      expect(page.state.summary, isNotNull);
      for (final level in page.state.levels) {
        page.log(level, ['pending']);
      }
      // All at once, as the server revokes them one after another.
      page.hearAll(_denied);
      expect(page.state.standing, ServerLogsStanding.denied);
      expect(page.state.entries, isEmpty);
      expect(page.state.holdsAny, isFalse);
      expect(page.state.summary, isNull);
      expect(page.followed, isEmpty);

      page
        ..flush()
        ..async.elapse(const Duration(seconds: 10));
      expect(page.state.entries, isEmpty);
      expect(page.state.summary, isNull);
      expect(page.access.refreshCount, 1);
    });

    _run('a denied page follows nothing more', (page) {
      page
        ..hearAll(_denied)
        ..add(const ServerLogsLevelToggled(ServerLogLevel.debug))
        ..add(const ServerLogsRetried());

      expect(page.followed, isEmpty);
      expect(page.state.standing, ServerLogsStanding.denied);
    });

    _run('what came just before a loss for another reason is kept too', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.error, ['last words'])
        ..hear(ServerLogLevel.warn, _overLimit);
      expect(page.state.standing, ServerLogsStanding.failed);
      expect(page.shown, ['last words']);
      expect(page.state.summary, isNull);
    });

    _run('losing one level for another reason stops them all, and keeps the '
        'records', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['kept'])
        ..flush()
        ..hear(ServerLogLevel.warn, _overLimit);
      expect(page.state.standing, ServerLogsStanding.failed);
      expect(page.shown, ['kept']);
      expect(page.followed, isEmpty);
      expect(page.access.refreshCount, 0);

      page.add(const ServerLogsLevelToggled(ServerLogLevel.fatal));
      expect(page.followed, isEmpty);

      page.add(const ServerLogsRetried());
      expect(page.state.standing, ServerLogsStanding.watching);
      expect(page.followed, [
        'server:logs:info',
        'server:logs:warn',
        'server:logs:error',
      ]);
    });

    _run('trying a failed page again lasts until the server answers', (page) {
      page
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried());
      expect(page.state.retrying, isTrue);
      expect(page.topics.retries, 0);

      page.hear(ServerLogLevel.info, _joined);
      expect(page.state.retrying, isFalse);

      page
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried())
        ..hear(ServerLogLevel.info, _interrupted);
      expect(page.state.retrying, isFalse);

      page
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried())
        ..hear(ServerLogLevel.warn, _overLimit);
      expect(page.state.retrying, isFalse);
      expect(page.state.standing, ServerLogsStanding.failed);
    });

    _run('trying a failed page again with no level waits on nothing', (page) {
      page.hear(ServerLogLevel.warn, _overLimit);
      for (final level in page.state.levels) {
        page.add(ServerLogsLevelToggled(level));
      }
      page.add(const ServerLogsRetried());

      expect(page.state.standing, ServerLogsStanding.watching);
      expect(page.state.retrying, isFalse);
    });

    _run('records may be missing once a failed page is back', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['before'])
        ..flush()
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried());
      expect(page.shown, ['before']);

      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['after'])
        ..flush();
      expect(page.shown, ['after', 'gap', 'before']);
    });

    _run('and so they may where none had joined, but some had come', (page) {
      page
        ..log(ServerLogLevel.info, ['before'])
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried())
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['after'])
        ..flush();

      expect(page.shown, ['after', 'gap', 'before']);
    });

    _run('and a level that sends some before it is back, and is interrupted, '
        'still comes back', (page) {
      page
        ..log(ServerLogLevel.info, ['before'])
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried())
        ..log(ServerLogLevel.info, ['meanwhile'])
        ..hear(ServerLogLevel.info, _interrupted)
        ..hearAll(_rejoined);

      expect(page.shown, ['gap', 'meanwhile', 'before']);
    });

    _run('and only once every level that it had is back', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['before'])
        ..flush()
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried())
        ..hear(ServerLogLevel.info, _joined)
        ..hear(ServerLogLevel.error, _joined)
        ..hear(ServerLogLevel.fatal, _joined)
        ..log(ServerLogLevel.info, ['meanwhile'])
        ..flush();
      expect(page.shown, ['meanwhile', 'before']);

      page
        ..hear(ServerLogLevel.warn, _interrupted)
        ..hear(ServerLogLevel.warn, _rejoined);
      expect(page.shown, ['gap', 'meanwhile', 'before']);
    });

    _run('turning off the level a failed page still waits on marks what the '
        'others missed', (page) {
      page
        ..hearAll(_joined)
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsRetried())
        ..hear(ServerLogLevel.info, _joined)
        ..hear(ServerLogLevel.error, _joined)
        ..hear(ServerLogLevel.fatal, _joined);
      expect(page.shown, isEmpty);

      page.add(const ServerLogsLevelToggled(ServerLogLevel.warn));
      expect(page.shown, ['gap']);
    });
  });

  group('a level turned off and on again', () {
    _run('says that it was off, above what came before', (page) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['before'])
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info));
      expect(page.shown, isEmpty);

      page
        ..hear(ServerLogLevel.info, _joined)
        ..log(ServerLogLevel.info, ['after'])
        ..flush();
      expect(page.shown, ['after', 'info was off', 'before']);

      // It is about that level, and goes with it.
      page.add(const ServerLogsLevelToggled(ServerLogLevel.info));
      expect(page.shown, isEmpty);
    });

    _run('says so when it had sent records and not joined', (page) {
      page
        ..log(ServerLogLevel.info, ['before'])
        ..flush()
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
        ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
        ..hear(ServerLogLevel.info, _joined);

      expect(page.shown, ['info was off', 'before']);
    });

    _run(
      'on a page that had failed, after it sent some again, says that alone',
      (
        page,
      ) {
        page
          ..log(ServerLogLevel.info, ['before'])
          ..hear(ServerLogLevel.warn, _overLimit)
          ..add(const ServerLogsRetried())
          ..log(ServerLogLevel.info, ['meanwhile'])
          ..flush()
          ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
          ..add(const ServerLogsLevelToggled(ServerLogLevel.info))
          ..hearAll(_joined);

        expect(page.shown, ['info was off', 'meanwhile', 'before']);
      },
    );

    _run('says so once, however often before it joins', (page) {
      page.hearAll(_joined);
      for (var i = 0; i < 4; i++) {
        page.add(const ServerLogsLevelToggled(ServerLogLevel.info));
      }
      page.hear(ServerLogLevel.info, _joined);

      expect(page.shown, ['info was off']);
    });

    _run('during an outage says so too', (page) {
      for (final level in [
        ServerLogLevel.info,
        ServerLogLevel.warn,
        ServerLogLevel.fatal,
      ]) {
        page.add(ServerLogsLevelToggled(level));
      }
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.error, ['before'])
        ..flush()
        ..hearAll(_interrupted)
        ..add(const ServerLogsLevelToggled(ServerLogLevel.error))
        ..add(const ServerLogsLevelToggled(ServerLogLevel.error))
        ..hearAll(_interrupted)
        ..hearAll(_joined);

      expect(page.shown, ['error was off', 'before']);
    });

    _run('while the page had failed says so once it is back', (page) {
      page
        ..hearAll(_joined)
        ..hear(ServerLogLevel.warn, _overLimit)
        ..add(const ServerLogsLevelToggled(ServerLogLevel.fatal))
        ..add(const ServerLogsRetried())
        ..hearAll(_joined);
      expect(page.shown, ['gap']);

      page
        ..add(const ServerLogsLevelToggled(ServerLogLevel.fatal))
        ..hear(ServerLogLevel.fatal, _joined);
      expect(page.shown, ['fatal was off', 'gap']);
    });
  });

  group('what is read out', () {
    _run('is how many came, at most every 10 seconds', (page) {
      page
        ..log(ServerLogLevel.info, List.filled(12, 'x'))
        ..flush();
      expect(page.state.summary?.count, 12);
      expect(page.state.summary?.waiting, isFalse);

      page.async.elapse(const Duration(seconds: 5));
      expect(page.state.summary, isNull);

      page
        ..async.elapse(const Duration(seconds: 1))
        ..log(ServerLogLevel.info, List.filled(3, 'x'))
        ..flush();
      expect(page.state.summary, isNull);

      page.async.elapse(const Duration(milliseconds: 3750));
      expect(page.state.summary?.count, 3);
    });

    _run('is said again when the same number comes again', (page) {
      page
        ..log(ServerLogLevel.info, ['a'])
        ..flush()
        ..log(ServerLogLevel.info, ['b'])
        ..flush()
        ..async.elapse(const Duration(seconds: 10));

      expect(
        [
          for (final state in page.states) state.summary?.count,
        ].fold<List<int?>>([], (said, count) {
          if (said.isEmpty || said.last != count) said.add(count);
          return said;
        }),
        [null, 1, null, 1],
      );
    });

    _run('says that they wait while the list is held', (page) {
      page
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, ['a'])
        ..flush();

      expect(page.state.summary?.waiting, isTrue);
    });

    _run('records that came before the list was held are not said to wait', (
      page,
    ) {
      page
        ..hearAll(_joined)
        ..log(ServerLogLevel.info, ['a'])
        ..flush()
        ..log(ServerLogLevel.info, ['b', 'c'])
        ..flush()
        ..add(const ServerLogsReadingChanged(reading: true))
        ..log(ServerLogLevel.info, ['d'])
        ..flush();
      expect(page.state.waiting, 1);

      page.async.elapse(ServerLogsBloc.summaryEvery);
      expect(page.state.summary?.count, 3);
      expect(page.state.summary?.waiting, isFalse);
    });

    _run('records that no longer wait are not said to', (page) {
      page
        ..hearAll(_joined)
        ..add(const ServerLogsPauseToggled())
        ..log(ServerLogLevel.info, ['a'])
        ..flush();
      expect(page.state.summary?.waiting, isTrue);

      page.add(const ServerLogsWaitingShown());
      expect(page.state.waiting, 0);
      expect(page.state.summary, isNull);
    });

    _run('leaves out what the filters hide', (page) {
      page
        ..add(const ServerLogsRoleToggled('worker'))
        ..log(ServerLogLevel.info, ['a'], processRole: 'worker')
        ..flush();

      expect(page.state.summary, isNull);
    });

    _run('is nothing once turned off, nor what came meanwhile', (page) {
      page
        ..log(ServerLogLevel.info, ['a'])
        ..flush()
        ..add(const ServerLogsAnnounceToggled());
      expect(page.state.announces, isFalse);
      expect(page.state.summary, isNull);

      page
        ..log(ServerLogLevel.info, ['b', 'c'])
        ..flush()
        ..async.elapse(const Duration(seconds: 20))
        ..add(const ServerLogsAnnounceToggled());
      expect(page.state.summary, isNull);

      page
        ..log(ServerLogLevel.info, ['d'])
        ..flush();
      expect(page.state.summary?.count, 1);
    });
  });

  test('a page closed with records on the way says nothing more', () {
    fakeAsync((async) {
      final page = _Page(async)..log(ServerLogLevel.info, ['a']);
      final before = page.states.length;
      unawaited(page.bloc.close());
      async.elapse(const Duration(seconds: 20));

      expect(page.states, hasLength(before));
      expect(async.pendingTimers, isEmpty);
    });
  });
}
