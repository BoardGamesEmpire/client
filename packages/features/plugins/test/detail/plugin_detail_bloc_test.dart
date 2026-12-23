import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart';

void main() {
  late FakePluginRemote remote;
  late FakeCallerAccessRepository access;

  /// The plugin as the server has it, which a test's writes change.
  late InstalledPlugin server;

  setUp(() {
    server = plugin('bgg', enabled: false);
    remote = FakePluginRemote()
      ..onFetchOne = ((_) async => server)
      ..onSetEnabled = (_, {required enabled}) async {
        server = plugin('bgg', enabled: enabled);
      };
    access = FakeCallerAccessRepository(pluginAccess());
  });

  /// Lets every queued event and answer land.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  PluginDetailBloc bloc() {
    final bloc = PluginDetailBloc(remote: remote, slug: 'bgg', access: access);
    addTearDown(bloc.close);
    return bloc;
  }

  Future<PluginDetailBloc> loaded() async {
    final detail = bloc()..add(const PluginDetailLoadRequested());
    await settle();
    remote.calls.clear();
    return detail;
  }

  PluginDetailReady ready(PluginDetailBloc detail) =>
      detail.state as PluginDetailReady;

  Future<void> switchTo(PluginDetailBloc detail, {required bool on}) async {
    detail.add(PluginDetailSwitchRequested(on: on));
    await settle();
  }

  test('reads the plugin, and offers the switch only to a caller who manages '
      'every plugin', () async {
    for (final (manage, offered) in [
      (AccessExtent.all, true),
      (AccessExtent.some, false),
      (AccessExtent.none, false),
    ]) {
      access.current = pluginAccess(manage: manage);
      final detail = await loaded();
      expect(ready(detail).plugin, server, reason: '$manage');
      expect(ready(detail).mayManage, offered, reason: '$manage');
    }
  });

  test('asks access again after a read answered with access unknown', () async {
    access.current = const CallerAccess.unknown();

    await loaded();

    expect(access.refreshCount, 1);
  });

  for (final (name, error) in <(String, PluginRemoteException)>[
    ('404', const PluginNotFoundException('gone', statusCode: 404)),
    ('410', const PluginUninstalledException('gone', statusCode: 410)),
  ]) {
    test('a read answered $name finds it no longer installed', () async {
      remote.onFetchOne = (_) async => throw error;

      final detail = await loaded();

      expect(detail.state, isA<PluginDetailGone>());
    });

    test('a switch answered $name finds it no longer installed, with no read '
        'after', () async {
      final detail = await loaded();
      remote.onSetEnabled = (_, {required enabled}) async => throw error;

      await switchTo(detail, on: true);

      expect(detail.state, isA<PluginDetailGone>());
      expect(remote.calls, ['setEnabled(bgg, true)']);
    });
  }

  test('a refused read is denied, and asks access again', () async {
    remote.onFetchOne = (_) async => throw forbidden();

    final detail = await loaded();

    expect(detail.state, isA<PluginDetailDenied>());
    expect(access.refreshCount, 1);
  });

  test('access rising after a refusal reads again', () async {
    access.current = pluginAccess(read: AccessExtent.none);
    remote.onFetchOne = (_) async => throw forbidden();
    final detail = await loaded();

    remote.onFetchOne = (_) async => server;
    access.current = pluginAccess();
    await settle();

    expect(ready(detail).plugin, server);
  });

  test('a failed read is retried on request', () async {
    remote.onFetchOne = (_) async => throw unreachable();
    final detail = await loaded();
    expect(detail.state, isA<PluginDetailFailed>());

    remote.onFetchOne = (_) async => server;
    detail.add(const PluginDetailLoadRequested());
    await settle();

    expect(ready(detail).plugin, server);
  });

  test('switching on writes, reads again and reports the read', () async {
    final detail = await loaded();

    await switchTo(detail, on: true);

    expect(remote.calls, ['setEnabled(bgg, true)', 'fetchOne(bgg)']);
    expect(ready(detail).plugin.enabled, isTrue);
    expect(ready(detail).outcome, PluginDetailOutcome.switchedOn);
    expect(ready(detail).busy, isFalse);
  });

  test('switching off reports it switched off', () async {
    server = plugin('bgg');
    final detail = await loaded();

    await switchTo(detail, on: false);

    expect(ready(detail).outcome, PluginDetailOutcome.switchedOff);
  });

  test('a switch is busy until the read after it has answered, and sends one '
      'write however often it is pressed', () async {
    final detail = await loaded();
    final write = Completer<void>();
    final read = Completer<InstalledPlugin>();
    remote
      ..onSetEnabled = ((_, {required enabled}) => write.future)
      ..onFetchOne = (_) => read.future;

    await switchTo(detail, on: true);
    expect(ready(detail).busy, isTrue);
    await switchTo(detail, on: true);
    detail.add(const PluginDetailLoadRequested());
    await settle();

    write.complete();
    await settle();
    expect(ready(detail).busy, isTrue);
    read.complete(plugin('bgg'));
    await settle();

    expect(ready(detail).busy, isFalse);
    expect(remote.calls, ['setEnabled(bgg, true)', 'fetchOne(bgg)']);
  });

  test('a read out when the switch goes is dropped', () async {
    final detail = await loaded();
    final stale = Completer<InstalledPlugin>();
    remote.onFetchOne = (_) => stale.future;
    detail.add(const PluginDetailLoadRequested());
    await settle();

    remote.onFetchOne = (_) async => server;
    await switchTo(detail, on: true);
    stale.complete(plugin('bgg', enabled: false));
    await settle();

    expect(ready(detail).plugin.enabled, isTrue);
  });

  test('asking for the state it is in sends nothing', () async {
    final detail = await loaded();

    await switchTo(detail, on: false);

    expect(remote.calls, isEmpty);
  });

  test('a switch the access no longer allows is dropped', () async {
    final detail = await loaded();
    access.current = pluginAccess(manage: AccessExtent.some);

    await switchTo(detail, on: true);

    expect(remote.calls, isEmpty);
    expect(ready(detail).mayManage, isFalse);
  });

  for (final (name, error) in <(String, PluginRemoteException)>[
    ('a lost answer', unreachable()),
    (
      'an answer that says nothing',
      const PluginPermanentException('unreadable'),
    ),
    (
      'a coded refusal',
      const PluginRefusedException(
        PluginRefusal(code: PluginRefusalCode.unknown),
      ),
    ),
  ]) {
    test('$name reads again and reports what the server now says', () async {
      final detail = await loaded();
      remote.onSetEnabled = (_, {required enabled}) async {
        server = plugin('bgg');
        throw error;
      };

      await switchTo(detail, on: true);

      expect(ready(detail).outcome, PluginDetailOutcome.switchedOn);
    });

    test('$name that changed nothing reports it stayed as it was', () async {
      final detail = await loaded();
      remote.onSetEnabled = (_, {required enabled}) async => throw error;

      await switchTo(detail, on: true);

      expect(ready(detail).outcome, PluginDetailOutcome.stayedOff);
      expect(remote.calls, ['setEnabled(bgg, true)', 'fetchOne(bgg)']);
    });
  }

  test('a lost answer to switching off that changed nothing reports it stayed '
      'on', () async {
    server = plugin('bgg');
    final detail = await loaded();
    remote.onSetEnabled = (_, {required enabled}) async => throw unreachable();

    await switchTo(detail, on: false);

    expect(ready(detail).outcome, PluginDetailOutcome.stayedOn);
  });

  test('a refused switch says so, asks access again and reads again', () async {
    final detail = await loaded();
    remote.onSetEnabled = (_, {required enabled}) async => throw forbidden();

    await switchTo(detail, on: true);

    expect(access.refreshCount, 1);
    expect(ready(detail).outcome, PluginDetailOutcome.refused);
    expect(remote.calls, ['setEnabled(bgg, true)', 'fetchOne(bgg)']);
  });

  test('a read that fails after a switch leaves the report for the read that '
      'brings the row back', () async {
    final detail = await loaded();
    remote.onFetchOne = (_) async => throw unreachable();

    await switchTo(detail, on: true);
    expect(detail.state, isA<PluginDetailFailed>());

    remote.onFetchOne = (_) async => server;
    detail.add(const PluginDetailLoadRequested());
    await settle();

    expect(ready(detail).outcome, PluginDetailOutcome.switchedOn);
  });

  for (final (asked, landed, outcome) in [
    (true, true, PluginDetailOutcome.switchedOn),
    (false, false, PluginDetailOutcome.switchedOff),
    (true, false, PluginDetailOutcome.stayedOff),
    (false, true, PluginDetailOutcome.stayedOn),
  ]) {
    test('a later read that disagrees with ${outcome.name} takes the report '
        'down, and one that agrees keeps it', () async {
      server = plugin('bgg', enabled: !asked);
      final detail = await loaded();
      remote.onSetEnabled = (_, {required enabled}) async {
        server = plugin('bgg', enabled: landed);
      };
      await switchTo(detail, on: asked);
      expect(ready(detail).outcome, outcome);

      detail.add(const PluginDetailLoadRequested());
      await settle();
      expect(ready(detail).outcome, outcome);

      server = plugin('bgg', enabled: !landed);
      detail.add(const PluginDetailLoadRequested());
      await settle();

      expect(ready(detail).plugin.enabled, !landed);
      expect(ready(detail).outcome, isNull);
    });
  }

  test('a later read leaves a refusal up', () async {
    final detail = await loaded();
    remote.onSetEnabled = (_, {required enabled}) async => throw forbidden();
    await switchTo(detail, on: true);

    server = plugin('bgg');
    detail.add(const PluginDetailLoadRequested());
    await settle();

    expect(ready(detail).outcome, PluginDetailOutcome.refused);
  });

  test('a repeated answer is a new one, and a dismissed one goes', () async {
    final detail = await loaded();
    remote.onSetEnabled = (_, {required enabled}) async => throw forbidden();

    await switchTo(detail, on: true);
    final first = ready(detail).answers;
    await switchTo(detail, on: true);
    expect(ready(detail).answers, greaterThan(first));

    detail.add(const PluginDetailOutcomeDismissed());
    await settle();
    expect(ready(detail).outcome, isNull);
  });

  test('an answer that lands after the bloc closed changes nothing', () async {
    final detail = await loaded();
    final write = Completer<void>();
    remote.onSetEnabled = (_, {required enabled}) => write.future;
    await switchTo(detail, on: true);
    final last = detail.state;

    final closing = detail.close();
    write.complete();
    await closing;
    await settle();

    expect(detail.state, last);
    expect(remote.calls, ['setEnabled(bgg, true)']);
  });

  group('choosing an execution mode (#1267)', () {
    const separate = PluginExecutionMode.separateProcess;
    const inside = PluginExecutionMode.inProcess;

    /// The plugin with [mode] chosen, as the server would answer it.
    InstalledPlugin chosen(PluginExecutionMode? mode) => plugin(
      'bgg',
      enabled: false,
      overrideMode: mode,
      effectiveMode: mode ?? separate,
    );

    setUp(() {
      server = chosen(null);
      remote.onSetExecutionMode = (_, mode) async => server = chosen(mode);
    });

    Future<void> choose(
      PluginDetailBloc detail,
      PluginExecutionMode? mode,
    ) async {
      detail.add(PluginDetailModeRequested(mode));
      await settle();
    }

    for (final (from, to) in [
      (null, inside),
      (null, separate),
      (inside, null),
    ]) {
      test('from $from to $to writes, reads again and reports the '
          'read', () async {
        server = chosen(from);
        final detail = await loaded();

        await choose(detail, to);

        expect(remote.calls, [
          'setExecutionMode(bgg, ${to?.name})',
          'fetchOne(bgg)',
        ]);
        expect(ready(detail).plugin.overrideMode, to);
        expect(ready(detail).outcome, PluginDetailOutcome.modeChanged);
        expect(ready(detail).busy, isFalse);
      });
    }

    test('the mode already chosen, or one the client does not know, sends '
        'nothing', () async {
      final detail = await loaded();

      await choose(detail, null);
      await choose(detail, PluginExecutionMode.unknown);

      expect(remote.calls, isEmpty);
    });

    test('a choice the access no longer allows is dropped', () async {
      final detail = await loaded();
      access.current = pluginAccess(manage: AccessExtent.some);

      await choose(detail, inside);

      expect(remote.calls, isEmpty);
    });

    test('is told apart from the switch while in flight, and only one of the '
        'two goes at a time', () async {
      final detail = await loaded();
      final write = Completer<void>();
      remote.onSetExecutionMode = (_, _) => write.future;

      await choose(detail, inside);
      expect(ready(detail).writing, PluginDetailWrite.executionMode);
      expect(ready(detail).busy, isTrue);
      await switchTo(detail, on: true);
      await choose(detail, separate);
      write.complete();
      await settle();

      expect(ready(detail).writing, isNull);
      expect(remote.calls, [
        'setExecutionMode(bgg, inProcess)',
        'fetchOne(bgg)',
      ]);
    });

    test('a switch on its way drops a choice', () async {
      final detail = await loaded();
      final write = Completer<void>();
      remote.onSetEnabled = (_, {required enabled}) => write.future;

      await switchTo(detail, on: true);
      expect(ready(detail).writing, PluginDetailWrite.serverSwitch);
      await choose(detail, inside);
      write.complete();
      await settle();

      expect(remote.calls, ['setEnabled(bgg, true)', 'fetchOne(bgg)']);
    });

    test('a kind of plugin that cannot run that way is refused as such, and '
        'read again', () async {
      final detail = await loaded();
      remote.onSetExecutionMode = (_, _) async =>
          throw const PluginRefusedException(
            PluginRefusal(code: PluginRefusalCode.executionModeUnsupported),
          );

      await choose(detail, separate);

      expect(ready(detail).outcome, PluginDetailOutcome.modeUnsupported);
      expect(ready(detail).plugin.overrideMode, isNull);
      expect(remote.calls, [
        'setExecutionMode(bgg, separateProcess)',
        'fetchOne(bgg)',
      ]);
    });

    test('a lost answer reads again and reports what the server now '
        'says', () async {
      final detail = await loaded();
      remote.onSetExecutionMode = (_, mode) async {
        server = chosen(mode);
        throw unreachable();
      };

      await choose(detail, inside);

      expect(ready(detail).outcome, PluginDetailOutcome.modeChanged);
    });

    test('a lost answer that changed nothing is not reported as a '
        'change', () async {
      final detail = await loaded();
      remote.onSetExecutionMode = (_, _) async => throw unreachable();

      await choose(detail, inside);

      expect(ready(detail).outcome, PluginDetailOutcome.modeKept);
      expect(remote.calls, [
        'setExecutionMode(bgg, inProcess)',
        'fetchOne(bgg)',
      ]);
    });

    test('a 403 says it was refused, asks access again and reads', () async {
      final detail = await loaded();
      remote.onSetExecutionMode = (_, _) async => throw forbidden();

      await choose(detail, inside);

      expect(access.refreshCount, 1);
      expect(ready(detail).outcome, PluginDetailOutcome.refused);
      expect(remote.calls, [
        'setExecutionMode(bgg, inProcess)',
        'fetchOne(bgg)',
      ]);
    });

    for (final (name, error) in <(String, PluginRemoteException)>[
      ('404', const PluginNotFoundException('gone', statusCode: 404)),
      ('410', const PluginUninstalledException('gone', statusCode: 410)),
    ]) {
      test('a choice answered $name finds it no longer installed', () async {
        final detail = await loaded();
        remote.onSetExecutionMode = (_, _) async => throw error;

        await choose(detail, inside);

        expect(detail.state, isA<PluginDetailGone>());
        expect(remote.calls, ['setExecutionMode(bgg, inProcess)']);
      });
    }

    for (final (answer, landed, outcome) in [
      ('a change', true, PluginDetailOutcome.modeChanged),
      ('nothing', false, PluginDetailOutcome.modeKept),
    ]) {
      test('a later read with another choice takes down the report of '
          '$answer, and one that agrees keeps it', () async {
        final detail = await loaded();
        if (!landed) {
          remote.onSetExecutionMode = (_, _) async => throw unreachable();
        }
        await choose(detail, inside);

        detail.add(const PluginDetailLoadRequested());
        await settle();
        expect(ready(detail).outcome, outcome);

        server = chosen(landed ? separate : inside);
        detail.add(const PluginDetailLoadRequested());
        await settle();

        expect(ready(detail).outcome, isNull);
      });
    }
  });
}
