@TestOn('browser')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/plugins.dart';
import 'package:network_interface/network_interface.dart';

/// An upload over a real `XMLHttpRequest` (#236).
///
/// Dio's browser adapter opens the request, then collects the body, with its
/// connect timer running and nothing listening to its result yet. So a slow
/// read timed out, and a cancel or a failed read reached the zone as an
/// uncaught error, which in the app is a crash report. A VM test can't see any
/// of it: the adapter is what goes wrong.
class _File implements PickedPluginArtifact {
  _File(this.read, {required this.length});

  final Stream<Uint8List> Function() read;

  @override
  String get name => 'bgg.tgz';

  @override
  final int length;

  @override
  Stream<Uint8List> open() => read();

  @override
  Future<void> release() async {}
}

/// How a post ended, how much of its body went, and what reached the zone.
typedef _Outcome = ({
  Object? error,
  List<(int, int)> progress,
  List<Object> uncaught,
});

const _connectTimeout = Duration(milliseconds: 500);

/// Sends [file] to a route the test's server doesn't have, whose 404 is
/// transient, and waits past the connect timeout for anything left running.
Future<_Outcome> _send(PickedPluginArtifact file, {Future<void>? cancelled}) {
  final uncaught = <Object>[];
  final progress = <(int, int)>[];
  final done = Completer<_Outcome>();
  unawaited(
    runZonedGuarded(() async {
      final remote = PluginArtifactRemoteDataSourceImpl(
        Dio(
          BaseOptions(
            baseUrl: Uri.base.origin,
            connectTimeout: _connectTimeout,
            validateStatus: (_) => true,
          ),
        ),
      );
      Object? error;
      try {
        await remote.post(
          PluginArtifactUpload(file),
          sha256: 'ab' * 32,
          onSendProgress: (sent, total) => progress.add((sent, total)),
          cancelled: cancelled,
        );
      } on Object catch (caught) {
        error = caught;
      }
      await Future<void>.delayed(_connectTimeout * 2);
      done.complete((error: error, progress: progress, uncaught: uncaught));
    }, (error, _) => uncaught.add(error)),
  );
  return done.future;
}

void main() {
  Stream<Uint8List> slowly(int chunks) async* {
    for (var i = 0; i < chunks; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      yield Uint8List(1000);
    }
  }

  test('a file that reads slower than the connect timeout is sent', () async {
    final outcome = await _send(_File(() => slowly(20), length: 20000));

    // The server answered, so the request got there.
    expect(
      outcome.error,
      isA<PluginTransientException>().having(
        (e) => e.statusCode,
        'statusCode',
        404,
      ),
    );
    expect(outcome.progress.last.$1, greaterThan(20000));
    expect(outcome.uncaught, isEmpty);
  });

  test('a cancel while the file is read sends nothing and leaves no error '
      'behind', () async {
    final outcome = await _send(
      _File(() => slowly(20), length: 20000),
      cancelled: Future.delayed(const Duration(milliseconds: 120)),
    );

    expect(outcome.error, isA<PluginPostCancelledException>());
    expect(outcome.progress, isEmpty);
    expect(outcome.uncaught, isEmpty);
  });

  test('a cancel as the body is handed over leaves no error behind', () async {
    final read = Completer<void>();
    Stream<Uint8List> bytes() async* {
      yield Uint8List(1000);
      read.complete();
    }

    final outcome = await _send(
      _File(bytes, length: 1000),
      cancelled: read.future.then((_) => Future(() {})),
    );

    expect(outcome.error, isA<PluginPostCancelledException>());
    expect(outcome.uncaught, isEmpty);
  });

  test('a file that fails partway leaves no error behind', () async {
    Stream<Uint8List> bytes() async* {
      yield Uint8List(1000);
      throw StateError('gone');
    }

    final outcome = await _send(_File(bytes, length: 2000));

    expect(outcome.error, isA<PluginArtifactUnreadableException>());
    expect(outcome.progress, isEmpty);
    expect(outcome.uncaught, isEmpty);
  });
}
