import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/plugins.dart';
import 'package:logging/logging.dart';
import 'package:native_platform/src/plugins/file_picker_plugin_artifact_picker.dart';

/// A picked file as the plugin hands one over: its length known at once, only
/// after asking, or not at all.
base class _PlatformFile extends PlatformFile {
  _PlatformFile({
    this.known = 4,
    this.asked,
    List<int> bytes = const [1, 2, 3, 4],
  }) : _bytes = Uint8List.fromList(bytes);

  @override
  String get name => 'bgg.tgz';

  final int? known;
  final int? asked;
  final Uint8List _bytes;

  @override
  int? lengthSync() => known;

  @override
  Future<int?> length() async => known ?? asked;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromIterable([
    Uint8List.sublistView(_bytes, 0, 2),
    Uint8List.sublistView(_bytes, 2),
  ]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<List<int>> _read(PickedPluginArtifact file) async => [
  await for (final chunk in file.open()) ...chunk,
];

void main() {
  late int cleared;

  setUp(() => cleared = 0);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  FilePickerPluginArtifactPicker pickerOf(
    List<PlatformFile?> files, {
    Future<void> Function()? clear,
  }) {
    final queue = [...files];
    return FilePickerPluginArtifactPicker(
      pickFile: () async => queue.removeAt(0),
      clearTemporaryFiles: clear ?? () async => cleared++,
    );
  }

  test('hands over the name, the length and the bytes, each time it is '
      'opened', () async {
    final file = (await pickerOf([_PlatformFile()]).pick())!;

    expect(file.name, 'bgg.tgz');
    expect(file.length, 4);
    expect(await _read(file), [1, 2, 3, 4]);
    expect(await _read(file), [1, 2, 3, 4]);
  });

  test("a released file can't be opened, with another still in use", () async {
    final picker = pickerOf([_PlatformFile(), _PlatformFile()]);
    final first = (await picker.pick())!;
    final second = (await picker.pick())!;

    await first.release();

    expect(first.open, throwsStateError);
    expect(await _read(second), [1, 2, 3, 4]);
  });

  test('a picker closed without choosing is null', () async {
    expect(await pickerOf([null]).pick(), isNull);
    expect(cleared, 0);
  });

  test('asks for a length the plugin does not know yet', () async {
    final file = await pickerOf([
      _PlatformFile(known: null, asked: 4),
    ]).pick();

    expect(file!.length, 4);
  });

  test('an error from the plugin propagates', () async {
    final picker = FilePickerPluginArtifactPicker(
      pickFile: () async => throw StateError('no picker'),
      clearTemporaryFiles: () async {},
    );

    await expectLater(picker.pick(), throwsStateError);
  });

  // The plugin copies a picked file only on these two. Its clean-up deletes
  // every copy it has made, not one.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    group("the picker's copies on ${platform.name}", () {
      setUp(() => debugDefaultTargetPlatformOverride = platform);

      test('are cleared once the last file is released, and once', () async {
        final picker = pickerOf([_PlatformFile(), _PlatformFile()]);
        final first = (await picker.pick())!;
        final second = (await picker.pick())!;

        await first.release();
        await first.release();
        expect(cleared, 0, reason: 'the second file is a copy too');

        await second.release();
        expect(cleared, 1);

        await second.release();
        expect(cleared, 1);
      });

      test('are kept while a pick is open', () async {
        final next = Completer<PlatformFile?>();
        final answers = [Future<PlatformFile?>.value(_PlatformFile())];
        final picker = FilePickerPluginArtifactPicker(
          pickFile: () => answers.isEmpty ? next.future : answers.removeAt(0),
          clearTemporaryFiles: () async => cleared++,
        );
        final first = (await picker.pick())!;
        final pending = picker.pick();

        await first.release();
        expect(cleared, 0, reason: 'the next copy may be there already');

        next.complete(null);
        expect(await pending, isNull);
        expect(cleared, 1);
      });

      test('are cleared after a file whose length nobody knows', () async {
        final picker = pickerOf([_PlatformFile(known: null)]);

        await expectLater(
          picker.pick(),
          throwsA(isA<PluginArtifactUnreadableException>()),
        );
        expect(cleared, 1);
      });

      test('that will not clear are logged, never thrown', () async {
        final records = <LogRecord>[];
        final subscription = Logger.root.onRecord.listen(records.add);
        addTearDown(subscription.cancel);
        final failure = StateError('the cache is read-only');
        final picker = pickerOf([
          _PlatformFile(),
        ], clear: () async => throw failure);

        await (await picker.pick())!.release();

        expect(
          records,
          contains(
            isA<LogRecord>()
                .having((r) => r.level, 'level', Level.WARNING)
                .having((r) => r.error, 'error', same(failure)),
          ),
        );
      });
    });
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    test('${platform.name} copies nothing, so nothing is cleared', () async {
      debugDefaultTargetPlatformOverride = platform;

      await (await pickerOf([_PlatformFile()]).pick())!.release();

      expect(cleared, 0);
    });
  }
}
