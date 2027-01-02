import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart';
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_settings.dart';

const Map<String, Object?> _schema = {
  'type': 'object',
  'properties': {
    'url': {'type': 'string'},
  },
};

PluginRefusedException _refused(
  PluginRefusalCode code, {
  List<PluginSettingsIssue> issues = const [],
}) => PluginRefusedException(
  PluginRefusal(code: code, settingsIssues: issues),
  statusCode: 400,
);

const PluginTransientException _lost = PluginTransientException('lost');

void main() {
  late FakePluginUnitRemote remote;
  late FakePluginRemote plugins;

  /// The settings as the server has them.
  late PluginSettings server;

  setUp(() {
    server = pluginSettings(schema: _schema, config: {'url': 'a'});
    remote = FakePluginUnitRemote()
      ..onFetch = (() async => server)
      ..onSave = (write) async {
        server = server.copyWith(config: write.config ?? server.config);
      };
    plugins = FakePluginRemote()..onFetchOne = ((_) async => plugin('bgg'));
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  PluginSettingsBloc bloc() {
    final bloc = PluginSettingsBloc(
      remote: remote,
      unit: const PluginServerUnit(),
      slug: 'bgg',
      plugins: plugins,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<PluginSettingsBloc> loaded() async {
    final settings = bloc()..add(const PluginSettingsLoadRequested());
    await settle();
    remote.calls.clear();
    return settings;
  }

  PluginSettingsReady ready(PluginSettingsBloc bloc) =>
      bloc.state as PluginSettingsReady;

  Future<void> save(
    PluginSettingsBloc bloc, {
    Map<String, Object?>? config = const {'url': 'b'},
    Map<String, String?> secrets = const {},
  }) async {
    bloc.add(
      PluginSettingsSaveRequested(
        PluginSettingsWrite(config: config, secrets: secrets),
      ),
    );
    await settle();
  }

  test('reads the settings once, on opening', () async {
    final settings = await loaded();

    expect(ready(settings).settings, server);
    expect(ready(settings).outcome, isNull);
  });

  for (final (name, answer, state) in [
    ('none', null, const PluginSettingsNone()),
    (
      'forbidden',
      const PluginForbiddenException('no', statusCode: 403),
      const PluginSettingsDenied(),
    ),
    (
      'gone',
      const PluginNotFoundException('gone', statusCode: 404),
      const PluginSettingsGone(),
    ),
    (
      'uninstalled',
      const PluginUninstalledException('gone', statusCode: 410),
      const PluginSettingsGone(),
    ),
    (
      'unusable',
      _refused(PluginRefusalCode.settingsUnusable),
      const PluginSettingsUnusable(),
    ),
    (
      "the server's alone",
      _refused(PluginRefusalCode.unitScope),
      const PluginSettingsUnusable(PluginRefusalCode.unitScope),
    ),
    (
      'unreadable',
      _refused(PluginRefusalCode.manifestUnreadable),
      const PluginSettingsUnusable(PluginRefusalCode.manifestUnreadable),
    ),
    ('failed', _lost, const PluginSettingsFailed()),
  ]) {
    test('a first read answered $name shows that', () async {
      remote.onFetch = () async => answer == null ? null : throw answer;

      final settings = bloc()..add(const PluginSettingsLoadRequested());
      await settle();

      expect(settings.state, state);
    });
  }

  test('saves, reads back and says so', () async {
    final settings = await loaded();
    final first = ready(settings).reading;

    await save(settings);

    expect(remote.calls, ['saveSettings(bgg)', 'fetchSettings(bgg)']);
    expect(ready(settings).outcome, const PluginSettingsSaved());
    expect(ready(settings).settings.config, {'url': 'b'});
    expect(ready(settings).reading, isNot(first));
    expect(ready(settings).keepsTyping, isFalse);
    expect(ready(settings).saving, isFalse);
  });

  test('knows an empty document that was saved from none', () async {
    server = pluginSettings(schema: _schema);
    final settings = await loaded();
    expect(ready(settings).documentSaved, isFalse);

    // Only a secret: the server has no document yet.
    await save(settings, config: null, secrets: {'token': 'x'});
    expect(ready(settings).documentSaved, isFalse);

    await save(settings, config: {});
    expect(ready(settings).documentSaved, isTrue);

    remote.onSave = (_) async =>
        throw _refused(PluginRefusalCode.pluginChanged);
    await save(settings, config: {});
    expect(ready(settings).documentSaved, isTrue);
  });

  test('a refused save leaves an empty document as none', () async {
    server = pluginSettings(schema: _schema);
    final settings = await loaded();
    remote.onSave = (_) async =>
        throw _refused(PluginRefusalCode.pluginChanged);

    await save(settings, config: {});

    expect(ready(settings).documentSaved, isFalse);
  });

  test('says which processes a saved change waits for', () async {
    plugins.onFetchOne = (_) async => plugin(
      'bgg',
      restartRequired: true,
      roles: [PluginProcessRole.api],
    );
    final settings = await loaded();

    await save(settings);

    expect(
      ready(settings).outcome,
      const PluginSettingsSaved(restartRoles: [PluginProcessRole.api]),
    );
  });

  test('a save is reported even when the plugin or the settings cannot be '
      'read after it', () async {
    final settings = await loaded();
    plugins.onFetchOne = (_) async => throw _lost;
    remote.onFetch = () async => throw _lost;

    await save(settings);

    expect(ready(settings).outcome, const PluginSettingsSaved());
    expect(ready(settings).saving, isFalse);
  });

  test('a save that cannot be read back shows what was sent', () async {
    server = server.copyWith(
      secrets: [
        pluginSecret('new', isSet: false),
        pluginSecret('old'),
        pluginSecret('kept'),
      ],
      outboundHosts: ['a'],
    );
    final settings = await loaded();
    final first = ready(settings);
    remote.onFetch = () async => throw _lost;

    await save(settings, secrets: {'new': 's3cret', 'old': null});

    final shown = ready(settings);
    expect(shown.reading, isNot(first.reading));
    expect(shown.keepsTyping, isFalse);
    expect(shown.documentSaved, isTrue);
    expect(shown.settings.config, {'url': 'b'});
    expect(
      {for (final secret in shown.settings.secrets) secret.name: secret.isSet},
      {'new': true, 'old': false, 'kept': true},
    );
    // Which hosts the new document reaches is the server's to say.
    expect(shown.settings.outboundHosts, isNull);
  });

  test('a save of secrets alone that cannot be read back leaves the document '
      'and its hosts', () async {
    server = server.copyWith(
      secrets: [pluginSecret('new', isSet: false)],
      outboundHosts: ['a'],
    );
    final settings = await loaded();
    remote.onFetch = () async => throw _lost;

    await save(settings, config: null, secrets: {'new': 's3cret'});

    final shown = ready(settings);
    expect(shown.documentSaved, isFalse);
    expect(shown.settings.config, {'url': 'a'});
    expect(shown.settings.outboundHosts, ['a']);
  });

  test('a second try while a read is out reads nothing more', () async {
    remote.onFetch = () async => throw _lost;
    final settings = await loaded();
    final answer = Completer<PluginSettings?>();
    remote.onFetch = () => answer.future;

    settings
      ..add(const PluginSettingsLoadRequested())
      ..add(const PluginSettingsLoadRequested());
    await settle();
    answer.complete(server);
    await settle();

    expect(remote.calls, ['fetchSettings(bgg)']);
    expect(ready(settings).reading, 1);
  });

  test('sends one save at a time', () async {
    final answer = Completer<void>();
    remote.onSave = (_) => answer.future;
    final settings = await loaded();

    await save(settings);
    expect(ready(settings).saving, isTrue);
    await save(settings);

    expect(remote.writes, hasLength(1));
    answer.complete();
    await settle();
  });

  test('a save with nothing to send sends nothing', () async {
    final settings = await loaded();

    await save(settings, config: null);

    expect(remote.calls, isEmpty);
    expect(ready(settings).outcome, const PluginSettingsUnchanged());
  });

  test('a refused save keeps the form and says why', () async {
    final error = _refused(PluginRefusalCode.settingsInvalid);
    remote.onSave = (_) async => throw error;
    final settings = await loaded();
    final first = ready(settings).reading;

    await save(settings);

    expect(ready(settings).outcome, PluginSettingsRefused(error.refusal));
    expect(ready(settings).reading, first);
    expect(remote.calls, ['saveSettings(bgg)']);
  });

  test('a plugin that changed mid-save is read again, keeping what was typed, '
      'and nothing more is sent', () async {
    final error = _refused(PluginRefusalCode.pluginChanged);
    remote.onSave = (_) async => throw error;
    final settings = await loaded();
    final first = ready(settings).reading;

    await save(settings);

    expect(remote.calls, ['saveSettings(bgg)', 'fetchSettings(bgg)']);
    expect(ready(settings).outcome, PluginSettingsRefused(error.refusal));
    expect(ready(settings).reading, isNot(first));
    expect(ready(settings).keepsTyping, isTrue);
  });

  for (final (name, error, state) in <(String, Exception, PluginSettingsState)>[
    (
      'settings gone unusable',
      _refused(PluginRefusalCode.settingsUnusable),
      const PluginSettingsUnusable(),
    ),
    (
      'a plugin gone server-only',
      _refused(PluginRefusalCode.unitScope),
      const PluginSettingsUnusable(PluginRefusalCode.unitScope),
    ),
    (
      'a plugin the server can no longer read',
      _refused(PluginRefusalCode.manifestUnreadable),
      const PluginSettingsUnusable(PluginRefusalCode.manifestUnreadable),
    ),
    (
      'settings gone from the version',
      _refused(PluginRefusalCode.settingsUndeclared),
      const PluginSettingsNone(),
    ),
    (
      'the plugin uninstalled',
      const PluginUninstalledException('gone', statusCode: 410),
      const PluginSettingsGone(),
    ),
  ]) {
    test('a save that meets $name shows that', () async {
      remote.onSave = (_) async => throw error;
      final settings = await loaded();

      await save(settings);

      expect(settings.state, state);
    });
  }

  for (final (name, error, outcome)
      in <(String, Exception, PluginSettingsOutcome)>[
        (
          'for the role',
          const PluginForbiddenException('no', statusCode: 403),
          const PluginSettingsForbidden(),
        ),
        (
          'outright',
          const PluginPermanentException('no', statusCode: 400),
          const PluginSettingsRejected(),
        ),
      ]) {
    test('a save refused $name reports it and reads nothing', () async {
      remote.onSave = (_) async => throw error;
      final settings = await loaded();

      await save(settings);

      expect(ready(settings).outcome, outcome);
      expect(remote.calls, ['saveSettings(bgg)']);
    });
  }

  group('a lost answer to a save is reported from what the server holds', () {
    const sent = <String, Object?>{
      'url': 'b',
      'nested': {
        'list': [
          {'x': 1, 'y': 2},
        ],
        'z': true,
      },
    };

    test('applied, with its keys in another order', () async {
      remote.onSave = (write) async {
        server = server.copyWith(
          config: {
            'nested': {
              'z': true,
              'list': [
                {'y': 2, 'x': 1},
              ],
            },
            'url': 'b',
          },
        );
        throw _lost;
      };
      final settings = await loaded();

      await save(settings, config: sent);

      expect(ready(settings).outcome, const PluginSettingsSaved());
      expect(ready(settings).keepsTyping, isFalse);
    });

    test('not applied', () async {
      remote.onSave = (_) async => throw _lost;
      final settings = await loaded();

      await save(settings, config: sent);

      expect(ready(settings).outcome, const PluginSettingsNotSaved());
      expect(ready(settings).keepsTyping, isTrue);
    });

    test('not applied, by one value deep inside', () async {
      remote.onSave = (write) async {
        server = server.copyWith(
          config: {
            'url': 'b',
            'nested': {
              'list': [
                {'x': 1, 'y': 3},
              ],
              'z': true,
            },
          },
        );
        throw _lost;
      };
      final settings = await loaded();

      await save(settings, config: sent);

      expect(ready(settings).outcome, const PluginSettingsNotSaved());
    });

    for (final (name, config) in [
      ('beside settings that applied', const <String, Object?>{'url': 'b'}),
      ('alone', null),
    ]) {
      test('unconfirmed with a secret sent $name', () async {
        remote.onSave = (write) async {
          server = server.copyWith(config: write.config ?? server.config);
          throw _lost;
        };
        final settings = await loaded();

        await save(settings, config: config, secrets: {'token': 's'});

        expect(ready(settings).outcome, const PluginSettingsUnconfirmed());
        expect(ready(settings).keepsTyping, isTrue);
      });
    }

    test('unconfirmed when the settings cannot be read', () async {
      final settings = await loaded();
      final first = ready(settings).reading;
      remote
        ..onSave = ((_) async => throw _lost)
        ..onFetch = (() async => throw _lost);

      await save(settings);

      expect(ready(settings).outcome, const PluginSettingsUnconfirmed());
      expect(ready(settings).reading, first);
    });
  });

  test('an edit retires the report of the last save', () async {
    final settings = await loaded();
    await save(settings);

    settings.add(const PluginSettingsEdited());
    await settle();

    expect(ready(settings).outcome, isNull);
  });

  test('a read that lands after the page closed changes nothing', () async {
    final answer = Completer<PluginSettings?>();
    remote.onFetch = () => answer.future;
    final settings = PluginSettingsBloc(
      remote: remote,
      unit: const PluginServerUnit(),
      slug: 'bgg',
    )..add(const PluginSettingsLoadRequested());
    await settle();

    final closed = settings.close();
    answer.complete(server);
    await closed;

    expect(settings.state, const PluginSettingsLoading());
  });
}
