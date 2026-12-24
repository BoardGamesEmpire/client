import 'dart:async';
import 'dart:typed_data';

import 'package:interfaces/plugins.dart';

/// One reading of a picked plugin artifact, to its end or until [stop] (#236).
///
/// It sits between the file and Dio because `FormData` listens to a file
/// without ever cancelling: a post that was cancelled or answered early would
/// leave the file being read, and its owner could not release it. It also
/// keeps what went wrong with the file, which Dio reports as it does a lost
/// connection.
final class PluginArtifactReading {
  PluginArtifactReading(this._file);

  final PickedPluginArtifact _file;
  StreamSubscription<Uint8List>? _source;
  int _read = 0;
  bool _stopped = false;

  /// Why the file could not be read to its end, or null.
  PluginArtifactUnreadableException? get failure => _failure;
  PluginArtifactUnreadableException? _failure;

  late final StreamController<Uint8List> _out = StreamController(
    onListen: _start,
    onPause: () => _source?.pause(),
    onResume: () => _source?.resume(),
    onCancel: stop,
  );

  /// The file's bytes. Ends with [failure] when there is one, and just ends
  /// when stopped.
  Stream<Uint8List> get stream => _out.stream;

  /// Stops reading. Completes once the file is let go of.
  Future<void> stop() async {
    _stopped = true;
    if (!_out.isClosed) unawaited(_out.close());
    try {
      await _source?.cancel();
    } on Object {
      // The file could not be closed. Nothing is reading it either way.
    }
  }

  void _start() {
    if (_stopped) return;
    try {
      _source = _file.open().listen(
        _take,
        onError: _fail,
        onDone: () {
          // A file that shrank would leave the request short of the length it
          // announced, and the server waiting for the rest.
          if (_read != _file.length) return _fail('it has changed');
          unawaited(_out.close());
        },
        cancelOnError: true,
      );
    } on Object catch (error) {
      _fail(error);
    }
  }

  void _take(Uint8List chunk) {
    if (_out.isClosed) return;
    _read += chunk.length;
    if (_read > _file.length) return _fail('it has changed');
    _out.add(chunk);
  }

  void _fail(Object cause) {
    if (_out.isClosed) return;
    final failure = _failure = PluginArtifactUnreadableException(
      'The plugin artifact could not be read',
      cause: cause,
    );
    _out.addError(failure);
    unawaited(stop());
  }
}
