import 'dart:async';

import 'package:logging/logging.dart';
import 'package:observability/observability.dart';
import 'package:test/test.dart';

void main() {
  setUp(() {
    Logger.root.level = Level.ALL;
  });

  tearDown(() {
    Logger.root.level = Level.INFO;
  });

  group('BreadcrumbBuffer ring semantics', () {
    test('capacity must be positive', () {
      expect(
        () => BreadcrumbBuffer(capacity: 0),
        throwsA(isA<AssertionError>()),
      );
    });

    test('captures records in order up to capacity', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.order')
        ..info('one')
        ..info('two')
        ..info('three');
      expect(buffer.length, 3);
      expect(buffer.snapshot().map((b) => b.message).toList(), [
        'one',
        'two',
        'three',
      ]);
    });

    test('evicts oldest entries beyond capacity', () {
      final buffer = BreadcrumbBuffer(capacity: 3)..attach();
      addTearDown(buffer.detach);
      final logger = BgeLogger('bge.test.evict');
      for (var i = 1; i <= 5; i++) {
        logger.info('msg $i');
      }
      expect(buffer.length, 3);
      expect(buffer.snapshot().map((b) => b.message).toList(), [
        'msg 3',
        'msg 4',
        'msg 5',
      ]);
    });

    test('clear empties the buffer without detaching', () {
      final buffer = BreadcrumbBuffer(capacity: 3)..attach();
      addTearDown(buffer.detach);
      final logger = BgeLogger('bge.test.clear')..info('before');
      buffer.clear();
      expect(buffer.length, 0);
      logger.info('after');
      expect(buffer.snapshot().single.message, 'after');
    });

    test('snapshot is an unmodifiable copy', () {
      final buffer = BreadcrumbBuffer(capacity: 3)..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.snapshot').info('only');
      final snap = buffer.snapshot();
      expect(snap.clear, throwsUnsupportedError);
      // A later record does not retroactively appear in the old snapshot.
      BgeLogger('bge.test.snapshot').info('later');
      expect(snap, hasLength(1));
    });
  });

  group('BreadcrumbBuffer attach/detach', () {
    test('records are not captured before attach or after detach', () async {
      final buffer = BreadcrumbBuffer(capacity: 5);
      final logger = BgeLogger('bge.test.lifecycle')..info('pre-attach');
      expect(buffer.length, 0);

      buffer.attach();
      logger.info('attached');
      expect(buffer.length, 1);

      await buffer.detach();
      logger.info('post-detach');
      expect(buffer.length, 1);
    });

    test('attach is idempotent (no double capture)', () {
      final buffer = BreadcrumbBuffer(capacity: 5)
        ..attach()
        ..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.idempotent').info('once');
      expect(buffer.length, 1);
    });

    test('attach with where captures only the records it keeps', () {
      final buffer = BreadcrumbBuffer(capacity: 5)
        ..attach(where: (record) => record.loggerName != 'bge.test.dropped');
      addTearDown(buffer.detach);

      BgeLogger('bge.test.dropped').info('dropped');
      BgeLogger('bge.test.kept').info('kept');

      expect(buffer.snapshot().map((c) => c.message), ['kept']);
    });
  });

  group('BreadcrumbBuffer sessions (#1517)', () {
    const s1a = BreadcrumbSession(serverId: 's-1', userId: 'a');
    const s1SignedOut = BreadcrumbSession(serverId: 's-1');
    const s1b = BreadcrumbSession(serverId: 's-1', userId: 'b');
    const s2a = BreadcrumbSession(serverId: 's-2', userId: 'a');

    tearDown(() => BreadcrumbOrigin.sessionSource = null);

    /// Logs [message] while [source] says which session it is.
    void addUnder(
      BreadcrumbBuffer buffer,
      String message,
      BreadcrumbSession? Function()? source,
    ) {
      BreadcrumbOrigin.sessionSource = source;
      buffer.add(LogRecord(Level.INFO, message, 'bge.test'));
    }

    List<String> messages(List<Breadcrumb> crumbs) => [
      for (final crumb in crumbs) crumb.message,
    ];

    BreadcrumbBuffer oneOfEach() {
      final buffer = BreadcrumbBuffer();
      addUnder(buffer, 'no source', null);
      addUnder(buffer, 'S1/A', () => s1a);
      addUnder(buffer, 'S1/none', () => s1SignedOut);
      addUnder(buffer, 'S1/B', () => s1b);
      addUnder(buffer, 'S2/A', () => s2a);
      addUnder(buffer, 'no server', () => null);
      addUnder(buffer, 'unreadable', () => throw StateError('no scope'));
      return buffer;
    }

    test('sessions compare by value', () {
      // Built at run time, so that two equal ones aren't one constant.
      BreadcrumbSession session(String server, String? user) =>
          BreadcrumbSession(serverId: server, userId: user);

      expect(session('s-1', 'a'), session('s-1', 'a'));
      expect(session('s-1', 'a').hashCode, session('s-1', 'a').hashCode);
      expect(session('s-1', null), session('s-1', null));
      expect(session('s-1', 'a'), isNot(session('s-1', 'b')));
      expect(session('s-1', 'a'), isNot(session('s-1', null)));
      expect(session('s-1', 'a'), isNot(session('s-2', 'a')));
    });

    for (final (name, session, expected) in [
      ('a user on a server', s1a, ['no source', 'S1/A', 'no server']),
      (
        'nobody signed in on a server',
        s1SignedOut,
        ['no source', 'S1/none', 'no server'],
      ),
      // The same user id as the first, given by another server.
      ('a user on another', s2a, ['no source', 'S2/A', 'no server']),
      ('no server', null, ['no source', 'no server']),
    ]) {
      test('the trail for $name holds its own records and those logged with '
          'no server active', () {
        expect(messages(oneOfEach().snapshotFor(session)), expected);
      });
    }

    test('a record whose session could not be read is kept, and is in no '
        "session's trail", () {
      expect(messages(oneOfEach().snapshot()), contains('unreadable'));
    });

    test('a source that logs neither loops nor breaks logging, and its '
        "record is in no session's trail", () {
      final buffer = BreadcrumbBuffer()..attach();
      addTearDown(buffer.detach);
      final logger = BgeLogger('bge.test.session');
      BreadcrumbOrigin.sessionSource = () {
        logger.info('reading the session');
        return s1a;
      };

      expect(() => logger.info('logged'), returnsNormally);

      expect(messages(buffer.snapshot()), contains('logged'));
      expect(buffer.snapshotFor(s1a), isEmpty);
      expect(buffer.snapshotFor(null), isEmpty);
    });

    group('work that outlives the session it started in', () {
      late BreadcrumbBuffer buffer;
      final logger = BgeLogger('bge.test.session');

      setUp(() {
        buffer = BreadcrumbBuffer()..attach();
        addTearDown(buffer.detach);
      });

      void sessionIs(BreadcrumbSession? session) =>
          BreadcrumbOrigin.sessionSource = () => session;

      for (final (name, later) in [
        ('another user', s1b),
        ('another server', s2a),
        ('nobody signed in', s1SignedOut),
        ('no server', null),
      ]) {
        test('is in no report once it is $name', () {
          sessionIs(s1a);
          final origin = BreadcrumbOrigin.start();
          sessionIs(later);
          origin.run(() => logger.error('late'));

          expect(messages(buffer.snapshot()), ['late']);
          for (final session in [s1a, later]) {
            expect(buffer.snapshotFor(session), isEmpty);
          }
        });
      }

      test("is in its own session's report while that lasts, and again once "
          'the user is back', () {
        sessionIs(s1a);
        final origin = BreadcrumbOrigin.start()
          ..run(() => logger.info('during'));
        sessionIs(s1SignedOut);
        sessionIs(s1a);
        origin.run(() => logger.info('back'));

        expect(messages(buffer.snapshotFor(s1a)), ['during', 'back']);
      });

      test('keeps its session across a wait, and gives it to work it '
          'starts', () async {
        final answer = Completer<void>();
        sessionIs(s1a);
        final work = BreadcrumbOrigin.start().run(() async {
          await answer.future;
          // Started late, by work that is s1a's.
          BreadcrumbOrigin.start().run(() => logger.info('inner'));
          logger.info('outer');
        });
        sessionIs(s1b);
        answer.complete();
        await work;

        expect(messages(buffer.snapshot()), ['inner', 'outer']);
        expect(buffer.snapshotFor(s1b), isEmpty);
      });

      for (final (name, session, kept) in [
        ('its server is active', s1a, true),
        ('no server is active', null, true),
        ('another server is active', s2a, false),
      ]) {
        test("one server's work started while $name is "
            "${kept ? '' : 'not '}in that session's report", () {
          sessionIs(session);
          BreadcrumbOrigin.startOn('s-1').run(() => logger.info('its'));

          expect(messages(buffer.snapshot()), ['its']);
          expect(
            messages(buffer.snapshotFor(session)),
            kept ? ['its'] : isEmpty,
          );
        });
      }

      test("one server's work begun inside another's is in no report", () {
        sessionIs(s2a);
        final outer = BreadcrumbOrigin.start();
        sessionIs(s1a);
        outer.run(
          () => BreadcrumbOrigin.startOn('s-1').run(() => logger.info('its')),
        );

        expect(messages(buffer.snapshot()), ['its']);
        for (final session in [s1a, s2a, null]) {
          expect(buffer.snapshotFor(session), isEmpty);
        }
      });

      test('is in no report when its session could not be read', () {
        BreadcrumbOrigin.sessionSource = () => throw StateError('no scope');
        final origin = BreadcrumbOrigin.start();
        sessionIs(null);
        origin.run(() => logger.info('whose'));

        expect(buffer.snapshotFor(null), isEmpty);
      });
    });

    test('the oldest record goes first, whatever its session', () {
      final buffer = BreadcrumbBuffer(capacity: 2);
      addUnder(buffer, 'one', () => s1a);
      addUnder(buffer, 'two', () => s2a);
      addUnder(buffer, 'three', () => s2a);

      expect(buffer.length, 2);
      expect(buffer.snapshotFor(s1a), isEmpty);
      expect(messages(buffer.snapshotFor(s2a)), ['two', 'three']);
    });

    test('the trail is an unmodifiable copy', () {
      final buffer = oneOfEach();
      final trail = buffer.snapshotFor(s1a);

      expect(trail.clear, throwsUnsupportedError);
      addUnder(buffer, 'later', () => s1a);
      expect(messages(trail), isNot(contains('later')));
    });

    test('nothing of the session is in what a crumb writes', () {
      for (final crumb in oneOfEach().snapshot()) {
        expect(crumb.toJson().keys, {
          'timestamp',
          'level',
          'loggerName',
          'message',
          'sanitizedContext',
        });
      }
    });
  });

  group('BreadcrumbBuffer record mapping', () {
    test('captures timestamp, level, and logger name', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      final before = DateTime.now();
      BgeLogger('bge.test.mapping').warn('careful');
      final crumb = buffer.snapshot().single;
      expect(crumb.level, BgeLogLevel.warn);
      expect(crumb.loggerName, 'bge.test.mapping');
      expect(
        crumb.timestamp.isBefore(before.subtract(const Duration(seconds: 5))),
        isFalse,
      );
    });

    test('stores and writes the time in UTC (#623)', () {
      final record = LogRecord(Level.INFO, 'm', 'bge.test');
      final buffer = BreadcrumbBuffer()..add(record);
      final crumb = buffer.snapshot().single;
      expect(crumb.timestamp.isUtc, isTrue);
      expect(crumb.timestamp.isAtSameMomentAs(record.time), isTrue);
      expect(crumb.toJson()['timestamp'], endsWith('Z'));
    });

    test('masks emails embedded in the message', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.pii').info('sign-in failed for john.doe@email.com');
      expect(
        buffer.snapshot().single.message,
        'sign-in failed for j**n.d*e@email.com',
      );
    });

    test('sanitizes default-redacted keys from a context map', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.ctx')
          .info('auth attempt', context: {'password': 'hunter2', 'attempt': 2});
      final crumb = buffer.snapshot().single;
      expect(crumb.sanitizedContext, {'password': '<redacted>', 'attempt': 2});
    });

    test('sanitizes nested context maps', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.nested').info(
        'request',
        context: {
          'headers': {'authorization': 'Bearer abc', 'accept': 'json'},
        },
      );
      expect(buffer.snapshot().single.sanitizedContext, {
        'headers': {'authorization': '<redacted>', 'accept': 'json'},
      });
    });

    test('custom redactedContextFields override the defaults', () {
      final buffer = BreadcrumbBuffer(
        capacity: 5,
        redactedContextFields: {'shoeSize'},
      )..attach();
      addTearDown(buffer.detach);
      BgeLogger(
        'bge.test.custom',
      ).info('profile', context: {'shoeSize': 44, 'password': 'visible-now'});
      expect(buffer.snapshot().single.sanitizedContext, {
        'shoeSize': '<redacted>',
        'password': 'visible-now',
      });
    });

    test('records without context have a null sanitizedContext', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      BgeLogger('bge.test.noctx').info('plain');
      expect(buffer.snapshot().single.sanitizedContext, isNull);
    });

    test('raw Map payload uses a placeholder message, not toString()', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      Logger('bge.test.rawmap').log(Level.INFO, <String, dynamic>{
        'password': 'hunter2',
        'note': 'visible',
      });
      final crumb = buffer.snapshot().single;
      expect(crumb.message, BreadcrumbBuffer.rawMapMessagePlaceholder);
      expect(crumb.sanitizedContext, {
        'password': '<redacted>',
        'note': 'visible',
      });
    });

    test('non-String-keyed Map payload is stringified and placeheld', () {
      final buffer = BreadcrumbBuffer(capacity: 5)..attach();
      addTearDown(buffer.detach);
      Logger('bge.test.weirdkey').log(Level.INFO, <int, String>{1: 'a'});
      final crumb = buffer.snapshot().single;
      expect(crumb.message, BreadcrumbBuffer.rawMapMessagePlaceholder);
      expect(crumb.sanitizedContext, {'1': 'a'});
    });
  });

  group('Breadcrumb JSON', () {
    test('round-trips through toJson/fromJson', () {
      final crumb = Breadcrumb(
        timestamp: DateTime.utc(2026, 6, 12, 10, 30),
        level: BgeLogLevel.debug,
        loggerName: 'bge.test.json',
        message: 'hello',
        sanitizedContext: const {'k': 'v'},
      );
      expect(Breadcrumb.fromJson(crumb.toJson()), crumb);
    });

    test('a time queued without a zone is read as local and written in UTC '
        '(#623)', () {
      final crumb = Breadcrumb.fromJson({
        'timestamp': '2026-10-27T10:21:06.207',
        'level': 'info',
        'loggerName': 'bge.test',
        'message': 'm',
      });
      expect(
        crumb.toJson()['timestamp'],
        DateTime(2026, 10, 27, 10, 21, 6, 207).toUtc().toIso8601String(),
      );
    });

    test('level serialises to its camelCase wire string', () {
      final crumb = Breadcrumb(
        timestamp: DateTime.utc(2026),
        level: BgeLogLevel.warn,
        loggerName: 'bge.test.wire',
        message: 'm',
      );
      expect(crumb.toJson()['level'], 'warn');
    });
  });
}
