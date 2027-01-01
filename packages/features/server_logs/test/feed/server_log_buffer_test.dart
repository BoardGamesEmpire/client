import 'package:flutter_test/flutter_test.dart';
import 'package:server_logs/server_logs.dart';

import '../support/log_records.dart';

/// A frame at [level] from [processRole] with a record at each of [seconds],
/// each one's message its second, and [dropped] left out.
ServerLogFrame _frame(
  List<int> seconds, {
  ServerLogLevel level = ServerLogLevel.info,
  String processRole = 'worker',
  int dropped = 0,
  String? tag,
}) => ServerLogFrame(
  level: level,
  processRole: processRole,
  instance: '3f2a',
  dropped: dropped,
  records: [
    for (final second in seconds)
      sampleRecord(
        level: level,
        processRole: processRole,
        time: sampleTime.add(Duration(seconds: second)),
        message: tag ?? '$second',
        fields: const {},
      ),
  ],
);

/// Each entry in a word or two, newest first.
List<String> _read(List<ServerLogEntry> entries) => [
  for (final entry in entries)
    switch (entry) {
      ServerLogRecordEntry(:final record) => record.message!,
      ServerLogDroppedEntry(:final level, :final processRole, :final count) =>
        'dropped $count $processRole ${level.name}',
      ServerLogGapEntry() => 'gap',
      ServerLogSkippedEntry(:final count) => 'skipped $count',
    },
];

void main() {
  group('order', () {
    test('an error logged before an info line shows under it', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([2], tag: 'info'),
          _frame([1], level: ServerLogLevel.error, tag: 'error'),
        ], held: false);

      expect(_read(buffer.shown), ['info', 'error']);
    });

    test('records logged at one time keep the order they came in', () {
      final buffer = ServerLogBuffer()
        ..add([
          for (var i = 0; i < 40; i++) _frame([1], tag: '$i'),
        ], held: false);

      expect(_read(buffer.shown), [for (var i = 39; i >= 0; i--) '$i']);
    });

    test('a later group stays above, though its clock is behind', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([5]),
        ], held: false)
        ..add([
          _frame([1]),
        ], held: false);

      expect(_read(buffer.shown), ['1', '5']);
    });
  });

  group('what the server left out', () {
    test('goes just above the newest record of its frame', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([1, 2], dropped: 4),
          _frame([3], processRole: 'api'),
        ], held: false);

      expect(_read(buffer.shown), ['3', 'dropped 4 worker info', '2', '1']);
    });

    test('is the newest in its group when its frame has no records', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([], dropped: 4),
          _frame([3], processRole: 'api'),
        ], held: false);

      expect(_read(buffer.shown), ['dropped 4 worker info', '3']);
    });

    test('adds up while nothing comes between', () {
      final buffer = ServerLogBuffer()
        ..add([_frame([], dropped: 3)], held: false);
      final id = buffer.shown.single.id;
      buffer.add([_frame([], dropped: 4)], held: false);

      expect(_read(buffer.shown), ['dropped 7 worker info']);
      expect(buffer.shown.single.id, id);
    });

    test('is a line of its own for each level and process role', () {
      final buffer = ServerLogBuffer()
        ..add([_frame([], dropped: 3)], held: false)
        ..add([
          _frame([], dropped: 1, level: ServerLogLevel.warn),
        ], held: false)
        ..add([_frame([], dropped: 4)], held: false);

      expect(_read(buffer.shown), [
        'dropped 4 worker info',
        'dropped 1 worker warn',
        'dropped 3 worker info',
      ]);
    });

    test('adds up across a release', () {
      final buffer = ServerLogBuffer()
        ..add([_frame([], dropped: 3)], held: false)
        ..add([_frame([], dropped: 4)], held: true)
        ..release();

      expect(_read(buffer.shown), ['dropped 7 worker info']);
    });
  });

  group('limits', () {
    test('the oldest record goes once there are too many', () {
      final buffer = ServerLogBuffer(maxRecords: 3)
        ..add([
          _frame([1, 2, 3]),
        ], held: false)
        ..add([
          _frame([4]),
        ], held: false);

      expect(_read(buffer.shown), ['4', '3', '2']);
    });

    test('the oldest waiting ones go, and are counted', () {
      final buffer = ServerLogBuffer(maxRecords: 3)
        ..add([
          _frame([0]),
        ], held: false)
        ..add([
          _frame([1, 2, 3, 4]),
        ], held: true)
        ..add([
          _frame([5]),
        ], held: true);

      expect(_read(buffer.shown), ['0']);
      expect(_read(buffer.waiting), ['5', '4', '3']);
      expect(buffer.skipped, 2);
    });

    test('a release puts the waiting ones first, and says how many were let '
        'go', () {
      final buffer = ServerLogBuffer(maxRecords: 3)
        ..add([
          _frame([0]),
        ], held: false)
        ..add([
          _frame([1, 2, 3, 4, 5]),
        ], held: true)
        ..release();

      expect(_read(buffer.shown), ['5', '4', '3', 'skipped 2']);
      expect(buffer.waiting, isEmpty);
      expect(buffer.skipped, 0);
    });

    test('dropped lines alone stay bounded', () {
      final buffer = ServerLogBuffer(maxRecords: 3);
      for (var i = 0; i < 100; i++) {
        buffer.add([
          _frame([], dropped: 1, processRole: i.isEven ? 'api' : 'worker'),
        ], held: false);
      }

      expect(buffer.shown, hasLength(6));
    });

    test('a dropped line let go while waiting still counts', () {
      final buffer = ServerLogBuffer(maxRecords: 3);
      for (var i = 0; i < 100; i++) {
        buffer.add([
          _frame([], dropped: 2, processRole: i.isEven ? 'api' : 'worker'),
        ], held: true);
      }

      // One line fewer than the list shows, kept for the note of what went.
      expect(buffer.waiting, hasLength(5));
      expect(buffer.skipped, 95 * 2);
    });

    test('a release of as many lines as can wait still says how many were let '
        'go', () {
      final buffer = ServerLogBuffer(maxRecords: 3)
        ..add([
          _frame([0]),
        ], held: false);
      for (var i = 0; i < 100; i++) {
        buffer.add([
          _frame([], dropped: 2, processRole: i.isEven ? 'api' : 'worker'),
        ], held: true);
      }
      buffer.release();

      expect(buffer.shown, hasLength(6));
      expect(_read(buffer.shown).last, 'skipped 190');
    });

    group('a gap let go with nothing counted', () {
      /// Holds [lines] lines that are no records, above what waits already.
      void wait(ServerLogBuffer buffer, int lines) {
        for (var i = 0; i < lines; i++) {
          buffer.add([
            _frame([], dropped: 2, processRole: i.isEven ? 'api' : 'worker'),
          ], held: true);
        }
      }

      test('is back where it was once they show', () {
        final buffer = ServerLogBuffer(maxRecords: 3)
          ..add([
            _frame([0]),
          ], held: false)
          ..addGap(held: true);
        wait(buffer, 5);
        expect(_read(buffer.waiting), isNot(contains('gap')));
        expect(buffer.skipped, 0);

        buffer.release();
        expect(buffer.shown, hasLength(6));
        expect(_read(buffer.shown).last, 'gap');

        // And only the once.
        buffer
          ..add([
            _frame([1]),
          ], held: true)
          ..release();
        expect(_read(buffer.shown).where((line) => line == 'gap'), isEmpty);
      });

      test('gives way to the count of what goes after it', () {
        final buffer = ServerLogBuffer(maxRecords: 3)..addGap(held: true);
        wait(buffer, 6);
        buffer.release();

        expect(_read(buffer.shown).last, 'skipped 2');
        expect(_read(buffer.shown), isNot(contains('gap')));
      });

      for (final levels in [
        [null, ServerLogLevel.info],
        [ServerLogLevel.info, null],
      ]) {
        test('is the lost connection, of that and a level that was off '
            '($levels)', () {
          final buffer = ServerLogBuffer(maxRecords: 3);
          for (final level in levels) {
            buffer.addGap(held: true, level: level);
          }
          wait(buffer, 5);
          buffer.release();

          expect(
            buffer.shown.last,
            isA<ServerLogGapEntry>().having((gap) => gap.level, 'level', null),
          );
        });
      }

      test('does not come back to a list that was cleared', () {
        final buffer = ServerLogBuffer(maxRecords: 3)..addGap(held: true);
        wait(buffer, 5);
        buffer
          ..clear()
          ..add([
            _frame([1]),
          ], held: true)
          ..release();

        expect(_read(buffer.shown), ['1']);
      });
    });
  });

  group('holding', () {
    test('a held list stands still, and says what was added', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([1]),
        ], held: false);
      final shown = buffer.shown;

      final added = buffer.add([
        _frame([2, 3]),
      ], held: true);

      expect(buffer.shown, same(shown));
      expect(added.map((entry) => entry.record.message), ['3', '2']);
    });

    test('a release with nothing waiting changes nothing', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([1]),
        ], held: false);
      final shown = buffer.shown;

      buffer.release();

      expect(buffer.shown, same(shown));
    });

    test('a gap stands where the connection was lost', () {
      final buffer = ServerLogBuffer()
        ..add([
          _frame([1]),
        ], held: false)
        ..addGap(held: false)
        ..add([
          _frame([2]),
        ], held: false)
        ..addGap(held: true)
        ..release();

      expect(_read(buffer.shown), ['gap', '2', 'gap', '1']);
    });

    test('two gaps with nothing between them are one', () {
      final buffer = ServerLogBuffer()
        ..addGap(held: false)
        ..addGap(held: false)
        ..addGap(held: true)
        ..release();

      expect(_read(buffer.shown), ['gap']);
    });
  });

  test('clearing leaves nothing, and no id is used again', () {
    final buffer = ServerLogBuffer(maxRecords: 3)
      ..add([
        _frame([1]),
      ], held: false)
      ..add([
        _frame([2, 3, 4, 5]),
      ], held: true);
    final ids = {
      for (final entry in [...buffer.shown, ...buffer.waiting]) entry.id,
    };
    expect(ids, hasLength(4));

    buffer.clear();
    expect(buffer.shown, isEmpty);
    expect(buffer.waiting, isEmpty);
    expect(buffer.skipped, 0);

    buffer.add([
      _frame([6]),
    ], held: false);
    expect(ids, isNot(contains(buffer.shown.single.id)));
  });
}
