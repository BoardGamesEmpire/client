// How channels_branch.sh reads and writes the branch that holds the release
// manifest. Installed apps read that branch, so a push must never lose what
// is on it, and a remote that can't be read must not look like a first run.
@TestOn('!windows')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'fixture_workspace.dart';

void main() {
  late Directory tmp;
  late String remote;

  // The script commits, so it needs an identity, which CI's runners lack, and
  // none of the developer's own config, which may sign every commit.
  final environment = Map.of(Platform.environment)
    ..removeWhere((name, _) => name.startsWith('GIT_'))
    ..addAll({
      'GIT_AUTHOR_NAME': 't',
      'GIT_AUTHOR_EMAIL': 't@example.invalid',
      'GIT_COMMITTER_NAME': 't',
      'GIT_COMMITTER_EMAIL': 't@example.invalid',
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_CONFIG_NOSYSTEM': '1',
    });

  ProcessResult run(String executable, List<String> args) => Process.runSync(
    executable,
    args,
    workingDirectory: tmp.path,
    environment: environment,
    includeParentEnvironment: false,
  );

  String git(List<String> args) {
    final result = run('git', args);
    if (result.exitCode != 0) {
      fail('git ${args.join(' ')} failed:\n${result.stderr}');
    }
    return '${result.stdout}'.trim();
  }

  ProcessResult script(List<String> args) =>
      run('${repoRoot.path}/tool/channels_branch.sh', args);

  /// Checks the branch out into a new folder, and returns it.
  String checkout(String name) {
    final dir = '${tmp.path}/$name';
    final result = script(['checkout', remote, dir]);
    if (result.exitCode != 0) fail('checkout failed:\n${result.stderr}');
    return dir;
  }

  void write(String dir, String text) => (File(
    '$dir/v1/channels.json',
  )..createSync(recursive: true)).writeAsStringSync(text);

  ProcessResult push(String dir) => script(['push', dir, 'chore: a release']);

  String onBranch() => git(['-C', remote, 'show', 'channels:v1/channels.json']);

  String commits() => git(['-C', remote, 'rev-list', '--count', 'channels']);

  setUp(() {
    tmp = Directory(
      Directory.systemTemp
          .createTempSync('channels_branch_')
          .resolveSymbolicLinksSync(),
    );
    remote = '${tmp.path}/remote.git';
    final work = '${tmp.path}/work';
    git(['init', '-q', '--bare', '-b', 'main', remote]);
    git(['init', '-q', '-b', 'main', work]);
    File('$work/a.txt').writeAsStringSync('a');
    git(['-C', work, 'add', '-A']);
    git(['-C', work, 'commit', '-q', '-m', 'a']);
    git(['-C', work, 'push', '-q', remote, 'main']);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the first push creates the branch, with only the manifest', () {
    final dir = checkout('one');
    write(dir, 'first');

    final result = push(dir);

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(
      git(['-C', remote, 'ls-tree', '-r', '--name-only', 'channels']),
      'v1/channels.json',
    );
    expect(onBranch(), 'first');
    expect(
      run('git', ['-C', remote, 'merge-base', 'main', 'channels']).exitCode,
      isNot(0),
      reason: 'channels should share no history with main',
    );
  });

  test('a later push adds one commit to what is there', () {
    write(checkout('one'), 'first');
    push('${tmp.path}/one');

    final dir = checkout('two');
    expect(File('$dir/v1/channels.json').readAsStringSync(), 'first');
    write(dir, 'second');

    expect(push(dir).exitCode, 0);
    expect(onBranch(), 'second');
    expect(commits(), '2');
  });

  test('pushes the manifest and nothing else in the folder', () {
    final dir = checkout('one');
    write(dir, 'first');
    File('$dir/stray.txt').writeAsStringSync('x');

    push(dir);

    expect(
      git(['-C', remote, 'ls-tree', '-r', '--name-only', 'channels']),
      'v1/channels.json',
    );
  });

  test('an unchanged manifest pushes nothing', () {
    write(checkout('one'), 'first');
    push('${tmp.path}/one');

    expect(push(checkout('two')).exitCode, 0);
    expect(commits(), '1');
  });

  test('a remote that cannot be read fails, and is not a first run', () {
    final dir = '${tmp.path}/one';

    final result = script(['checkout', '${tmp.path}/nowhere.git', dir]);

    expect(result.exitCode, isNot(0));
    expect(Directory(dir).existsSync(), isFalse);
  });

  test('a push that lost a race fails, and keeps what won', () {
    write(checkout('zero'), 'zero');
    push('${tmp.path}/zero');
    final first = checkout('one');
    final second = checkout('two');
    write(first, 'first');
    write(second, 'second');

    expect(push(first).exitCode, 0);
    expect(push(second).exitCode, isNot(0));
    expect(onBranch(), 'first');
  });

  // CI writes the manifest in one job and pushes it from another, which can be
  // re-run days later. By then a newer release may be on the branch.
  group('a checkout that names the commit it expects', () {
    String head(String dir) => '${script(['head', dir]).stdout}'.trim();

    ProcessResult expecting(String commit) =>
        script(['checkout', remote, '${tmp.path}/later', commit]);

    test('works while the branch is still there', () {
      write(checkout('one'), 'first');
      push('${tmp.path}/one');
      final commit = head(checkout('two'));

      expect(commit, git(['-C', remote, 'rev-parse', 'channels']));
      expect(expecting(commit).exitCode, 0);
    });

    test('fails once the branch has moved', () {
      write(checkout('one'), 'first');
      push('${tmp.path}/one');
      final commit = head(checkout('two'));
      write('${tmp.path}/two', 'second');
      push('${tmp.path}/two');

      final result = expecting(commit);

      expect(result.exitCode, 1);
      expect(result.stderr, contains('has moved'));
    });

    test('works while there is still no branch', () {
      final commit = head(checkout('one'));

      expect(commit, 'none');
      expect(expecting(commit).exitCode, 0);
    });

    test('fails once the branch exists', () {
      final commit = head(checkout('one'));
      write('${tmp.path}/one', 'first');
      push('${tmp.path}/one');

      expect(expecting(commit).exitCode, 1);
    });
  });

  test('head fails in a folder that is not a checkout', () {
    expect(script(['head', tmp.path]).exitCode, isNot(0));
  });

  test('refuses bad arguments', () {
    for (final args in [
      <String>[],
      ['checkout', remote],
      ['checkout', remote, tmp.path, ''],
      ['head'],
      ['push', tmp.path],
      ['delete', remote, tmp.path],
    ]) {
      expect(script(args).exitCode, 64, reason: '$args');
    }
  });
}
