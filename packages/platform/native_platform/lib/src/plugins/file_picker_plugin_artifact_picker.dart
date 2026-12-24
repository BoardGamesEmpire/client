import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:interfaces/plugins.dart';
import 'package:observability/observability.dart';

/// Chooses a plugin artifact through the platform's file picker, by way of
/// `file_picker` (#236).
///
/// It asks for any file. iOS and Android can't filter `.tgz` reliably, and the
/// server says when a file is not a plugin.
///
/// On iOS and Android the plugin copies the chosen file into a directory of
/// its own and leaves it there. Its clean-up deletes every copy, not one, so
/// this clears only once no copy is in use: the last file handed out has been
/// released, and no pick is open that may have made one. Elsewhere the file is
/// read where it is, and nothing is cleared.
///
/// `pickFile` and `clearTemporaryFiles` are the seams over the plugin, which
/// cannot run in a test; the defaults are the only code here that calls it.
class FilePickerPluginArtifactPicker implements PluginArtifactPicker {
  FilePickerPluginArtifactPicker({
    Future<PlatformFile?> Function()? pickFile,
    Future<void> Function()? clearTemporaryFiles,
  }) : _pickFile = pickFile ?? FilePicker.pickFile,
       _clearTemporaryFiles =
           clearTemporaryFiles ?? FilePicker.clearTemporaryFiles;

  static final BgeLogger _logger = BgeLogger('bge.platform.native.plugins');

  final Future<PlatformFile?> Function() _pickFile;
  final Future<void> Function() _clearTemporaryFiles;

  /// The open picks, and the files handed out and not released.
  int _inUse = 0;

  /// Whether the plugin may have made a copy since the last clean-up.
  bool _hasCopies = false;

  @override
  Future<PickedPluginArtifact?> pick() async {
    _inUse++;
    var handedOut = false;
    try {
      final file = await _pickFile();
      if (file == null) return null;
      _hasCopies = true;

      final length = file.lengthSync() ?? await file.length();
      if (length == null) {
        throw const PluginArtifactUnreadableException(
          'The length of the chosen file is unknown',
        );
      }
      handedOut = true;
      return _PickedFile(file, length: length, onRelease: _letGo);
    } finally {
      if (!handedOut) await _letGo();
    }
  }

  Future<void> _letGo() async {
    if (--_inUse > 0 || !_hasCopies) return;
    _hasCopies = false;
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      await _clearTemporaryFiles();
    } on Object catch (error, stackTrace) {
      _logger.warn(
        "Could not clear the file picker's temporary files after choosing a "
        'plugin artifact',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}

class _PickedFile implements PickedPluginArtifact {
  _PickedFile(this._file, {required this.length, required this._onRelease});

  final PlatformFile _file;
  final Future<void> Function() _onRelease;
  bool _released = false;

  @override
  String get name => _file.name;

  @override
  final int length;

  @override
  Stream<Uint8List> open() {
    if (_released) throw StateError('The plugin artifact was released');
    return _file.readAsByteStream();
  }

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    await _onRelease();
  }
}
