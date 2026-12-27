import 'dart:async';

import 'package:events/src/chat/chat_read_marker.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A marker with its server, its cache and its session.
class _Marks {
  _Marks() {
    marker = ChatReadMarker(
      send: _send,
      save: (standing) async {
        final error = saveError;
        // A test scripts what the cache throws.
        // ignore: only_throw_errors
        if (error != null) throw error;
        onSave?.call();
        saved.add(standing);
      },
      confirmSession: () async => confirmed,
    );
  }

  late final ChatReadMarker marker;

  /// Each request's sequence, in order.
  final List<int> sent = [];
  final List<ChatStanding> saved = [];

  /// Holds each request until it completes.
  Completer<void>? hold;

  /// What the requests throw instead of answering, until it is null.
  Object? sendError;
  Object? saveError;

  /// Run as a save starts.
  void Function()? onSave;
  bool confirmed = true;

  Future<ChatStanding> _send(int sequence) async {
    sent.add(sequence);
    final error = sendError;
    await hold?.future;
    // A test scripts what the request throws.
    // ignore: only_throw_errors
    if (error != null) throw error;
    return _standing(sequence);
  }

  static ChatStanding _standing(int sequence) =>
      ChatStanding(lastReadSequence: sequence, unreadCount: 0);
}

const _offline = EventChatTransientException('offline');

void main() {
  /// Runs [body] under a fake clock, and lets go of its timers.
  void run(void Function(FakeAsync async, _Marks marks) body) => fakeAsync((
    async,
  ) {
    final marks = _Marks();
    body(async, marks);
    unawaited(marks.marker.close());
    async.flushMicrotasks();
  });

  test('the first mark goes at once, and a burst after it makes one request, '
      'for the last, a second later', () {
    run((async, marks) {
      marks.marker.seen(4);
      async.flushMicrotasks();
      expect(marks.sent, [4]);
      expect(marks.marker.hasAnswered, isTrue);
      expect(marks.saved, [_Marks._standing(4)]);

      marks.marker.seen(5);
      async.elapse(const Duration(milliseconds: 300));
      marks.marker.seen(6);
      async.elapse(const Duration(milliseconds: 300));
      marks.marker.seen(7);
      async.elapse(const Duration(milliseconds: 399));
      expect(marks.sent, [4]);

      async.elapse(const Duration(milliseconds: 1));
      expect(marks.sent, [4, 7]);
      async.elapse(const Duration(seconds: 10));
      expect(marks.sent, [4, 7]);
    });
  });

  test('a sequence already marked, or one below it, sends nothing', () {
    run((async, marks) {
      marks.marker.seen(5);
      async.elapse(const Duration(seconds: 2));

      marks.marker
        ..seen(5)
        ..seen(3);
      async.elapse(const Duration(seconds: 2));

      expect(marks.sent, [5]);
    });
  });

  test('no request starts while one is out', () {
    run((async, marks) {
      final hold = marks.hold = Completer<void>();
      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 1));
      marks.marker.seen(5);
      async.elapse(const Duration(seconds: 2));
      expect(marks.sent, [4]);
      expect(marks.marker.hasAnswered, isFalse);

      marks.hold = null;
      hold.complete();
      async.flushMicrotasks();

      expect(marks.sent, [4, 5]);
    });
  });

  test('the sequence on its way, seen again, is not sent twice', () {
    run((async, marks) {
      final hold = marks.hold = Completer<void>();
      marks.marker.seen(4);
      async.flushMicrotasks();
      marks.marker.seen(4);
      marks.hold = null;
      hold.complete();
      async.elapse(const Duration(seconds: 10));

      expect(marks.sent, [4]);
    });
  });

  test('a failure is retried by the next look, and by nothing else', () {
    run((async, marks) {
      marks.sendError = _offline;
      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 60));
      expect(marks.sent, [4]);
      expect(marks.marker.hasAnswered, isFalse);

      marks.sendError = null;
      marks.marker.seen(4);
      async.flushMicrotasks();

      expect(marks.sent, [4, 4]);
      expect(marks.saved, [_Marks._standing(4)]);
    });
  });

  test('a look right after a failure waits the second out', () {
    run((async, marks) {
      marks.sendError = _offline;
      marks.marker.seen(4);
      async.flushMicrotasks();
      marks.marker.seen(4);
      async.elapse(const Duration(milliseconds: 999));
      expect(marks.sent, [4]);

      async.elapse(const Duration(milliseconds: 1));
      expect(marks.sent, [4, 4]);
      async.elapse(const Duration(seconds: 60));
      expect(marks.sent, [4, 4]);
    });
  });

  // The device can come back while the request made without it is still
  // waiting to fail.
  test('a look while the request that fails was out sends again', () {
    run((async, marks) {
      marks.sendError = _offline;
      final hold = marks.hold = Completer<void>();
      marks.marker.seen(4);
      async.flushMicrotasks();
      marks
        ..sendError = null
        ..hold = null;
      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 5));
      expect(marks.sent, [4]);

      hold.complete();
      async.flushMicrotasks();

      expect(marks.sent, [4, 4]);
      async.elapse(const Duration(seconds: 60));
      expect(marks.sent, [4, 4]);
    });
  });

  group('close', () {
    test('sends what is unsent at once', () {
      run((async, marks) {
        marks.marker.seen(4);
        async.flushMicrotasks();
        marks.marker.seen(5);
        async.elapse(const Duration(milliseconds: 200));
        expect(marks.sent, [4]);

        unawaited(marks.marker.close(newest: 5));
        async.flushMicrotasks();

        expect(marks.sent, [4, 5]);
        expect(marks.saved.last, _Marks._standing(5));
      });
    });

    test('sends after the request that is out', () {
      run((async, marks) {
        final hold = marks.hold = Completer<void>();
        marks.marker.seen(4);
        async.flushMicrotasks();
        marks.marker.seen(5);
        unawaited(marks.marker.close(newest: 5));
        async.elapse(const Duration(seconds: 2));
        expect(marks.sent, [4]);

        marks.hold = null;
        hold.complete();
        async.flushMicrotasks();

        expect(marks.sent, [4, 5]);
        expect(marks.saved, [_Marks._standing(4), _Marks._standing(5)]);
      });
    });

    test('sends the last mark again where more has arrived, for its count', () {
      run((async, marks) {
        marks.marker.seen(5);
        async.flushMicrotasks();

        unawaited(marks.marker.close(newest: 9));
        async.flushMicrotasks();

        expect(marks.sent, [5, 5]);
      });
    });

    test('sends nothing where nothing has arrived since', () {
      run((async, marks) {
        marks.marker.seen(5);
        async.flushMicrotasks();

        unawaited(marks.marker.close(newest: 5));
        async.flushMicrotasks();

        expect(marks.sent, [5]);
      });
    });

    test('sends nothing where nothing was seen', () {
      run((async, marks) {
        unawaited(marks.marker.close(newest: 9));
        async.flushMicrotasks();

        expect(marks.sent, isEmpty);
      });
    });

    test('tries once more what failed, and no more', () {
      run((async, marks) {
        marks.sendError = _offline;
        marks.marker.seen(5);
        async.flushMicrotasks();

        unawaited(marks.marker.close(newest: 9));
        async.elapse(const Duration(seconds: 60));

        expect(marks.sent, [5, 5]);
      });
    });

    test('is the end of it', () {
      run((async, marks) {
        unawaited(marks.marker.close());
        marks.marker.seen(5);
        async.elapse(const Duration(seconds: 2));

        expect(marks.sent, isEmpty);
      });
    });
  });

  test("a session that is no longer the user's is sent nothing", () {
    run((async, marks) {
      marks.confirmed = false;

      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 60));

      expect(marks.sent, isEmpty);
    });
  });

  test("an answer that arrives once the session is another's is not saved", () {
    run((async, marks) {
      final hold = marks.hold = Completer<void>();
      marks.marker.seen(4);
      async.flushMicrotasks();

      marks.confirmed = false;
      hold.complete();
      async.flushMicrotasks();

      expect(marks.sent, [4]);
      expect(marks.saved, isEmpty);
      expect(marks.marker.hasAnswered, isFalse);
    });
  });

  test('a save that throws escapes nowhere', () {
    run((async, marks) {
      marks.saveError = StateError('disposed');

      marks.marker.seen(4);
      async.flushMicrotasks();
      unawaited(marks.marker.close(newest: 9));
      async.flushMicrotasks();

      expect(marks.sent, [4, 4]);
      expect(marks.marker.hasAnswered, isTrue);
    });
  });

  test('an answer that could not be saved is asked for again by the next '
      'look, and by nothing else', () {
    run((async, marks) {
      marks.saveError = StateError('busy');
      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 60));
      expect(marks.sent, [4]);
      expect(marks.saved, isEmpty);
      // What the page opened with is still not to be taken from the cache.
      expect(marks.marker.hasAnswered, isTrue);

      marks.saveError = null;
      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 60));

      expect(marks.sent, [4, 4]);
      expect(marks.saved, [_Marks._standing(4)]);
    });
  });

  test(
    'an answer that could not be saved is asked for once more on closing',
    () {
      run((async, marks) {
        marks.saveError = StateError('busy');
        marks.marker.seen(4);
        async.flushMicrotasks();
        marks.saveError = null;

        unawaited(marks.marker.close(newest: 4));
        async.flushMicrotasks();

        expect(marks.sent, [4, 4]);
        expect(marks.saved, [_Marks._standing(4)]);
      });
    },
  );

  test('a request that throws an error of any kind escapes nowhere', () {
    run((async, marks) {
      marks.sendError = UnimplementedError('markRead');

      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 2));

      expect(marks.sent, [4]);
    });
  });

  test('it says what it was last answered before that is saved, and nothing '
      'before an answer', () {
    run((async, marks) {
      final saying = <ChatStanding?>[];
      marks.onSave = () => saying.add(marks.marker.answeredStanding);
      expect(marks.marker.answeredStanding, isNull);

      marks.marker.seen(4);
      async.elapse(const Duration(seconds: 1));
      marks.marker.seen(6);
      async.flushMicrotasks();

      expect(saying, [_Marks._standing(4), _Marks._standing(6)]);
    });
  });

  test('an answer for a session no longer confirmed is not said', () {
    run((async, marks) {
      marks.hold = Completer<void>();
      marks.marker.seen(4);
      async.flushMicrotasks();
      marks.confirmed = false;

      marks.hold!.complete();
      async.flushMicrotasks();

      expect(marks.marker.answeredStanding, isNull);
    });
  });
}
