import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/import/import_live_frame.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

ImportLiveFrame? _read(String event, Object? data) =>
    importLiveFrame(LiveTopicFrame(event: event, data: data));

/// What a job's frame says, or null where it isn't one.
(String, ImportJobStatus, String?)? _job(String event, Object? data) =>
    switch (_read(event, data)) {
      ImportJobFrame(:final jobId, :final status, :final gameId) => (
        jobId,
        status,
        gameId,
      ),
      _ => null,
    };

void main() {
  test("a batch's topic is named for its id", () {
    expect(importBatchTopic('b1'), 'import:b1');
  });

  test("each job's event reads as its status, by the event's name", () {
    // The body's own status is not what is read.
    const data = {'jobId': 'j1', 'externalId': '926', 'status': 'Pending'};

    expect(
      _job('import:job-started', data),
      ('j1', ImportJobStatus.running, null),
    );
    expect(
      _job('import:job-completed', {...data, 'gameId': 'g1'}),
      ('j1', ImportJobStatus.completed, 'g1'),
    );
    expect(
      _job('import:job-failed', data),
      ('j1', ImportJobStatus.failed, null),
    );
  });

  test("a batch's end reads whatever its body holds", () {
    for (final data in <Object?>[
      const {'batchId': 'b1'},
      null,
      'nonsense',
    ]) {
      expect(
        _read('import:batch-completed', data),
        isA<ImportBatchCompletedFrame>(),
      );
    }
  });

  test('a job frame with no usable job id is none', () {
    for (final data in <Object?>[
      null,
      'j1',
      const ['j1'],
      const <String, Object?>{},
      const {'jobId': ''},
      const {'jobId': 7},
      const {'jobId': null},
    ]) {
      expect(_read('import:job-completed', data), isNull, reason: '$data');
    }
  });

  test('a completed frame with no usable game id still reads', () {
    for (final data in <Object?>[
      const {'jobId': 'j1'},
      const {'jobId': 'j1', 'gameId': ''},
      const {'jobId': 'j1', 'gameId': 7},
    ]) {
      expect(
        _job('import:job-completed', data),
        ('j1', ImportJobStatus.completed, null),
        reason: '$data',
      );
    }
  });

  test('any other event is none', () {
    expect(_read('import:job-queued', const {'jobId': 'j1'}), isNull);
    expect(_read('chat:typing', const {'jobId': 'j1'}), isNull);
  });
}
