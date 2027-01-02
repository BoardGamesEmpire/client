import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart'
    show forbidden, pluginAccess, unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';

void main() {
  late FakePluginUnitRemote remote;
  late ConsentServer server;
  late int changes;
  late FakeCallerAccessRepository access;

  setUp(() {
    server = ConsentServer([
      requested('net:bgg'),
      requested('games:read'),
      requested('games:write', required: false, risk: RiskLevel.high),
    ]);
    remote = FakePluginUnitRemote();
    server.attach(remote);
    changes = 0;
    access = FakeCallerAccessRepository(pluginAccess());
  });

  /// Lets every queued event and answer land.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  PluginConsentBloc bloc() {
    final bloc = PluginConsentBloc(
      remote: remote,
      unit: const PluginServerUnit(),
      slug: 'bgg',
      access: access,
      onChanged: () => changes++,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<PluginConsentBloc> loaded() async {
    final consent = bloc()..add(const PluginConsentLoadRequested());
    await settle();
    remote.calls.clear();
    return consent;
  }

  PluginConsentReady ready(PluginConsentBloc consent) =>
      consent.state as PluginConsentReady;

  /// The review of everything on screen that can be allowed.
  PluginConsentReviewed review(PluginConsentBloc consent) =>
      PluginConsentReviewed(
        shown: ready(consent).surface,
        answers: [
          for (final permission in ready(consent).acceptable)
            PluginConsentAnswer.to(permission, granted: true),
        ],
      );

  PluginConsentToggled toggle(
    PluginConsentBloc consent, {
    bool on = true,
    String slug = 'games:write',
  }) => PluginConsentToggled(
    shown: ready(consent).surface,
    answer: PluginConsentAnswer.to(
      ready(consent).permissionOf(slug)!,
      granted: on,
    ),
  );

  PluginRefusedException refused(PluginRefusalCode code) =>
      PluginRefusedException(PluginRefusal(code: code), statusCode: 409);

  const reads = ['fetchConsent(bgg)', 'fetchFeatures(bgg)'];

  group('reading', () {
    test(
      'shows what the plugin asks for and where its features stand',
      () async {
        server.features = [featureState('sync')];

        final consent = await loaded();

        expect(ready(consent).surface, server.surface);
        expect(ready(consent).features, server.unitFeatures);
        expect(changes, 0);
      },
    );

    test('a failure is retried on request', () async {
      remote.onFetchFeatures = () async => throw unreachable();
      final consent = await loaded();
      expect(consent.state, const PluginConsentFailed());

      server.attach(remote);
      final seen = consent.stream.toList();
      consent.add(const PluginConsentLoadRequested());
      await settle();
      await consent.close();

      expect(await seen, [
        const PluginConsentFailed(retrying: true),
        isA<PluginConsentReady>(),
      ]);
    });

    test('a failure the server words keeps its words', () async {
      remote.onFetchConsent = () async =>
          throw refused(PluginRefusalCode.neverSwitchedOn);

      final consent = await loaded();

      expect(
        (consent.state as PluginConsentFailed).refusal?.code,
        PluginRefusalCode.neverSwitchedOn,
      );
    });

    test('a refused read is denied, and the page is told', () async {
      remote.onFetchConsent = () async => throw forbidden();

      final consent = await loaded();

      expect(consent.state, const PluginConsentDenied());
      expect(changes, 1);
    });

    for (final error in <PluginRemoteException>[
      const PluginNotFoundException('gone', statusCode: 404),
      const PluginUninstalledException('gone', statusCode: 410),
    ]) {
      test('a read answered ${error.statusCode} finds it gone, and the page is '
          'told', () async {
        remote.onFetchConsent = () async => throw error;

        final consent = await loaded();

        expect(consent.state, const PluginConsentGone());
        expect(changes, 1);
      });
    }

    test('an older read that answers late is dropped', () async {
      final consent = await loaded();
      final late = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => late.future;
      consent.add(const PluginConsentLoadRequested());
      await settle();
      final old = server.surface;
      server
        ..sha = 'sha-2'
        ..attach(remote);
      consent.add(const PluginConsentLoadRequested());
      await settle();

      late.complete(old);
      await settle();

      expect(ready(consent).surface.manifestSha256, 'sha-2');
    });
  });

  group('answering', () {
    test(
      'a review allows all at once, reads again and reports the read',
      () async {
        final consent = await loaded();
        final shown = ready(consent).surface;

        consent.add(review(consent));
        await settle();

        expect(remote.calls, ['reviewConsent(net:bgg, games:read)', ...reads]);
        expect(remote.answered.single.$1, shown);
        expect(ready(consent).outstanding, isEmpty);
        expect(ready(consent).busy, isFalse);
        expect(ready(consent).outcome, isA<PluginConsentRecorded>());
        expect(changes, 1);
      },
    );

    test('a toggle allows one, then refuses it', () async {
      final consent = await loaded();

      for (final (on, decision) in [
        (true, PluginConsentDecision.granted),
        (false, PluginConsentDecision.denied),
      ]) {
        consent.add(toggle(consent, on: on));
        await settle();

        expect(ready(consent).permissionOf('games:write')!.decision, decision);
        expect(
          ready(consent).outcome,
          PluginConsentRecorded([
            PluginConsentAnswer(
              slug: 'games:write',
              granted: on,
              shownRisk: RiskLevel.high,
            ),
          ]),
        );
      }
      expect(ready(consent).answers, 2);
    });

    test('the one under way is told until it has been read back', () async {
      final consent = await loaded();
      final read = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => read.future;

      consent.add(toggle(consent));
      await settle();

      const writing = PluginConsentToggling('games:write', granted: true);
      expect(ready(consent).writing, writing);
      // What the server last answered, not what was pressed.
      expect(
        ready(consent).permissionOf('games:write')!.decision,
        PluginConsentDecision.pending,
      );
      expect(changes, 0);

      read.complete(server.surface);
      await settle();
      expect(ready(consent).writing, isNull);
      expect(changes, 1);
    });

    group('confirmed after a read failed under the question', () {
      late PluginConsentReviewed confirmed;

      Future<PluginConsentBloc> failed() async {
        final consent = await loaded();
        confirmed = review(consent);
        remote.onFetchConsent = () async => throw unreachable();
        consent.add(const PluginConsentLoadRequested());
        await settle();
        expect(consent.state, const PluginConsentFailed());
        remote.calls.clear();
        return consent;
      }

      test('goes out on what was shown, and is reported', () async {
        final consent = await failed();
        final sent = Completer<void>();
        server.attach(remote);
        remote.onReview = (answers) async {
          await sent.future;
          server.record(answers);
        };

        consent.add(confirmed);
        await settle();
        expect(
          consent.state,
          const PluginConsentFailed(retrying: true, busy: true),
        );

        sent.complete();
        await settle();
        expect(remote.calls, ['reviewConsent(net:bgg, games:read)', ...reads]);
        expect(remote.answered.single.$1, confirmed.shown);
        expect(
          ready(consent).outcome,
          PluginConsentRecorded(confirmed.answers),
        );
        expect(changes, 1);
      });

      test('is reported by the read that succeeds', () async {
        final consent = await failed();

        consent.add(confirmed);
        await settle();
        expect(consent.state, const PluginConsentFailed());

        server.attach(remote);
        consent.add(const PluginConsentLoadRequested());
        await settle();
        expect(ready(consent).outcome, isA<PluginConsentRecorded>());
      });

      test('is under way until it has been read back', () async {
        final consent = await failed();
        final read = Completer<PluginConsentSurface>();
        remote.onFetchConsent = () => read.future;

        consent.add(confirmed);
        await settle();
        expect(remote.calls, contains('fetchConsent(bgg)'));
        expect(consent.state.busy, isTrue);

        read.complete(server.surface);
        await settle();
        expect(consent.state.busy, isFalse);
      });

      test('is under way where the read was refused, too', () async {
        final consent = await loaded();
        confirmed = review(consent);
        remote.onFetchConsent = () async => throw forbidden();
        consent.add(const PluginConsentLoadRequested());
        await settle();
        expect(consent.state, const PluginConsentDenied());
        final sent = Completer<void>();
        remote.onReview = (_) => sent.future;

        consent.add(confirmed);
        await settle();
        expect(consent.state, const PluginConsentLoading(busy: true));

        sent.complete();
        await settle();
        expect(consent.state.busy, isFalse);
      });
    });

    test('a lost answer is reported from what the server now holds', () async {
      for (final recorded in [true, false]) {
        server.permissions = [requested('games:write', required: false)];
        final consent = await loaded();
        remote.onToggle = (answer) async {
          if (recorded) server.record([answer]);
          throw unreachable();
        };

        consent.add(toggle(consent));
        await settle();

        expect(
          ready(consent).outcome,
          recorded
              ? isA<PluginConsentRecorded>()
              : isA<PluginConsentNotRecorded>(),
          reason: 'recorded: $recorded',
        );
        expect(remote.calls, ['toggleConsent(games:write, true)', ...reads]);
      }
      expect(changes, 2);
    });

    test('a lost answer to a plugin that changed meanwhile asks for a new '
        'choice', () async {
      final consent = await loaded();
      remote.onToggle = (_) async {
        server.sha = 'sha-2';
        throw unreachable();
      };

      consent.add(toggle(consent));
      await settle();

      expect(
        ready(consent).outcome,
        isA<PluginConsentChangedMeanwhile>(),
      );
    });

    test(
      'an answer somebody else has since undone is not called recorded',
      () async {
        final consent = await loaded();
        remote.onToggle = (answer) async => server.record([
          PluginConsentAnswer(
            slug: answer.slug,
            granted: !answer.granted,
            shownRisk: answer.shownRisk,
          ),
        ]);

        consent.add(toggle(consent));
        await settle();

        expect(ready(consent).outcome, isA<PluginConsentNotRecorded>());
      },
    );

    for (final code in [
      PluginRefusalCode.consentStale,
      PluginRefusalCode.consentRequiredSet,
      PluginRefusalCode.consentAnswer,
      PluginRefusalCode.unitOff,
      PluginRefusalCode.consentLocale,
      PluginRefusalCode.pluginChanged,
    ]) {
      test(
        'a stale answer reads again and sends nothing more ($code)',
        () async {
          final consent = await loaded();
          remote.onReview = (_) async {
            server.sha = 'sha-2';
            throw refused(code);
          };

          consent.add(review(consent));
          await settle();

          expect(remote.calls, [
            'reviewConsent(net:bgg, games:read)',
            ...reads,
          ]);
          expect(ready(consent).surface.manifestSha256, 'sha-2');
          expect(
            ready(consent).outcome,
            isA<PluginConsentChangedMeanwhile>(),
          );
          expect(changes, 1);
        },
      );
    }

    test(
      'an answer goes out with what was on screen, not with a newer read',
      () async {
        final consent = await loaded();
        final pressed = review(consent);
        server.sha = 'sha-2';
        consent.add(const PluginConsentLoadRequested());
        await settle();

        consent.add(pressed);
        await settle();

        expect(remote.answered.single.$1.manifestSha256, 'sha-1');
      },
    );

    test('a second press while one is out sends nothing', () async {
      final consent = await loaded();
      final sent = Completer<void>();
      remote.onToggle = (_) => sent.future;

      consent
        ..add(toggle(consent))
        ..add(toggle(consent))
        ..add(review(consent));
      await settle();
      sent.complete();
      await settle();

      expect(remote.calls, ['toggleConsent(games:write, true)', ...reads]);
      expect(changes, 1);
    });

    test('nor does one while it is being read back', () async {
      final consent = await loaded();
      final read = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => read.future;
      consent.add(toggle(consent));
      await settle();

      consent.add(toggle(consent, on: false));
      await settle();
      read.complete(server.surface);
      await settle();

      expect(remote.calls, ['toggleConsent(games:write, true)', ...reads]);
    });

    test('a read that was out when it was given is dropped, and none starts '
        'until it is done', () async {
      final consent = await loaded();
      final early = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => early.future;
      consent.add(const PluginConsentLoadRequested());
      await settle();
      final before = server.surface;
      final sent = Completer<void>();
      server.attach(remote);
      remote
        ..onToggle = ((answer) async {
          await sent.future;
          server.record([answer]);
        })
        ..calls.clear();
      consent.add(toggle(consent));
      await settle();

      early.complete(before);
      consent.add(const PluginConsentLoadRequested());
      await settle();
      expect(ready(consent).busy, isTrue);
      expect(remote.calls, ['toggleConsent(games:write, true)']);

      sent.complete();
      await settle();
      expect(ready(consent).busy, isFalse);
      expect(
        ready(consent).permissionOf('games:write')!.decision,
        PluginConsentDecision.granted,
      );
    });

    test('a read asked for while it is being read back follows it', () async {
      final consent = await loaded();
      final read = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => read.future;
      consent.add(toggle(consent));
      await settle();
      consent.add(const PluginConsentLoadRequested());
      await settle();
      final asOfThen = server.surface;
      server
        ..sha = 'sha-2'
        ..attach(remote);

      read.complete(asOfThen);
      await settle();

      expect(remote.calls, [
        'toggleConsent(games:write, true)',
        ...reads,
        ...reads,
      ]);
      expect(ready(consent).surface.manifestSha256, 'sha-2');
    });

    test('a repeat that changed nothing is not an error', () async {
      final consent = await loaded();
      consent.add(toggle(consent));
      await settle();

      consent.add(toggle(consent));
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentRecorded>());
      expect(ready(consent).answers, 2);
    });

    test(
      'a permission that became ungrantable says so and reads again',
      () async {
        final consent = await loaded();
        remote.onReview = (_) async {
          server.change('net:bgg', (p) => p.copyWith(grantable: false));
          throw refused(PluginRefusalCode.consentUngrantable);
        };

        consent.add(review(consent));
        await settle();

        expect(
          (ready(consent).outcome! as PluginConsentRefusal).refusal.code,
          PluginRefusalCode.consentUngrantable,
        );
        expect(remote.calls.skip(1), reads);
        expect(ready(consent).acceptable.map((p) => p.slug), ['games:read']);
      },
    );

    for (final code in [
      PluginRefusalCode.serverSettingsRequired,
      PluginRefusalCode.consentNoUserScope,
      PluginRefusalCode.unitScope,
      PluginRefusalCode.neverSwitchedOn,
      PluginRefusalCode.unknown,
    ]) {
      test('$code keeps its own words, whatever the read says', () async {
        final consent = await loaded();
        remote.onToggle = (answer) async {
          server.record([answer]);
          throw refused(code);
        };

        consent.add(toggle(consent));
        await settle();

        expect(
          (ready(consent).outcome! as PluginConsentRefusal).refusal.code,
          code,
        );
      });
    }

    test('one the role may not give is said to be that', () async {
      final consent = await loaded();
      remote.onToggle = (_) async => throw forbidden();

      consent.add(toggle(consent));
      await settle();

      expect(ready(consent).outcome, const PluginConsentForbidden());
      expect(remote.calls.skip(1), reads);
      expect(changes, 1);
    });

    for (final error in <PluginRemoteException>[
      const PluginNotFoundException('gone', statusCode: 404),
      const PluginUninstalledException('gone', statusCode: 410),
    ]) {
      test('one answered ${error.statusCode} finds the plugin gone, and reads '
          'nothing', () async {
        final consent = await loaded();
        remote.onToggle = (_) async => throw error;

        consent.add(toggle(consent));
        await settle();

        expect(consent.state, const PluginConsentGone());
        expect(remote.calls, ['toggleConsent(games:write, true)']);
        expect(changes, 1);
      });
    }

    test(
      'a read that fails after one holds the report until one succeeds',
      () async {
        final consent = await loaded();
        remote.onFetchConsent = () async => throw unreachable();
        consent.add(toggle(consent));
        await settle();
        expect(consent.state, const PluginConsentFailed());
        expect(changes, 1);

        server.attach(remote);
        consent.add(const PluginConsentLoadRequested());
        await settle();

        expect(ready(consent).outcome, isA<PluginConsentRecorded>());
        expect(ready(consent).busy, isFalse);
      },
    );

    test('closing while one is out reads nothing and tells nobody', () async {
      final consent = await loaded();
      final sent = Completer<void>();
      remote.onToggle = (_) => sent.future;
      consent.add(toggle(consent));
      await settle();

      await consent.close();
      sent.complete();
      await settle();

      expect(remote.calls, ['toggleConsent(games:write, true)']);
      expect(changes, 0);
    });

    test('so does closing while it is being read back', () async {
      final consent = await loaded();
      final read = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => read.future;
      consent.add(toggle(consent));
      await settle();

      await consent.close();
      read.completeError(unreachable());
      await settle();

      expect(changes, 0);
    });
  });

  group('the report', () {
    test('goes when dismissed', () async {
      final consent = await loaded();
      consent.add(toggle(consent));
      await settle();

      consent.add(const PluginConsentOutcomeDismissed());
      await settle();

      expect(ready(consent).outcome, isNull);
      expect(ready(consent).answers, 1);
    });

    test('stays while the next answer is under way', () async {
      final consent = await loaded();
      consent.add(toggle(consent));
      await settle();
      final reported = ready(consent).outcome;
      final sent = Completer<void>();
      remote.onToggle = (_) => sent.future;

      consent.add(toggle(consent, on: false));
      await settle();
      expect(consent.state.busy, isTrue);
      expect(ready(consent).outcome, reported);

      sent.complete();
      await settle();
      expect(ready(consent).outcome, isNot(reported));
      expect(ready(consent).answers, 2);
    });

    test(
      'stays through a read that agrees, and goes with one that does not',
      () async {
        final consent = await loaded();
        consent.add(toggle(consent));
        await settle();

        consent.add(const PluginConsentLoadRequested());
        await settle();
        expect(ready(consent).outcome, isNotNull);

        server.change(
          'games:write',
          (p) => p.copyWith(decision: PluginConsentDecision.denied),
        );
        consent.add(const PluginConsentLoadRequested());
        await settle();
        expect(ready(consent).outcome, isNull);
      },
    );
  });

  group('a report that a later read or answer makes untrue', () {
    Future<PluginConsentBloc> reporting(
      PluginRemoteException error, {
      void Function()? meanwhile,
    }) async {
      final consent = await loaded();
      remote.onToggle = (_) async {
        meanwhile?.call();
        throw error;
      };
      consent.add(toggle(consent));
      await settle();
      expect(ready(consent).outcome, isNotNull);
      return consent;
    }

    Future<void> readAgain(PluginConsentBloc consent) async {
      consent.add(const PluginConsentLoadRequested());
      await settle();
    }

    test('ungrantable goes once what was allowed can be', () async {
      final consent = await reporting(
        refused(PluginRefusalCode.consentUngrantable),
        meanwhile: () => server
          ..change('games:write', (p) => p.copyWith(grantable: false))
          // One nobody tried to allow says nothing of the report.
          ..change('net:bgg', (p) => p.copyWith(grantable: false)),
      );

      await readAgain(consent);
      expect(ready(consent).outcome, isA<PluginConsentRefusal>());

      server.change('games:write', (p) => p.copyWith(grantable: true));
      await readAgain(consent);
      expect(ready(consent).outcome, isNull);
    });

    test('changed meanwhile goes once the answer stands', () async {
      final consent = await reporting(
        refused(PluginRefusalCode.consentStale),
        meanwhile: () => server.sha = 'sha-2',
      );

      await readAgain(consent);
      expect(ready(consent).outcome, isA<PluginConsentChangedMeanwhile>());

      server.change(
        'games:write',
        (p) => p.copyWith(decision: PluginConsentDecision.granted),
      );
      await readAgain(consent);
      expect(ready(consent).outcome, isNull);
    });

    test('a role that may not answer goes once access says it may, and no '
        'read takes it', () async {
      final consent = await reporting(forbidden());
      expect(access.refreshCount, 1);

      await readAgain(consent);
      expect(ready(consent).outcome, const PluginConsentForbidden());

      access.current = pluginAccess(manage: AccessExtent.none);
      await settle();
      expect(ready(consent).outcome, const PluginConsentForbidden());

      access.current = pluginAccess();
      await settle();
      expect(ready(consent).outcome, isNull);
    });

    test(
      'nor is it said when access has risen by the time it would be',
      () async {
        access.current = pluginAccess(manage: AccessExtent.none);
        final consent = await loaded();
        remote.onToggle = (_) async => throw forbidden();
        final read = Completer<PluginConsentSurface>();
        remote.onFetchConsent = () => read.future;
        consent.add(toggle(consent));
        await settle();

        access.current = pluginAccess();
        read.complete(server.surface);
        await settle();

        expect(ready(consent).outcome, isA<PluginConsentNotRecorded>());
      },
    );
  });

  group('access', () {
    test('a refused read reads again once it allows, and not before', () async {
      access.current = pluginAccess(read: AccessExtent.none);
      remote.onFetchConsent = () async => throw forbidden();
      final consent = await loaded();
      server.attach(remote);

      access.current = pluginAccess(
        read: AccessExtent.none,
        manage: AccessExtent.none,
      );
      await settle();
      expect(remote.calls, isEmpty);

      access.current = pluginAccess();
      await settle();
      expect(consent.state, isA<PluginConsentReady>());
      expect(remote.calls, reads);
    });

    test('a read refused as access rose reads again once', () async {
      access.current = pluginAccess(read: AccessExtent.none);
      final read = Completer<PluginConsentSurface>();
      remote.onFetchConsent = () => read.future;
      final consent = await loaded();

      access.current = pluginAccess();
      await settle();
      remote.onFetchConsent = () async => throw forbidden();
      read.completeError(forbidden());
      await settle();
      await settle();

      expect(consent.state, const PluginConsentDenied());
      expect(remote.calls, reads);
    });

    test('an answer that lands after closing changes nothing', () async {
      final consent = await loaded();
      await consent.close();

      access.current = pluginAccess(manage: AccessExtent.none);
      await settle();

      expect(remote.calls, isEmpty);
    });
  });

  group('what there is to answer', () {
    Future<PluginConsentReady> read(
      List<PluginRequestedPermission> permissions, {
      Map<String, PluginConsentKind> kinds = const {},
    }) async {
      server
        ..permissions = permissions
        ..kinds = kinds;
      return ready(await loaded());
    }

    test('leaves out what this unit or this client cannot answer', () async {
      final state = await read(
        [
          requested('asked'),
          requested('refused', decision: PluginConsentDecision.denied),
          requested(
            'raised',
            staleRisk: true,
          ),
          requested('ungrantable', grantable: false),
          requested(
            'refused-ungrantable',
            decision: PluginConsentDecision.denied,
            grantable: false,
          ),
          requested('elsewhere', decidable: false),
          requested('unknown-kind'),
          requested('unknown-risk', risk: RiskLevel.unknown),
        ],
        kinds: {
          'elsewhere': PluginConsentKind.outstandingElsewhere,
          'unknown-kind': PluginConsentKind.unknown,
        },
      );

      expect(state.outstanding, hasLength(8));
      expect(state.acceptable.map((p) => p.slug), [
        'asked',
        'refused',
        'raised',
      ]);
    });

    test('puts each permission in one place', () async {
      final state = await read([
        requested('allowed', decision: PluginConsentDecision.granted),
        requested('asked'),
        requested('choice', required: false),
        requested(
          'raised',
          required: false,
          staleRisk: true,
        ),
        requested(
          'household',
          decidable: false,
          scope: PluginConsentScope.household,
        ),
        requested(
          'household-choice',
          required: false,
          decidable: false,
          scope: PluginConsentScope.household,
        ),
      ]);

      expect(state.outstanding.map((e) => e.slug), ['asked']);
      expect(state.optional, ['raised', 'choice']);
      expect(state.settled.map((p) => p.slug), [
        'allowed',
        'household',
        'household-choice',
      ]);
    });

    for (final required in [true, false]) {
      test('puts one that became ${required ? 'required' : 'optional'} between '
          'the two reads where the surface has it', () async {
        server.permissions = [requested('p', required: !required)];
        final before = server.unitFeatures;
        server.change('p', (p) => p.copyWith(required: required));
        remote.onFetchFeatures = () async => before;

        final state = ready(await loaded());

        expect(state.outstanding.map((e) => e.slug), [if (required) 'p']);
        expect(state.optional, [if (!required) 'p']);
        expect(state.settled, isEmpty);
      });
    }
  });
}
