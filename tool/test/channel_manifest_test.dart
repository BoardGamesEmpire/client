// What the release manifest says after a release, and what it refuses. An
// installed app reads this file for as long as it is installed, so a wrong
// one reaches people no later release can fix.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../src/channel_manifest.dart';
import 'fixture_workspace.dart';

const _sha = '02cd82ccc537226178fe0a63dbf5623eaeb3a6dd140475621336b516b9bee752';
final String _otherSha = 'a' * 64;

const _url =
    'https://github.com/BoardGamesEmpire/client/releases/download/v0.62.0/'
    'bge-0.62.0-android-universal.apk';
const _notesUrl =
    'https://github.com/BoardGamesEmpire/client/releases/tag/v0.62.0';

const _manifest =
    '''
{
  "channels": {
    "edge": {
      "android": {
        "version": "0.62.0",
        "buildNumber": 1234,
        "url": "$_url",
        "sha256": "$_sha",
        "notesUrl": "$_notesUrl",
        "publishedAt": "2026-12-27T11:44:47Z"
      }
    }
  }
}
''';

ManifestEntry entry(
  String version, {
  int buildNumber = 1234,
  String url = _url,
  String sha256 = _sha,
  String notesUrl = _notesUrl,
  String publishedAt = '2026-12-27T11:44:47Z',
}) => ManifestEntry(
  version: version,
  buildNumber: buildNumber,
  url: url,
  sha256: sha256,
  notesUrl: notesUrl,
  publishedAt: publishedAt,
);

String? update(String? current, ManifestEntry entry) => updateManifest(
  current: current,
  channel: 'edge',
  platform: 'android',
  entry: entry,
);

/// The manifest's JSON after `edge`'s Android entry becomes [entry].
Map<String, dynamic> updated(
  Map<String, Object?> current,
  ManifestEntry entry,
) => jsonDecode(update(jsonEncode(current), entry)!) as Map<String, dynamic>;

Matcher refusal(String messageHas) => throwsA(
  isA<ManifestException>().having(
    (e) => e.message,
    'message',
    contains(messageHas),
  ),
);

void main() {
  group('updateManifest', () {
    test('creates the manifest when there is none', () {
      expect(update(null, entry('0.62.0')), _manifest);
    });

    test('moves a channel to a higher version, by number not by text', () {
      final text = update(update(null, entry('0.9.0')), entry('0.10.0'))!;

      expect(text, contains('"version": "0.10.0"'));
      expect(text, isNot(contains('0.9.0')));
    });

    test('leaves a channel on a higher version alone', () {
      expect(update(update(null, entry('0.10.0')), entry('0.9.0')), isNull);
    });

    test('replaces the same version when its checksum changed', () {
      final text = update(_manifest, entry('0.62.0', sha256: _otherSha))!;

      expect(text, contains(_otherSha));
      expect(text, isNot(contains(_sha)));
    });

    test('leaves an identical entry alone', () {
      expect(update(_manifest, entry('0.62.0')), isNull);
    });

    test('keeps channels, platforms and fields it does not know', () {
      const stable = {
        'android': {'version': '0.50.0', 'later': true},
      };
      const macos = {'version': '0.61.0'};
      final before = {
        'note': 'x',
        'channels': {
          'stable': stable,
          'edge': {
            'macos': macos,
            'android': {'version': '0.61.0'},
          },
        },
      };

      final after = updated(before, entry('0.62.0'));

      expect(after['note'], 'x');
      final channels = after['channels'] as Map<String, dynamic>;
      expect(channels['stable'], stable);
      final edge = channels['edge'] as Map<String, dynamic>;
      expect(edge['macos'], macos);
      expect((edge['android'] as Map<String, dynamic>)['version'], '0.62.0');
    });

    for (final (name, channels) in <(String, Map<String, Object?>)>[
      ('no channel', {}),
      (
        'only another channel',
        {
          'stable': {
            'android': {'version': '0.50.0'},
          },
        },
      ),
      (
        'only another platform',
        {
          'edge': {
            'macos': {'version': '0.61.0'},
          },
        },
      ),
    ]) {
      test('adds its entry to a manifest with $name', () {
        final after =
            updated({'channels': channels}, entry('0.62.0'))['channels']
                as Map<String, dynamic>;

        final edge = after['edge'] as Map<String, dynamic>;
        expect((edge['android'] as Map<String, dynamic>)['version'], '0.62.0');
        expect(after['stable'], channels['stable']);
        expect(edge['macos'], (channels['edge'] as Map?)?['macos']);
      });
    }

    for (final current in [
      '',
      '{',
      '[]',
      '{}',
      '{"channels": []}',
      '{"channels": {"edge": []}}',
      '{"channels": {"edge": null}}',
      '{"channels": {"edge": {"android": null}}}',
      '{"channels": {"edge": {"android": []}}}',
      '{"channels": {"edge": {"android": {}}}}',
      '{"channels": {"edge": {"android": {"version": 1}}}}',
      '{"channels": {"edge": {"android": {"version": "latest"}}}}',
      '{"channels":{"edge":{"android":{"version":"9999999999999999999.0.0"}}}}',
    ]) {
      test('refuses a manifest it cannot read: $current', () {
        expect(
          () => update(current, entry('0.62.0')),
          throwsA(isA<ManifestException>()),
        );
      });
    }
  });

  group('an entry is refused, by name, with', () {
    for (final (field, name, build) in <(String, String, void Function())>[
      ('version', 'two numbers', () => entry('0.62')),
      ('version', 'a build number', () => entry('0.62.0+1')),
      (
        'version',
        'a number too large to compare',
        () => entry('99999999999999999999.0.0'),
      ),
      ('buildNumber', 'zero', () => entry('0.62.0', buildNumber: 0)),
      ('url', 'plain http', () => entry('0.62.0', url: 'http://x.example/a')),
      ('url', 'no host', () => entry('0.62.0', url: 'https://')),
      (
        'sha256',
        'capitals',
        () => entry('0.62.0', sha256: _sha.toUpperCase()),
      ),
      (
        'sha256',
        '63 digits',
        () => entry('0.62.0', sha256: _sha.substring(1)),
      ),
      (
        'notesUrl',
        'plain http',
        () => entry('0.62.0', notesUrl: 'http://x.example/a'),
      ),
      (
        'publishedAt',
        'a date alone',
        () => entry('0.62.0', publishedAt: '2026-12-27'),
      ),
    ]) {
      test('$field: $name', () => expect(build, refusal(field)));
    }
  });

  group('the command', () {
    late Directory tmp;
    late File file;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('channel_manifest_');
      file = File('${tmp.path}/v1/channels.json');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    ProcessResult run({
      String version = '0.62.0',
      String buildNumber = '1234',
      bool withSha = true,
      List<String> extra = const [],
    }) => Process.runSync(Platform.resolvedExecutable, [
      'run',
      '--packages=${packageConfig.path}',
      '${repoRoot.path}/tool/channel_manifest.dart',
      ...['--manifest', file.path],
      ...['--channel', 'edge'],
      ...['--platform', 'android'],
      ...['--version', version],
      ...['--build-number', buildNumber],
      ...['--url', _url],
      if (withSha) ...['--sha256', _sha],
      ...['--notes-url', _notesUrl],
      ...['--published-at', '2026-12-27T11:44:47Z'],
      ...extra,
    ]);

    test('creates the file and its folder', () {
      final result = run();

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(file.readAsStringSync(), _manifest);
    });

    test("leaves a higher version's file untouched", () {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync(_manifest);

      final result = run(version: '0.61.0');

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(file.readAsStringSync(), _manifest);
    });

    test('leaves the file untouched when it refuses', () {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync('{');

      expect(run().exitCode, 1);
      expect(file.readAsStringSync(), '{');
    });

    // Writing into the file truncates it first, so a full disk would leave
    // half a manifest. A second hard link sees any such write, and goes on
    // naming the old file when a finished one takes its place.
    test('replaces the file whole, and leaves nothing beside it', () {
      expect(run(version: '0.61.0').exitCode, 0);
      final before = file.readAsStringSync();
      final old = File('${tmp.path}/old.json');
      expect(Process.runSync('ln', [file.path, old.path]).exitCode, 0);

      final result = run();

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(file.readAsStringSync(), _manifest);
      expect(old.readAsStringSync(), before);
      expect(file.parent.listSync().map((e) => e.path), [file.path]);
    });

    test('refuses a missing flag', () {
      expect(run(withSha: false).exitCode, 64);
      expect(file.existsSync(), isFalse);
    });

    test('refuses a flag it does not know', () {
      expect(run(extra: ['--size', '1']).exitCode, 64);
      expect(file.existsSync(), isFalse);
    });

    // What an unset variable in CI looks like, and a forgotten value.
    for (final version in ['', '--url']) {
      test('refuses "$version" as a value, and names the flag', () {
        final result = run(version: version);

        expect(result.exitCode, 64);
        expect(result.stderr, contains('--version needs a value'));
        expect(file.existsSync(), isFalse);
      });
    }

    test('refuses a build number that is not a number', () {
      expect(run(buildNumber: 'abc').exitCode, 64);
      expect(file.existsSync(), isFalse);
    });
  });
}
