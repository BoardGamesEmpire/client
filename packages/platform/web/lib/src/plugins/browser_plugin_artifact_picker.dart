import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:interfaces/plugins.dart';
import 'package:web/web.dart' as web;

/// Chooses a plugin artifact through the browser's own file dialog (#236).
///
/// It asks for any file, as the native picker does: the server says when a
/// file is not a plugin.
///
/// `show` is the seam over the dialog, which a test can't open or answer; the
/// default clicks the input.
class BrowserPluginArtifactPicker implements PluginArtifactPicker {
  BrowserPluginArtifactPicker({
    void Function(web.HTMLInputElement input)? show,
  }) : _show = show ?? _click;

  final void Function(web.HTMLInputElement input) _show;

  Completer<PickedPluginArtifact?>? _open;

  @override
  Future<PickedPluginArtifact?> pick() async {
    // A browser too old to have the `cancel` event never says that a dialog
    // was closed. Another pick means it was.
    _finish(_open, null);
    final chosen = _open = Completer<PickedPluginArtifact?>();

    final input = web.HTMLInputElement()
      ..type = 'file'
      ..style.display = 'none';
    input
      ..addEventListener(
        'change',
        ((web.Event _) {
          final file = input.files?.item(0);
          _finish(chosen, file == null ? null : _BrowserFile(file));
        }).toJS,
      )
      ..addEventListener(
        'cancel',
        ((web.Event _) => _finish(chosen, null)).toJS,
      );
    // On the page, since WebKit can drop one that isn't before it answers.
    web.document.body?.append(input);
    try {
      _show(input);
      return await chosen.future;
    } finally {
      input.remove();
    }
  }

  static void _finish(
    Completer<PickedPluginArtifact?>? chosen,
    PickedPluginArtifact? file,
  ) {
    if (chosen != null && !chosen.isCompleted) chosen.complete(file);
  }

  static void _click(web.HTMLInputElement input) => input.click();
}

/// A file the browser holds. It is read from the disk as it is needed, so
/// releasing it only ends its use.
class _BrowserFile implements PickedPluginArtifact {
  _BrowserFile(this._file);

  /// Small enough that a cancel stops the read soon, and large enough that a
  /// 100 MiB file is a hundred reads.
  static const int _sliceLength = 1024 * 1024;

  final web.File _file;
  bool _released = false;

  @override
  String get name => _file.name;

  @override
  int get length => _file.size;

  @override
  Stream<Uint8List> open() {
    if (_released) throw StateError('The plugin artifact was released');
    return _slices();
  }

  Stream<Uint8List> _slices() async* {
    for (var start = 0; start < length; start += _sliceLength) {
      final slice = _file.slice(start, math.min(start + _sliceLength, length));
      yield (await slice.arrayBuffer().toDart).toDart.asUint8List();
    }
  }

  @override
  Future<void> release() async => _released = true;
}
