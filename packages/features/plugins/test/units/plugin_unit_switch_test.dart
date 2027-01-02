import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart' show forbidden, unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';
import '../support/plugin_settings.dart';
import '../support/plugin_units.dart';

/// [PluginConsentBloc] for a household and for a user: what each of its three
/// reads means for the page, and the switch.
void main() {
  const slug = 'alice.bgg';
  const reads = [
    'fetchFeatures($slug)',
    'fetchConsent($slug)',
    'fetchSettings($slug)',
  ];

  late FakePluginUnitRemote remote;
  late ConsentServer server;

  setUp(() {
    server = ConsentServer([
      requested('a', scope: PluginConsentScope.household),
      requested('b', scope: PluginConsentScope.household, required: false),
    ])..state = PluginUnitState.off;
    remote = FakePluginUnitRemote();
    server.attachUnit(remote);
  });

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<PluginConsentBloc> loaded({PluginUnit unit = household}) async {
    final bloc = PluginConsentBloc(remote: remote, unit: unit, slug: slug)
      ..add(const PluginConsentLoadRequested());
    addTearDown(bloc.close);
    await settle();
    return bloc;
  }

  PluginConsentReady ready(PluginConsentBloc bloc) =>
      bloc.state as PluginConsentReady;

  PluginConsentOutcome? outcome(PluginConsentBloc bloc) =>
      (bloc.state as PluginConsentShown).outcome;

  PluginConsentAnswer answerTo(
    PluginConsentBloc bloc,
    String permission, {
    bool granted = true,
  }) => PluginConsentAnswer.to(
    ready(bloc).permissionOf(permission)!,
    granted: granted,
  );

  PluginConsentSwitchedOn switchOn(
    PluginConsentBloc bloc, {
    PluginSettingsWrite? settings,
  }) => PluginConsentSwitchedOn(
    shown: ready(bloc).surface,
    answers: [answerTo(bloc, 'a')],
    settings: settings,
  );

  PluginRefusedException refused(PluginRefusalCode code) =>
      PluginRefusedException(PluginRefusal(code: code), statusCode: 409);

  /// Sends [event] with an empty record of calls, and lets it settle.
  Future<void> send(PluginConsentBloc bloc, PluginConsentEvent event) async {
    remote.calls.clear();
    bloc.add(event);
    await settle();
  }

  group('reading', () {
    test('reads all three once, for a household and for a user', () async {
      server.settings = pluginSettings();

      for (final unit in [household, user]) {
        remote.calls.clear();

        final bloc = await loaded(unit: unit);

        expect(remote.calls, reads);
        expect(
          ready(bloc).settings,
          PluginUnitSettingsRead(server.settings),
        );
      }
    });

    test("the server's own unit reads no settings", () async {
      final bloc = await loaded(unit: const PluginServerUnit());

      expect(remote.calls, unorderedEquals(reads.take(2)));
      expect(ready(bloc).settings, isNull);
    });

    for (final (error, state) in <(PluginRemoteException, PluginConsentState)>[
      (forbidden(), const PluginConsentDenied()),
      (
        const PluginNotFoundException('gone', statusCode: 404),
        const PluginConsentGone(),
      ),
      (
        const PluginUninstalledException('gone', statusCode: 410),
        const PluginConsentGone(),
      ),
    ]) {
      for (final on in [true, false]) {
        test('${error.statusCode} from any of the three is the page, read '
            'once, with the plugin ${on ? 'on' : 'off'}', () async {
          for (final (fail, read) in <(void Function(), List<String>)>[
            (() => remote.onFetchConsent = () async => throw error, reads),
            // Nothing that is read after it could say more.
            (
              () => remote.onFetchFeatures = () async => throw error,
              ['fetchFeatures($slug)'],
            ),
            (() => remote.onFetch = () async => throw error, reads),
          ]) {
            server
              ..state = on ? PluginUnitState.on : PluginUnitState.off
              ..attachUnit(remote);
            fail();
            remote.calls.clear();

            final bloc = await loaded();

            expect(bloc.state, state);
            expect(remote.calls, read);
          }
        });
      }
    }

    test('a plugin that no longer serves the unit is out of scope, and its '
        'settings play no part', () async {
      remote.onFetchFeatures = () async =>
          throw refused(PluginRefusalCode.unitScope);
      for (final settings in <Future<PluginSettings?> Function()>[
        () async => throw refused(PluginRefusalCode.unitScope),
        () async => throw unreachable(),
        () async => null,
      ]) {
        remote
          ..calls.clear()
          ..onFetch = settings;

        final bloc = await loaded();

        expect(
          bloc.state,
          PluginConsentOutOfScope(surface: server.surface),
        );
        expect(remote.calls, reads);
      }
    });

    for (final (error, state) in <(PluginRemoteException, PluginConsentState)>[
      (forbidden(), const PluginConsentDenied()),
      (
        const PluginNotFoundException('gone', statusCode: 404),
        const PluginConsentGone(),
      ),
      (
        const PluginUninstalledException('gone', statusCode: 410),
        const PluginConsentGone(),
      ),
    ]) {
      // The server lets a member of a household read what the plugin asks for
      // and has, and only its owners and admins its settings.
      test('${error.statusCode} from the settings is the page too where the '
          'others say less than all', () async {
        final unreadable = refused(PluginRefusalCode.manifestUnreadable);
        remote
          ..onFetch = (() async => throw error)
          ..onFetchFeatures = () async =>
              throw refused(PluginRefusalCode.unitScope);
        expect((await loaded()).state, state);

        remote
          ..onFetchFeatures = (() async => throw unreadable)
          ..onFetchConsent = (() async => throw unreadable);
        expect((await loaded()).state, state);

        remote.onFetchConsent = () async => throw unreachable();
        expect((await loaded()).state, state);
      });

      test('${error.statusCode} from the permissions is the page too where '
          'the features could not be worked out', () async {
        remote
          ..onFetchFeatures = (() async =>
              throw refused(PluginRefusalCode.manifestUnreadable))
          ..onFetchConsent = () async => throw error;

        expect((await loaded()).state, state);
      });
    }

    for (final code in [
      PluginRefusalCode.unitScope,
      PluginRefusalCode.settingsUnusable,
    ]) {
      test('settings refused with ${code.name} leave the page', () async {
        remote.onFetch = () async => throw refused(code);

        final bloc = await loaded();

        expect(ready(bloc).settings, PluginUnitSettingsRefused(code));
        expect(ready(bloc).switchOnBlockFor(household), isNotNull);
      });
    }

    test('settings that fail to read fail the page while the plugin is '
        'off', () async {
      remote.onFetch = () async => throw unreachable();

      final bloc = await loaded();

      expect(bloc.state, const PluginConsentFailed());
      expect(remote.calls, reads);
    });

    test('and not while it is on', () async {
      server.state = PluginUnitState.on;
      remote.onFetch = () async => throw unreachable();

      final bloc = await loaded();

      expect(ready(bloc).settings, const PluginUnitSettingsUnread());
      expect(remote.calls, reads);
    });
  });

  group('whether it can be switched on', () {
    Future<PluginSwitchOnBlock?> block({PluginUnit unit = household}) async =>
        ready(await loaded(unit: unit)).switchOnBlockFor(unit);

    test('it can, with the server switch off too', () async {
      server.serverEnabled = false;

      expect(await block(), isNull);
    });

    test('not when a required permission cannot be granted', () async {
      server.permissions = [requested('a', grantable: false)];

      expect(await block(), PluginSwitchOnBlock.permission);
    });

    test('one that only a server admin decides is no matter, as the server '
        'takes the switch-on without it', () async {
      server.permissions = [
        requested('a'),
        requested('b', decidable: false, grantable: false),
      ];

      expect(await block(), isNull);
      expect(await block(unit: user), isNull);
    });

    test('an optional one that cannot be granted is no matter', () async {
      server.permissions = [
        requested('a'),
        requested('b', required: false, grantable: false),
      ];

      expect(await block(), isNull);
    });

    test('not when it cannot run here', () async {
      server.dormancy = PluginDormancy.unavailable;

      expect(await block(), PluginSwitchOnBlock.unavailable);
    });

    test('it can when it only needs settings', () async {
      server.dormancy = PluginDormancy.needsConfiguration;

      expect(await block(), isNull);
    });

    test('not when a required risk is one this app does not know', () async {
      server.permissions = [requested('a', risk: RiskLevel.unknown)];

      expect(await block(), PluginSwitchOnBlock.newerApp);
    });

    test('a user has nothing to switch on where nothing is theirs to decide, '
        'and a household does', () async {
      server.permissions = [requested('a', decidable: false)];

      expect(await block(unit: user), PluginSwitchOnBlock.asksNothing);
      expect(await block(), isNull);
    });
  });

  group('switching on', () {
    test('sends the answers and the settings, and reads all three '
        'back', () async {
      const settings = PluginSettingsWrite(config: {'a': 1});
      final bloc = await loaded();

      await send(bloc, switchOn(bloc, settings: settings));

      expect(remote.calls, ['switchOn($slug)', ...reads]);
      expect(remote.switchedOn, [same(settings)]);
      expect(ready(bloc).switchedOff, isFalse);
      expect(outcome(bloc), const PluginConsentSwitched(on: true));
    });

    test('a household plugin that asks nothing of it goes on with no '
        'answers', () async {
      server.permissions = [];
      final bloc = await loaded();

      await send(
        bloc,
        PluginConsentSwitchedOn(shown: ready(bloc).surface, answers: const []),
      );

      expect(remote.calls, contains('switchOn($slug)'));
      expect(outcome(bloc), const PluginConsentSwitched(on: true));
    });

    test('a second press while it is out sends nothing', () async {
      final bloc = await loaded();
      final answer = Completer<void>();
      remote.onSwitchOn = (_) => answer.future;

      await send(bloc, switchOn(bloc));
      expect(
        ready(bloc).writing,
        const PluginConsentSwitching(on: true),
      );
      bloc.add(switchOn(bloc));
      await settle();

      expect(remote.calls, ['switchOn($slug)']);
      answer.complete();
      await settle();
    });

    test('a lost answer that applied is on', () async {
      final bloc = await loaded();
      remote.onSwitchOn = (answers) async {
        server
          ..record(answers)
          ..state = PluginUnitState.on;
        throw unreachable();
      };

      await send(bloc, switchOn(bloc));

      expect(outcome(bloc), const PluginConsentSwitched(on: true));
      expect(remote.calls, ['switchOn($slug)', ...reads]);
    });

    test('a lost answer that did not says that it is still off', () async {
      final bloc = await loaded();
      remote.onSwitchOn = (_) async => throw unreachable();

      await send(bloc, switchOn(bloc));

      expect(outcome(bloc), const PluginConsentNotSwitched(on: true));
      expect(remote.calls, ['switchOn($slug)', ...reads]);
    });

    test('a stale one asks for a new choice, and is not sent again', () async {
      final bloc = await loaded();
      remote.onSwitchOn = (_) async {
        server.sha = 'sha-2';
        throw refused(PluginRefusalCode.consentStale);
      };

      await send(bloc, switchOn(bloc));

      expect(outcome(bloc), isA<PluginConsentChangedMeanwhile>());
      expect(remote.calls, ['switchOn($slug)', ...reads]);
    });

    group('while somebody else switches it on', () {
      const unsaved = PluginConsentSwitchedUnsaved();
      const unconfirmed = PluginConsentSwitchedUnsaved(unconfirmed: true);
      const issues = [
        PluginSettingsIssue(keyword: 'format', path: '/a', message: 'No.'),
      ];
      const config = PluginSettingsWrite(config: {'a': 1});
      const secret = PluginSettingsWrite(
        config: {'a': 1},
        secrets: {'token': 'hunter2'},
      );

      /// What is reported of a switch-on that [error] ended, with the plugin on
      /// by then, [applied] or not, with the settings [held].
      Future<PluginConsentOutcome?> reportOf(
        PluginRemoteException? error, {
        bool applied = false,
        bool refuseB = false,
        PluginSettingsWrite? settings,
        Map<String, Object?> held = const {},
      }) async {
        server
          ..state = PluginUnitState.off
          ..settings = pluginSettings()
          ..change(
            'b',
            (p) => p.copyWith(decision: PluginConsentDecision.granted),
          );
        final bloc = await loaded();
        remote.onSwitchOn = (answers) async {
          server
            ..record(applied ? answers : [answerTo(bloc, 'a')])
            ..state = PluginUnitState.on
            ..settings = pluginSettings(config: held);
          if (error != null) throw error;
        };
        await send(
          bloc,
          PluginConsentSwitchedOn(
            shown: ready(bloc).surface,
            answers: [
              answerTo(bloc, 'a'),
              answerTo(bloc, 'b', granted: !refuseB),
            ],
            settings: settings,
          ),
        );
        expect(remote.calls, ['switchOn($slug)', ...reads]);
        return outcome(bloc);
      }

      test('a refusal is no refusal where all that was sent stands', () async {
        final stale = refused(PluginRefusalCode.consentStale);

        expect(await reportOf(stale), const PluginConsentSwitched(on: true));
        expect(
          await reportOf(stale, settings: config, held: {'a': 1}),
          const PluginConsentSwitched(on: true),
        );
      });

      test('a refusal over settings says what was wrong with them', () async {
        const error = PluginRefusedException(
          PluginRefusal(
            code: PluginRefusalCode.settingsInvalid,
            settingsIssues: issues,
          ),
          statusCode: 422,
        );

        for (final settings in [config, secret]) {
          expect(
            await reportOf(error, settings: settings),
            const PluginConsentSwitchedUnsaved(issues: issues),
          );
        }
      });

      test('a refusal leaves a permission that was turned off '
          'allowed', () async {
        expect(
          await reportOf(
            refused(PluginRefusalCode.consentStale),
            refuseB: true,
          ),
          unsaved,
        );
      });

      for (final granted in [true, false]) {
        test('a permission the server decides and allows by then is not one '
            'that was ${granted ? 'allowed' : 'refused'} here', () async {
          final bloc = await loaded();
          remote.onSwitchOn = (_) async {
            server
              ..change(
                'a',
                (p) => p.copyWith(
                  decision: PluginConsentDecision.granted,
                ),
              )
              ..change(
                'b',
                (p) => p.copyWith(
                  consentScope: PluginConsentScope.server,
                  decidableByUnit: false,
                  decision: PluginConsentDecision.granted,
                ),
              )
              ..sha = 'sha-3'
              ..state = PluginUnitState.on;
            throw refused(PluginRefusalCode.consentStale);
          };

          await send(
            bloc,
            PluginConsentSwitchedOn(
              shown: ready(bloc).surface,
              answers: [
                answerTo(bloc, 'a'),
                answerTo(bloc, 'b', granted: granted),
              ],
            ),
          );

          expect(outcome(bloc), unsaved);
        });
      }

      test('a lost answer is a success only where all of it '
          'stands', () async {
        final lost = unreachable();

        expect(
          await reportOf(lost, applied: true, refuseB: true),
          const PluginConsentSwitched(on: true),
        );
        expect(
          await reportOf(
            lost,
            applied: true,
            settings: config,
            held: {'a': 1},
          ),
          const PluginConsentSwitched(on: true),
        );
      });

      test('a lost answer is not confirmed by other answers, other settings or '
          'a secret', () async {
        final lost = unreachable();

        expect(await reportOf(lost, refuseB: true), unconfirmed);
        expect(
          await reportOf(lost, settings: config, held: {'a': 2}),
          unconfirmed,
        );
        expect(
          await reportOf(
            lost,
            applied: true,
            settings: secret,
            held: {'a': 1},
          ),
          unconfirmed,
        );
      });

      test('a confirmed one is a success with its settings, and not once '
          'its answers were changed', () async {
        for (final settings in [config, secret]) {
          expect(
            await reportOf(
              null,
              applied: true,
              settings: settings,
              held: {'a': 1},
            ),
            const PluginConsentSwitched(on: true),
          );
        }
        expect(await reportOf(null, refuseB: true), unconfirmed);
      });

      test('nor once its settings were changed', () async {
        for (final settings in [config, secret]) {
          expect(
            await reportOf(
              null,
              applied: true,
              settings: settings,
              held: {'a': 2},
            ),
            unconfirmed,
          );
        }
      });

      test('a confirmed one that sent only a secret, or whose settings '
          'cannot be read back, is a success', () async {
        expect(
          await reportOf(
            null,
            applied: true,
            settings: const PluginSettingsWrite(secrets: {'token': 'hunter2'}),
            held: {'a': 2},
          ),
          const PluginConsentSwitched(on: true),
        );

        server.state = PluginUnitState.off;
        final bloc = await loaded();
        remote.onSwitchOn = (answers) async {
          server
            ..record(answers)
            ..state = PluginUnitState.on;
          remote.onFetch = () async => throw unreachable();
        };
        await send(bloc, switchOn(bloc, settings: config));
        expect(outcome(bloc), const PluginConsentSwitched(on: true));
      });

      for (final late in ['the permissions', 'the settings']) {
        test('$late are read after the switch, so none from before it count '
            'as what was saved', () async {
          // What was sent is what the unit had while it was off.
          server
            ..settings = pluginSettings(config: {'a': 1})
            ..change(
              'a',
              (p) => p.copyWith(decision: PluginConsentDecision.granted),
            );
          final bloc = await loaded();
          final features = Completer<PluginUnitFeatures>();
          remote
            ..onSwitchOn = ((_) async => throw unreachable())
            ..onFetchFeatures = () => features.future;
          await send(
            bloc,
            PluginConsentSwitchedOn(
              shown: ready(bloc).surface,
              answers: [
                answerTo(bloc, 'a'),
                answerTo(bloc, 'b', granted: false),
              ],
              settings: config,
            ),
          );

          // Somebody else switches it on, with something else.
          server.state = PluginUnitState.on;
          if (late == 'the settings') {
            server.settings = pluginSettings(config: {'a': 2});
          } else {
            server.change(
              'b',
              (p) => p.copyWith(decision: PluginConsentDecision.granted),
            );
          }
          features.complete(server.unitFeatures);
          await settle();

          expect(outcome(bloc), unconfirmed);
        });
      }

      test('a lost one the server takes only after the read is not said to be '
          'unsaved', () async {
        final bloc = await loaded();
        final event = switchOn(bloc, settings: secret);
        const dropped = PluginConsentDraftDropped(
          answers: [],
          settingsEdited: true,
        );
        remote.onSwitchOn = (_) async => throw unreachable();
        await send(bloc, event);
        expect(outcome(bloc), const PluginConsentNotSwitched(on: true));

        server
          ..record(event.answers)
          ..state = PluginUnitState.on;
        await send(bloc, const PluginConsentLoadRequested());
        await send(bloc, dropped);
        expect(outcome(bloc), unconfirmed);

        // What is entered after that was never sent.
        await send(bloc, dropped);
        expect(outcome(bloc), unsaved);
      });

      test('the report stays while it is on, and goes once it is '
          'off', () async {
        final bloc = await loaded();
        remote.onSwitchOn = (_) async {
          server.state = PluginUnitState.on;
          throw refused(PluginRefusalCode.consentStale);
        };
        await send(bloc, switchOn(bloc));
        expect(outcome(bloc), unsaved);

        await send(bloc, const PluginConsentLoadRequested());
        expect(outcome(bloc), unsaved);

        server.state = PluginUnitState.off;
        await send(bloc, const PluginConsentLoadRequested());
        expect(outcome(bloc), isNull);
      });

      test('a switch-on of one that is on sends nothing, and says what became '
          'of it', () async {
        final bloc = await loaded();
        final bare = switchOn(bloc);
        final full = switchOn(bloc, settings: config);
        server
          ..record(bare.answers)
          ..state = PluginUnitState.on;
        await send(bloc, const PluginConsentLoadRequested());

        await send(bloc, bare);
        expect(remote.calls, isEmpty);
        expect(outcome(bloc), const PluginConsentSwitched(on: true));
        expect(ready(bloc).answers, 1);

        await send(bloc, full);
        expect(remote.calls, isEmpty);
        expect(outcome(bloc), unsaved);
        expect(ready(bloc).answers, 2);
      });
    });

    for (final (code, cure) in <(PluginRefusalCode, void Function())>[
      (
        PluginRefusalCode.serverSettingsRequired,
        () => server.dormancy = null,
      ),
      (
        PluginRefusalCode.consentUngrantable,
        () => server.change('a', (p) => p.copyWith(grantable: true)),
      ),
      (
        PluginRefusalCode.consentNoUserScope,
        () => server.change('a', (p) => p.copyWith(decidableByUnit: true)),
      ),
      (
        PluginRefusalCode.unitScope,
        () => remote.onFetchFeatures = () async => server.unitFeatures,
      ),
    ]) {
      test('${code.name} is reported until a read says that it was put '
          'right', () async {
        final bloc = await loaded();
        remote.onSwitchOn = (_) async {
          switch (code) {
            case PluginRefusalCode.serverSettingsRequired:
              server.dormancy = PluginDormancy.unavailable;
            case PluginRefusalCode.consentUngrantable:
              server.change('a', (p) => p.copyWith(grantable: false));
            case PluginRefusalCode.consentNoUserScope:
              server.permissions = [
                requested('a', decidable: false),
                requested('b', required: false, decidable: false),
              ];
            case _:
              remote.onFetchFeatures = () async => throw refused(code);
          }
          throw refused(code);
        };

        await send(bloc, switchOn(bloc));
        final report = isA<PluginConsentRefusal>().having(
          (outcome) => outcome.refusal.code,
          'code',
          code,
        );
        expect(outcome(bloc), report);

        await send(bloc, const PluginConsentLoadRequested());
        expect(outcome(bloc), report);

        cure();
        await send(bloc, const PluginConsentLoadRequested());
        expect(outcome(bloc), isNull);
      });
    }

    test('a refusal goes once the plugin is on all the same', () async {
      final bloc = await loaded();
      remote.onSwitchOn = (_) async =>
          throw refused(PluginRefusalCode.unitSettingsRequired);
      await send(bloc, switchOn(bloc));
      expect(outcome(bloc), isA<PluginConsentRefusal>());

      server.state = PluginUnitState.on;
      await send(bloc, const PluginConsentLoadRequested());

      expect(outcome(bloc), isNull);
    });

    test('the report goes once the plugin is off again', () async {
      final bloc = await loaded();
      await send(bloc, switchOn(bloc));

      server.state = PluginUnitState.off;
      await send(bloc, const PluginConsentLoadRequested());

      expect(outcome(bloc), isNull);
    });

    for (final (error, state) in <(PluginRemoteException, PluginConsentState)>[
      (
        const PluginNotFoundException('gone', statusCode: 404),
        const PluginConsentGone(),
      ),
      (
        const PluginUninstalledException('gone', statusCode: 410),
        const PluginConsentGone(),
      ),
    ]) {
      test('${error.statusCode} is the last word, and nothing is '
          'read', () async {
        final bloc = await loaded();
        remote.onSwitchOn = (_) async => throw error;

        await send(bloc, switchOn(bloc));

        expect(bloc.state, state);
        expect(remote.calls, ['switchOn($slug)']);
      });
    }

    test('a 403 is read back once, and ends where the read says', () async {
      final bloc = await loaded();
      remote
        ..onSwitchOn = ((_) async => throw forbidden())
        ..onFetch = (() async => throw forbidden());

      await send(bloc, switchOn(bloc));

      expect(bloc.state, const PluginConsentDenied());
      expect(remote.calls, ['switchOn($slug)', ...reads]);
    });

    test('a report waits for the read that succeeds', () async {
      final bloc = await loaded();
      remote
        ..onFetch = (() async => throw unreachable())
        ..onSwitchOn = ((_) async =>
            throw refused(PluginRefusalCode.unitSettingsRequired));

      await send(bloc, switchOn(bloc));
      expect(bloc.state, const PluginConsentFailed());

      remote.onFetch = () async => null;
      await send(bloc, const PluginConsentLoadRequested());

      expect(outcome(bloc), isA<PluginConsentRefusal>());
    });
  });

  group('switching off', () {
    setUp(() => server.state = PluginUnitState.on);

    test('sends it, and reads all three back', () async {
      final bloc = await loaded();

      await send(bloc, const PluginConsentSwitchedOff());

      expect(remote.calls, ['switchOff($slug)', ...reads]);
      expect(ready(bloc).switchedOff, isTrue);
      expect(outcome(bloc), const PluginConsentSwitched(on: false));
    });

    test('a lost answer that did not apply says that it is still '
        'on', () async {
      final bloc = await loaded();
      remote.onSwitchOff = () async => throw unreachable();

      await send(bloc, const PluginConsentSwitchedOff());

      expect(outcome(bloc), const PluginConsentNotSwitched(on: false));
    });

    test('one that was never on counts as off', () async {
      final bloc = await loaded();
      remote.onSwitchOff = () async {
        server.state = PluginUnitState.off;
        throw refused(PluginRefusalCode.neverSwitchedOn);
      };

      await send(bloc, const PluginConsentSwitchedOff());

      expect(outcome(bloc), const PluginConsentSwitched(on: false));
    });

    group('for a plugin the server cannot read', () {
      void unreadable() {
        final error = refused(PluginRefusalCode.manifestUnreadable);
        remote
          ..onFetchConsent = (() async => throw error)
          ..onFetchFeatures = (() async => throw error)
          ..onFetch = (() async => throw error);
      }

      setUp(unreadable);

      test('it can be switched off, for a household and for a user', () async {
        for (final unit in [household, user]) {
          final bloc = await loaded(unit: unit);
          expect(bloc.state, const PluginConsentUnreadable(slug: slug));

          await send(bloc, const PluginConsentSwitchedOff());

          expect(remote.calls, ['switchOff($slug)', ...reads]);
          expect(
            bloc.state,
            const PluginConsentUnreadable(
              slug: slug,
              switchedOff: true,
              outcome: PluginConsentSwitched(on: false),
              answers: 1,
            ),
          );
        }
      });

      test('a lost answer is not known to have applied', () async {
        final bloc = await loaded();
        remote.onSwitchOff = () async => throw unreachable();

        await send(bloc, const PluginConsentSwitchedOff());

        expect(
          bloc.state,
          const PluginConsentUnreadable(
            slug: slug,
            outcome: PluginConsentSwitchOffUnconfirmed(),
            answers: 1,
          ),
        );
      });

      test('it is read as ever once it was put right', () async {
        final bloc = await loaded();
        server.attachUnit(remote);

        await send(bloc, const PluginConsentLoadRequested());

        expect(ready(bloc).switchedOff, isFalse);
      });

      test('what an answer came to waits for a read that can say', () async {
        server.attachUnit(remote);
        final bloc = await loaded();
        final toggled = answerTo(bloc, 'b');
        remote.onToggle = (answer) async {
          server.record([answer]);
          unreadable();
        };
        await send(
          bloc,
          PluginConsentToggled(shown: ready(bloc).surface, answer: toggled),
        );
        expect(bloc.state, const PluginConsentUnreadable(slug: slug));

        server.attachUnit(remote);
        await send(bloc, const PluginConsentLoadRequested());

        expect(outcome(bloc), PluginConsentRecorded([toggled]));
      });

      test('an answer it refused for that is judged by the read, once one can '
          'say', () async {
        for (final unit in [const PluginServerUnit(), household]) {
          server.attachUnit(remote);
          final bloc = await loaded(unit: unit);
          final toggled = answerTo(bloc, 'b');
          remote.onToggle = (_) async {
            remote.onFetchConsent = () async => throw unreachable();
            throw refused(PluginRefusalCode.manifestUnreadable);
          };
          await send(
            bloc,
            PluginConsentToggled(shown: ready(bloc).surface, answer: toggled),
          );
          expect(bloc.state, isA<PluginConsentFailed>());

          server.attachUnit(remote);
          await send(bloc, const PluginConsentLoadRequested());

          expect(outcome(bloc), PluginConsentNotRecorded([toggled]));
        }
      });

      test('any other failure, and the same one at the server, is '
          'a failure', () async {
        final bloc = await loaded(unit: const PluginServerUnit());
        expect(
          bloc.state,
          const PluginConsentFailed(
            refusal: PluginRefusal(code: PluginRefusalCode.manifestUnreadable),
          ),
        );

        remote.onFetchConsent = () async =>
            throw const PluginTransientException(
              'Plugin consent read returned 500',
              statusCode: 500,
            );
        expect((await loaded()).state, const PluginConsentFailed());
      });
    });

    group('for a plugin out of scope', () {
      setUp(
        () =>
            remote.onFetchFeatures = () async =>
                throw refused(PluginRefusalCode.unitScope),
      );

      test('the answer alone says that it is off, and keeps saying '
          'so', () async {
        final bloc = await loaded();

        await send(bloc, const PluginConsentSwitchedOff());

        expect(
          (bloc.state as PluginConsentOutOfScope).switchedOff,
          isTrue,
        );
        expect(outcome(bloc), const PluginConsentSwitched(on: false));

        await send(bloc, const PluginConsentLoadRequested());
        expect(
          (bloc.state as PluginConsentOutOfScope).switchedOff,
          isTrue,
        );
        expect(outcome(bloc), const PluginConsentSwitched(on: false));

        await send(bloc, const PluginConsentSwitchedOff());
        expect(remote.calls, isEmpty);
      });

      test('a lost answer is not known to have applied', () async {
        final bloc = await loaded();
        remote.onSwitchOff = () async => throw unreachable();

        await send(bloc, const PluginConsentSwitchedOff());

        expect(
          (bloc.state as PluginConsentOutOfScope).switchedOff,
          isFalse,
        );
        expect(outcome(bloc), const PluginConsentSwitchOffUnconfirmed());
      });

      test('back in scope, the reads say again where it stands', () async {
        final bloc = await loaded();
        await send(bloc, const PluginConsentSwitchedOff());

        remote.onFetchFeatures = () async => server.unitFeatures;
        server.state = PluginUnitState.on;
        await send(bloc, const PluginConsentLoadRequested());

        expect(ready(bloc).switchedOff, isFalse);
        expect(outcome(bloc), isNull);
      });
    });
  });

  group('declining', () {
    setUp(() {
      server
        ..state = PluginUnitState.reviewPending
        ..declinable(remote);
    });

    PluginConsentDeclined decline(PluginConsentBloc bloc) =>
        PluginConsentDeclined(
          shown: ready(bloc).surface,
          answers: [answerTo(bloc, 'a', granted: false)],
        );

    test('refuses in a review, which switches the plugin off', () async {
      final bloc = await loaded();

      await send(bloc, decline(bloc));

      expect(remote.calls, ['reviewConsent(a)', ...reads]);
      expect(remote.answered.single.$2.single.granted, isFalse);
      expect(outcome(bloc), const PluginConsentSwitched(on: false));
    });

    test('one the server did not take leaves it on, and says so', () async {
      final bloc = await loaded();
      remote.onReview = (_) async => throw unreachable();

      await send(bloc, decline(bloc));

      expect(outcome(bloc), const PluginConsentNotSwitched(on: false));
    });

    test('with nothing to refuse, nothing is sent', () async {
      final bloc = await loaded();

      await send(
        bloc,
        PluginConsentDeclined(shown: ready(bloc).surface, answers: const []),
      );

      expect(remote.calls, isEmpty);
    });
  });
}
