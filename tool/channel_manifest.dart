// Records a release in the release manifest, the file an installed app reads
// to find out whether a newer build exists (#827).
//
// CI's `channel-manifest` job runs it on a release commit, over a checkout of
// the `channels` branch (tool/channels_branch.sh). docs/dev/release-manifest.md
// describes the file.
//
// Usage, from the workspace root, with every flag given:
//   dart run tool/channel_manifest.dart --manifest <path>
//     --channel <name> --platform <name> --version <X.Y.Z>
//     --build-number <n> --url <https url> --sha256 <hex>
//     --notes-url <https url> --published-at <YYYY-MM-DDThh:mm:ssZ>
//
// Rewrites <path>, or creates it. Leaves it alone, and still exits 0, when it
// already says this or names a higher version.
//
// Exits 1, leaving <path> as it was, when <path> isn't a manifest, can't be
// read or written, or a value isn't one an app could use. Exits 64 on bad
// arguments.

import 'dart:io';

import 'src/channel_manifest.dart';

const _flags = [
  '--manifest',
  '--channel',
  '--platform',
  '--version',
  '--build-number',
  '--url',
  '--sha256',
  '--notes-url',
  '--published-at',
];

void main(List<String> args) {
  final values = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    final flag = args[i];
    if (!_flags.contains(flag)) _usage('Unknown argument: $flag');
    // An unset variable reaches here as "", and a forgotten value as the
    // next flag.
    final value = i + 1 < args.length ? args[i + 1] : '';
    if (value.isEmpty || value.startsWith('-')) {
      _usage('$flag needs a value, got "$value".');
    }
    values[flag] = value;
  }
  final missing = [
    for (final flag in _flags)
      if (!values.containsKey(flag)) flag,
  ];
  if (missing.isNotEmpty) _usage('Missing: ${missing.join(', ')}');
  final buildNumber = int.tryParse(values['--build-number']!);
  if (buildNumber == null) {
    _usage(
      '--build-number needs a number, got "${values['--build-number']}".',
    );
  }

  final file = File(values['--manifest']!);
  final channel = values['--channel']!;
  final platform = values['--platform']!;
  final version = values['--version']!;
  try {
    final text = updateManifest(
      current: file.existsSync() ? file.readAsStringSync() : null,
      channel: channel,
      platform: platform,
      entry: ManifestEntry(
        version: version,
        buildNumber: buildNumber,
        url: values['--url']!,
        sha256: values['--sha256']!,
        notesUrl: values['--notes-url']!,
        publishedAt: values['--published-at']!,
      ),
    );
    if (text == null) {
      stdout.writeln(
        'Left $channel on $platform as it is: it already names $version as '
        'given, or a higher version.',
      );
      return;
    }
    _replace(file, text);
    stdout.writeln('Moved $channel on $platform to $version.');
  } on ManifestException catch (e) {
    stderr.writeln(e.message);
    exit(1);
  } on FileSystemException catch (e) {
    stderr.writeln('Could not update ${file.path}: $e');
    exit(1);
  }
}

/// Puts [text] in [file] by way of a staging file beside it. Writing into
/// [file] itself would empty it first, so a full disk would lose it.
void _replace(File file, String text) {
  final staged = File('${file.path}.partial');
  try {
    staged
      ..createSync(recursive: true)
      ..writeAsStringSync(text)
      ..renameSync(file.path);
  } on FileSystemException {
    try {
      if (staged.existsSync()) staged.deleteSync();
    } on FileSystemException {
      // The first failure is the one worth reporting.
    }
    rethrow;
  }
}

Never _usage(String problem) {
  stderr
    ..writeln(problem)
    ..writeln(
      'Usage: dart run tool/channel_manifest.dart '
      '${_flags.map((f) => '$f <value>').join(' ')}',
    );
  exit(64); // EX_USAGE
}
