@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/plugins.dart';
import 'package:web/web.dart' as web;
import 'package:web_platform/web_storage_composition.dart';

/// Chooses [file] in [input], as a user does.
void _choose(web.HTMLInputElement input, web.File file) {
  input
    ..files = (web.DataTransfer()..items.add(file)).files
    ..dispatchEvent(web.Event('change'));
}

web.File _fileOf(Uint8List bytes) =>
    web.File([bytes.toJS].toJS, 'bgg-1.2.0.tgz');

Future<Uint8List> _read(PickedPluginArtifact file) async {
  final bytes = BytesBuilder(copy: false);
  await file.open().forEach(bytes.add);
  return bytes.takeBytes();
}

void main() {
  test('a file of several slices comes back byte for byte, each time it is '
      'opened', () async {
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 5 * 512 * 1024; i++) (i * 31 + i ~/ 251) % 256,
    ]);
    final picker = BrowserPluginArtifactPicker(
      show: (input) => _choose(input, _fileOf(bytes)),
    );

    final file = (await picker.pick())!;

    expect(file.name, 'bgg-1.2.0.tgz');
    expect(file.length, bytes.length);
    expect(await file.open().length, 3, reason: '2.5 MiB in 1 MiB slices');
    expect(await _read(file), bytes);
    expect(await _read(file), bytes);
    await file.release();
    await file.release();
  });

  test("a released file can't be opened", () async {
    final picker = BrowserPluginArtifactPicker(
      show: (input) => _choose(input, _fileOf(Uint8List(3))),
    );
    final file = (await picker.pick())!;

    await file.release();

    expect(file.open, throwsStateError);
  });

  test('a picker closed without choosing is null', () async {
    final picker = BrowserPluginArtifactPicker(
      show: (input) => input.dispatchEvent(web.Event('cancel')),
    );

    expect(await picker.pick(), isNull);
  });

  test('asks for one file of any type, and leaves nothing on the '
      'page', () async {
    final before = web.document.querySelectorAll('input[type=file]').length;
    web.HTMLInputElement? shown;
    final picker = BrowserPluginArtifactPicker(
      show: (input) {
        shown = input;
        input.dispatchEvent(web.Event('cancel'));
      },
    );

    await picker.pick();

    expect(shown!.type, 'file');
    expect(shown!.multiple, isFalse);
    expect(shown!.accept, isEmpty);
    expect(
      web.document.querySelectorAll('input[type=file]').length,
      before,
    );
  });

  test('a second pick ends the first, which a browser with no cancel event '
      'never does', () async {
    final inputs = <web.HTMLInputElement>[];
    final picker = BrowserPluginArtifactPicker(show: inputs.add);

    final first = picker.pick();
    final second = picker.pick();

    expect(await first, isNull);
    _choose(inputs.last, _fileOf(Uint8List(3)));
    expect((await second)!.length, 3);
  });

  test('a file picker that will not open throws', () async {
    final picker = BrowserPluginArtifactPicker(
      show: (_) => throw StateError('blocked'),
    );

    await expectLater(picker.pick(), throwsStateError);
  });
}
