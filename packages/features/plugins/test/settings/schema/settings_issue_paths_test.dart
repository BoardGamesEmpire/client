import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:plugins/src/settings/schema/settings_form_plan.dart';
import 'package:plugins/src/settings/schema/settings_issue_paths.dart';

final String _long = 'n' * 70;

SettingsFormPlan _plan([Map<String, Object?>? schema]) => planSettingsForm(
  PluginSettings(
    schema:
        schema ??
        {
          'type': 'object',
          'properties': {
            'a/b': {'type': 'string'},
            'rules': {'type': 'array'},
            'kind': {'const': 1},
            _long: {'type': 'string'},
            'g': {
              'type': 'object',
              'properties': {
                'c': {'type': 'string'},
                'fixed': {'const': 1},
              },
            },
          },
        },
    config: const {},
    secrets: const [],
  ),
);

({Map<String, List<String>> byField, List<String> unplaced}) _place(
  List<String> paths, {
  SettingsFormPlan? plan,
  List<String> secrets = const ['token'],
}) => placeSettingsIssues(plan ?? _plan(), secrets, [
  for (final path in paths)
    PluginSettingsIssue(keyword: 'type', path: path, message: path),
]);

void main() {
  test('an issue deep inside a JSON setting lands on that setting', () {
    expect(_place(['/rules/0/when']).byField.keys, ['/rules']);
  });

  test('a slash in a setting name is escaped in its path', () {
    expect(_place(['/a~1b']).byField.keys, ['/a~1b']);
  });

  test('the longest field drawn at the path or above it takes the issue', () {
    expect(
      _place(['/g/c', '/g/c/0', '/g/other', '/g/fixed', '/g']).byField,
      {
        '/g/c': ['/g/c', '/g/c/0'],
        '/g': ['/g/other', '/g/fixed', '/g'],
      },
    );
  });

  test('a secret is matched by its name, or by a name that was cut', () {
    final placed = _place(
      ['secrets.token', 'secrets.a.b', 'secrets.long…', 'secrets.gone'],
      secrets: ['token', 'a.b', 'longer-name'],
    );

    expect(placed.byField.keys, [
      'secrets.token',
      'secrets.a.b',
      'secrets.longer-name',
    ]);
    expect(placed.unplaced, ['secrets.gone']);
  });

  test('a cut name that two secrets start with is not guessed at', () {
    final placed = _place(['secrets.to…'], secrets: ['token', 'tomato']);

    expect(placed.byField, isEmpty);
    expect(placed.unplaced, ['secrets.to…']);
  });

  test('a setting whose name was cut is matched by its start', () {
    expect(_place(['/${'n' * 64}…']).byField.keys, ['/$_long']);
  });

  test('a cut name is not matched to what is inside a setting', () {
    final long = 'n' * 70;
    final plan = _plan({
      'type': 'object',
      'properties': {
        long: {
          'type': 'object',
          'properties': {
            'c': {'type': 'string'},
          },
        },
      },
    });

    expect(_place(['/${'n' * 64}…'], plan: plan).byField.keys, ['/$long']);
  });

  test('everything else is unplaced, what stands for more among them', () {
    final placed = placeSettingsIssues(_plan(), const [], const [
      PluginSettingsIssue(keyword: 'minProperties', path: '', message: 'all'),
      PluginSettingsIssue(keyword: 'required', path: '/x', message: 'gone'),
      PluginSettingsIssue(keyword: 'type', path: '/kind', message: 'const'),
      PluginSettingsIssue(keyword: 'type', path: 'odd', message: 'odd'),
      PluginSettingsIssue(keyword: 'more-issues', path: '', message: 'more'),
    ]);

    expect(placed.byField, isEmpty);
    expect(placed.unplaced, ['all', 'gone', 'const', 'odd', 'more']);
  });

  test('the one box takes every issue but the one that stands for more', () {
    final placed = placeSettingsIssues(
      _plan({'type': 'array'}),
      const ['token'],
      const [
        PluginSettingsIssue(keyword: 'type', path: '', message: 'all'),
        PluginSettingsIssue(keyword: 'type', path: '/a/b', message: 'deep'),
        PluginSettingsIssue(
          keyword: 'secret-type',
          path: 'secrets.token',
          message: 'token',
        ),
        PluginSettingsIssue(keyword: 'more-issues', path: '', message: 'more'),
      ],
    );

    expect(placed.byField, {
      '': ['all', 'deep'],
      'secrets.token': ['token'],
    });
    expect(placed.unplaced, ['more']);
  });

  test('never throws, whatever the path', () {
    for (final path in [
      '',
      '/',
      '//',
      '…',
      '/…',
      'secrets.',
      'secrets.…',
      '~',
      '/g/',
      '/~1~0…',
    ]) {
      expect(() => _place([path]), returnsNormally, reason: path);
      expect(
        () => _place([path], secrets: const []),
        returnsNormally,
        reason: path,
      );
    }
  });
}
