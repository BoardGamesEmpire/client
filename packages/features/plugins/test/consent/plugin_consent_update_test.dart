import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart' show forbidden, unreachable;
import '../support/fake_plugin_unit_remote.dart';
import '../support/plugin_consent.dart';
import '../support/plugin_units.dart';

void main() {
  const slug = 'alice.s3-storage';
  const reads = [
    'fetchFeatures($slug)',
    'fetchConsent($slug)',
    'fetchSettings($slug)',
  ];
  const updateRead = 'fetchConsent($slug, staged)';

  late FakePluginUnitRemote remote;
  late ConsentServer server;

  PluginRequestedPermission own(
    String permission, {
    bool required = true,
    PluginConsentDecision decision = PluginConsentDecision.granted,
    RiskLevel risk = RiskLevel.low,
    bool stagedOnly = false,
    bool staleRisk = false,
    bool grantable = true,
  }) => requested(
    permission,
    scope: PluginConsentScope.household,
    required: required,
    decision: decision,
    risk: risk,
    stagedOnly: stagedOnly,
    staleRisk: staleRisk,
    grantable: grantable,
  );

  PluginRequestedPermission added(
    String permission, {
    bool required = true,
    PluginConsentDecision decision = PluginConsentDecision.pending,
  }) => own(
    permission,
    required: required,
    decision: decision,
    stagedOnly: true,
  );

  setUp(() {
    server = ConsentServer([own('low')])
      ..update = [own('low'), added('more'), added('extra', required: false)];
    remote = FakePluginUnitRemote();
    server.attachUnit(remote);
  });

  /// Lets every queued event and answer land.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  PluginConsentBloc bloc({PluginUnit unit = household}) {
    final bloc = PluginConsentBloc(remote: remote, unit: unit, slug: slug);
    addTearDown(bloc.close);
    return bloc;
  }

  Future<PluginConsentBloc> loaded({PluginUnit unit = household}) async {
    final consent = bloc(unit: unit)..add(const PluginConsentLoadRequested());
    await settle();
    remote.calls.clear();
    return consent;
  }

  PluginConsentReady ready(PluginConsentBloc consent) =>
      consent.state as PluginConsentReady;

  PluginStagedUpdateRead update(PluginConsentBloc consent) =>
      ready(consent).update! as PluginStagedUpdateRead;

  /// The pre-consent to everything on screen that can be agreed to.
  PluginConsentPreConsented accept(PluginConsentBloc consent) =>
      PluginConsentPreConsented(
        shown: update(consent).surface,
        answers: [
          for (final permission in update(consent).acceptable)
            PluginConsentAnswer.to(permission, granted: true),
        ],
      );

  PluginRefusedException refused(PluginRefusalCode code) =>
      PluginRefusedException(PluginRefusal(code: code), statusCode: 409);

  group('reading', () {
    for (final unit in [household, user]) {
      test('a switched-on ${unit.runtimeType} reads what a waiting update asks '
          'too', () async {
        final consent = bloc(unit: unit)
          ..add(const PluginConsentLoadRequested());
        await settle();

        expect(remote.calls, [...reads, updateRead]);
        expect(update(consent).surface, server.updateSurface);
        expect(
          [
            for (final permission in update(consent).acceptable)
              permission.slug,
          ],
          ['more'],
        );
        expect(
          [
            for (final permission in update(consent).choosable) permission.slug,
          ],
          ['extra'],
        );
      });
    }

    test('with no update, nothing more is read', () async {
      server.update = null;
      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();

      expect(remote.calls, reads);
      expect(ready(consent).update, isNull);
    });

    test('a switched-off plugin reads no waiting update', () async {
      server.state = PluginUnitState.off;
      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();

      expect(remote.calls, reads);
      expect(ready(consent).update, isNull);
    });

    test("the server's own page reads none", () async {
      final consent = bloc(unit: const PluginServerUnit())
        ..add(const PluginConsentLoadRequested());
      await settle();

      expect(remote.calls, unorderedEquals(reads.take(2)));
      expect(ready(consent).update, isNull);
    });

    test('an update that went away meanwhile is not an error', () async {
      remote.onFetchStaged = () async =>
          throw const PluginNotFoundException('gone', statusCode: 404);
      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();

      expect(ready(consent).update, isNull);
      expect(ready(consent).surface, server.surface);
      // Read once more, and once only, as it may be in by now.
      expect(remote.calls, [...reads, updateRead, ...reads, updateRead]);
    });

    test('one activated between the two reads is read again, and shows the '
        'running version', () async {
      remote.onFetchStaged = () async {
        server.activate();
        throw const PluginNotFoundException('gone', statusCode: 404);
      };
      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();

      expect(remote.calls, [...reads, updateRead, ...reads]);
      expect(ready(consent).surface, server.surface);
      expect(ready(consent).surface.manifestSha256, 'sha-2');
      expect(ready(consent).update, isNull);
    });

    test('the page shows while the update is still being read', () async {
      remote.onFetchStaged = () => Completer<PluginConsentSurface>().future;

      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();

      expect(ready(consent).features, server.unitFeatures);
      expect(ready(consent).update, const PluginStagedUpdateReading('2.0.0'));
      expect(ready(consent).busy, isFalse);
    });

    test('a switch-off is reported while the update is still being '
        'read', () async {
      final never = Completer<PluginConsentSurface>();
      remote.onFetchStaged = () => never.future;
      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();

      consent.add(const PluginConsentSwitchedOff());
      await settle();

      expect(ready(consent).outcome, const PluginConsentSwitched(on: false));
      expect(ready(consent).busy, isFalse);
    });

    test('an answer about the running version is reported while the update is '
        'still being read', () async {
      server
        ..permissions = [own('low'), own('opt', required: false)]
        ..update = [own('low'), own('opt', required: false), added('more')];
      final consent = await loaded();
      // Another took its place, so it is read.
      server.updateSha = 'sha-3';
      remote.onFetchStaged = () => Completer<PluginConsentSurface>().future;

      consent.add(
        PluginConsentToggled(
          shown: ready(consent).surface,
          answer: PluginConsentAnswer.to(
            ready(consent).permissionOf('opt')!,
            granted: false,
          ),
        ),
      );
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentRecorded>());
      expect(ready(consent).busy, isFalse);
      expect(ready(consent).update, const PluginStagedUpdateReading('2.0.0'));
    });

    test('a slow read of the update lands on no newer read', () async {
      final slow = Completer<PluginConsentSurface>();
      remote.onFetchStaged = () => slow.future;
      final consent = bloc()..add(const PluginConsentLoadRequested());
      await settle();
      final older = server.updateSurface;

      server
        ..update = [own('low'), added('newer')]
        ..updateSha = 'sha-3'
        ..attachUnit(remote);
      consent.add(const PluginConsentLoadRequested());
      await settle();
      slow.complete(older);
      await settle();

      expect(update(consent).surface.manifestSha256, 'sha-3');
    });

    test('another read keeps what was read of the update while it reads it '
        'again', () async {
      final consent = await loaded();
      final seen = <PluginStagedUpdate?>[];
      final states = consent.stream.listen(
        (state) => seen.add((state as PluginConsentReady).update),
      );
      addTearDown(states.cancel);
      remote.onFetchStaged = () => Completer<PluginConsentSurface>().future;
      server.features = [featureState('sync')];

      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(seen, [isA<PluginStagedUpdateRead>()]);
    });

    for (final (name, error) in <(String, Exception)>[
      ('no answer', unreachable()),
      (
        'an unreadable manifest',
        const PluginRefusedException(
          PluginRefusal(code: PluginRefusalCode.manifestUnreadable),
          statusCode: 409,
        ),
      ),
    ]) {
      test('a waiting update that fails with $name leaves the rest of the '
          'page', () async {
        remote.onFetchStaged = () async => throw error;
        final consent = bloc()..add(const PluginConsentLoadRequested());
        await settle();

        expect(
          ready(consent).update,
          const PluginStagedUpdateUnread(version: '2.0.0'),
        );
        expect(ready(consent).features, server.unitFeatures);
        expect(remote.calls, [...reads, updateRead]);
      });
    }

    test('a failed one says it is being read again', () async {
      remote.onFetchStaged = () async => throw unreachable();
      final consent = await loaded();
      server.attachUnit(remote);
      final seen = consent.stream.toList();

      consent.add(const PluginConsentLoadRequested());
      await settle();
      await consent.close();

      expect(
        [for (final state in await seen) (state as PluginConsentReady).update],
        [
          const PluginStagedUpdateUnread(version: '2.0.0', retrying: true),
          isA<PluginStagedUpdateRead>(),
        ],
      );
    });

    for (final (name, error, state)
        in <(String, Exception, PluginConsentState)>[
          ('refused', forbidden(), const PluginConsentDenied()),
          (
            'uninstalled',
            const PluginUninstalledException('gone', statusCode: 410),
            const PluginConsentGone(),
          ),
        ]) {
      test('one answered $name is that for the whole page', () async {
        remote.onFetchStaged = () async => throw error;

        final consent = await loaded();

        expect(consent.state, state);
      });
    }
  });

  test('a unit that decides none of it has agreed to nothing', () async {
    server.update = [requested('net:bgg', decidable: false)];
    final consent = bloc()..add(const PluginConsentLoadRequested());
    await settle();

    expect(update(consent).agreed, isFalse);
  });

  test('a report about the running version is not taken down by the read of '
      'the update that follows it', () async {
    server
      ..permissions = [own('low'), own('opt', required: false)]
      ..update = [own('low'), own('opt', required: false), added('more')];
    // It is read after a toggle where the last read of it failed.
    remote.onFetchStaged = () async => throw unreachable();
    final consent = await loaded();
    final slow = Completer<PluginConsentSurface>();
    remote
      ..onToggle = (_) async {
        throw const PluginRefusedException(
          PluginRefusal(code: PluginRefusalCode.consentUngrantable),
          statusCode: 409,
        );
      }
      ..onFetchStaged = () => slow.future;

    consent.add(
      PluginConsentToggled(
        shown: ready(consent).surface,
        answer: PluginConsentAnswer.to(
          ready(consent).permissionOf('opt')!,
          granted: false,
        ),
      ),
    );
    await settle();
    expect(ready(consent).outcome, isA<PluginConsentRefusal>());

    slow.complete(server.updateSurface);
    await settle();

    expect(ready(consent).outcome, isA<PluginConsentRefusal>());
  });

  group('pre-consent', () {
    test("names the staged version's checksum", () async {
      final consent = await loaded();
      final shown = update(consent).surface;

      consent.add(accept(consent));
      await settle();

      expect(remote.answered.single.$1, shown);
      expect(remote.answered.single.$1.manifestSha256, 'sha-2');
      expect(remote.calls, [
        'reviewConsent(more)',
        ...reads,
        updateRead,
      ]);
      expect(
        ready(consent).outcome,
        isA<PluginConsentPreConsentRecorded>(),
      );
      expect(update(consent).acceptable, isEmpty);
      expect(update(consent).agreedRequired, isTrue);
      // The optional one was never sent.
      expect(update(consent).agreed, isFalse);
    });

    test('is reported once the update has been read back, with nothing busy '
        'meanwhile', () async {
      final consent = await loaded();
      final slow = Completer<PluginConsentSurface>();
      remote.onFetchStaged = () => slow.future;
      final press = accept(consent);

      consent.add(press);
      await settle();

      expect(ready(consent).busy, isFalse);
      expect(ready(consent).outcome, isNull);
      expect(ready(consent).update, const PluginStagedUpdateReading('2.0.0'));
      consent.add(press);
      await settle();
      expect(remote.answered, hasLength(1));

      server.attachUnit(remote);
      slow.complete(server.updateSurface);
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
    });

    test('one whose update is activated between the reads that follow it reads '
        'as agreed', () async {
      final consent = await loaded();
      remote.onFetchStaged = () async {
        server.activate();
        throw const PluginNotFoundException('gone', statusCode: 404);
      };

      consent.add(accept(consent));
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
    });

    test('one refused as out of date, with the update activated between the '
        'reads that follow it, is not said to need choosing again', () async {
      final consent = await loaded();
      remote
        ..onReview = (_) async {
          throw const PluginRefusedException(
            PluginRefusal(code: PluginRefusalCode.consentStale),
            statusCode: 409,
          );
        }
        ..onFetchStaged = () async {
          server.activate();
          throw const PluginNotFoundException('gone', statusCode: 404);
        };

      consent.add(accept(consent));
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentUpdateGone>());
    });

    test('one refused in words of its own is reported before the update is '
        'read, which then takes nothing down', () async {
      final consent = await loaded();
      final slow = Completer<PluginConsentSurface>();
      remote
        ..onReview = (_) async {
          throw const PluginRefusedException(
            PluginRefusal(code: PluginRefusalCode.consentUngrantable),
            statusCode: 409,
          );
        }
        ..onFetchStaged = () => slow.future;

      consent.add(accept(consent));
      await settle();
      expect(ready(consent).outcome, isA<PluginConsentRefusal>());

      // What is read of the update says it can be allowed, as it did before.
      slow.complete(server.updateSurface);
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentRefusal>());
    });

    test(
      'one refused as out of date waits for the update to be read',
      () async {
        final consent = await loaded();
        remote
          ..onReview = (_) async {
            throw const PluginRefusedException(
              PluginRefusal(code: PluginRefusalCode.consentStale),
              statusCode: 409,
            );
          }
          ..onFetchStaged = () => Completer<PluginConsentSurface>().future;

        consent.add(accept(consent));
        await settle();

        expect(ready(consent).outcome, isNull);
      },
    );

    test('a read asked for while it is being sent is served by the read that '
        'follows it', () async {
      final consent = await loaded();
      final answer = Completer<void>();
      remote.onReview = (answers) async {
        await answer.future;
        server.record(answers);
      };

      consent.add(accept(consent));
      await settle();
      consent.add(const PluginConsentLoadRequested());
      await settle();
      expect(remote.calls, ['reviewConsent(more)']);
      answer.complete();
      await settle();

      expect(remote.calls, ['reviewConsent(more)', ...reads, updateRead]);
      expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
    });

    test('a read asked for while it is being read back follows it, and still '
        'reports it', () async {
      final consent = await loaded();
      final features = Completer<void>();
      remote.onFetchFeatures = () async {
        await features.future;
        return server.unitFeatures;
      };

      consent.add(accept(consent));
      await settle();
      consent.add(const PluginConsentLoadRequested());
      await settle();
      features.complete();
      await settle();

      expect(remote.calls.where((call) => call == reads.first), hasLength(2));
      expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
      expect(ready(consent).busy, isFalse);
    });

    for (final (name, finish)
        in <(String, void Function(Completer<PluginConsentSurface>))>[
          ('answers', (read) => read.complete(server.updateSurface)),
          ('fails', (read) => read.completeError(unreachable())),
          (
            'finds nothing',
            (read) => read.completeError(
              const PluginNotFoundException('gone', statusCode: 404),
            ),
          ),
        ]) {
      test('a bloc closed while the update is being read does nothing when it '
          '$name', () async {
        final slow = Completer<PluginConsentSurface>();
        remote.onFetchStaged = () => slow.future;
        final consent = bloc()..add(const PluginConsentLoadRequested());
        await settle();
        remote.calls.clear();

        final closed = consent.close();
        finish(slow);
        await closed;
        await settle();

        expect(remote.calls, isEmpty);
      });
    }

    test('a bloc closed while one is out reads nothing more', () async {
      final consent = await loaded();
      final answer = Completer<void>();
      remote.onReview = (_) => answer.future;
      consent.add(accept(consent));
      await settle();

      final closed = consent.close();
      answer.complete();
      await closed;
      await settle();

      expect(remote.calls, ['reviewConsent(more)']);
    });

    test('a second press while one is out sends nothing', () async {
      final consent = await loaded();
      final answer = Completer<void>();
      remote.onReview = (_) => answer.future;

      consent.add(accept(consent));
      await settle();
      expect(ready(consent).writing, const PluginConsentPreConsenting());
      consent.add(accept(consent));
      await settle();

      expect(remote.answered, hasLength(1));
      answer.complete();
      await settle();
    });

    test('a lost answer the server recorded reads back as agreed', () async {
      final consent = await loaded();
      remote.onReview = (answers) async {
        server.record(answers);
        throw unreachable();
      };

      consent.add(accept(consent));
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
      expect(remote.answered, hasLength(1));
    });

    test('a lost answer it did not record says so, and is not sent '
        'again', () async {
      final consent = await loaded();
      remote.onReview = (_) async => throw unreachable();

      consent.add(accept(consent));
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentNotRecorded>());
      expect(remote.answered, hasLength(1));
    });

    test('a stale one says the plugin changed, and shows the update it is '
        'now', () async {
      final consent = await loaded();
      remote.onReview = (_) async {
        server.updateSha = 'sha-3';
        throw refused(PluginRefusalCode.consentStale);
      };

      consent.add(accept(consent));
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentChangedMeanwhile>());
      expect(update(consent).surface.manifestSha256, 'sha-3');
      expect(remote.answered, hasLength(1));
    });

    for (final (name, error) in <(String, Exception)>[
      ('lost', unreachable()),
      ('stale', refused(PluginRefusalCode.consentStale)),
    ]) {
      test('a $name one whose update was rejected meanwhile says the update '
          "isn't waiting", () async {
        final consent = await loaded();
        remote.onReview = (_) async {
          server.update = null;
          throw error;
        };

        consent.add(accept(consent));
        await settle();

        expect(ready(consent).outcome, const PluginConsentUpdateGone());
        expect(ready(consent).update, isNull);
        expect(remote.answered, hasLength(1));
      });

      test('a $name one whose update is the running version by now reads as '
          'agreed', () async {
        final consent = await loaded();
        remote.onReview = (answers) async {
          server
            ..record(answers)
            ..activate();
          throw error;
        };

        consent.add(accept(consent));
        await settle();

        expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
      });
    }

    test('a refusal keeps its words until the read says the update allows '
        'it', () async {
      final consent = await loaded();
      remote.onReview = (_) async {
        server.change('more', (p) => p.copyWith(grantable: false));
        throw refused(PluginRefusalCode.consentUngrantable);
      };

      consent.add(accept(consent));
      await settle();
      expect(ready(consent).outcome, isA<PluginConsentRefusal>());

      // A read of the update, and not of the running version, which never
      // asked for it.
      consent.add(const PluginConsentLoadRequested());
      await settle();
      expect(ready(consent).outcome, isA<PluginConsentRefusal>());

      server.change('more', (p) => p.copyWith(grantable: true));
      consent.add(const PluginConsentLoadRequested());
      await settle();
      expect(ready(consent).outcome, isNull);
    });

    test(
      'an update the server cannot read is refused in those words',
      () async {
        final consent = await loaded();
        const unreadable = PluginRefusedException(
          PluginRefusal(code: PluginRefusalCode.manifestUnreadable),
          statusCode: 409,
        );
        remote.onReview = (_) async {
          remote.onFetchStaged = () async => throw unreadable;
          throw unreadable;
        };

        consent.add(accept(consent));
        await settle();

        expect(
          (ready(consent).outcome! as PluginConsentRefusal).refusal.code,
          PluginRefusalCode.manifestUnreadable,
        );
      },
    );

    test('a report waits for a read of the update that succeeds', () async {
      final consent = await loaded();
      remote.onReview = (answers) async {
        server.record(answers);
        remote.onFetchStaged = () async => throw unreachable();
      };

      consent.add(accept(consent));
      await settle();
      expect(ready(consent).outcome, isNull);
      expect(ready(consent).busy, isFalse);

      server.attachUnit(remote);
      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
    });

    test('one still to be reported gives way to what became of a switch-on '
        'nobody sent', () async {
      server.permissions = [own('low'), own('opt', required: false)];
      final consent = await loaded();
      remote
        ..onReview = ((_) async => throw unreachable())
        ..onFetchStaged = () async => throw unreachable();
      consent.add(accept(consent));
      await settle();
      expect(ready(consent).outcome, isNull);

      server.state = PluginUnitState.off;
      consent.add(const PluginConsentLoadRequested());
      await settle();
      server.state = PluginUnitState.on;
      consent.add(const PluginConsentLoadRequested());
      await settle();
      consent.add(
        const PluginConsentDraftDropped(answers: [], settingsEdited: true),
      );
      await settle();
      const unsaved = PluginConsentSwitchedUnsaved();
      expect(ready(consent).outcome, unsaved);

      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(ready(consent).outcome, unsaved);
    });

    test('a permission agreed to early is asked for again once its risk goes '
        'up', () async {
      final consent = await loaded();
      consent.add(accept(consent));
      await settle();

      server.change(
        'more',
        (p) => p.copyWith(
          riskLevel: RiskLevel.high,
          decision: PluginConsentDecision.pending,
          staleRisk: true,
        ),
      );
      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(
        [for (final permission in update(consent).acceptable) permission.slug],
        ['more'],
      );
      // What was reported stands no more.
      expect(ready(consent).outcome, isNull);
    });

    test('a report is taken down once the update is rejected', () async {
      final consent = await loaded();
      consent.add(accept(consent));
      await settle();

      server.update = null;
      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(ready(consent).outcome, isNull);
    });

    test('a report about the running version is not judged by the '
        'update', () async {
      server
        ..permissions = [own('low'), own('opt', required: false)]
        ..update = [own('low'), own('opt', required: false)];
      final consent = await loaded();
      consent.add(
        PluginConsentToggled(
          shown: ready(consent).surface,
          answer: PluginConsentAnswer.to(
            ready(consent).permissionOf('opt')!,
            granted: false,
          ),
        ),
      );
      await settle();
      expect(ready(consent).outcome, isA<PluginConsentRecorded>());

      server.update = null;
      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(ready(consent).outcome, isA<PluginConsentRecorded>());
    });

    group('for a permission the server decides for the running version, and '
        'has allowed', () {
      setUp(() {
        server
          ..permissions = [
            own('low'),
            requested(
              'more',
              decidable: false,
              decision: PluginConsentDecision.granted,
            ),
          ]
          ..update = [own('low'), added('more')];
      });

      test('one whose update was rejected is not said to be '
          'allowed', () async {
        final consent = await loaded();
        remote.onReview = (_) async {
          server.update = null;
          throw refused(PluginRefusalCode.consentStale);
        };

        consent.add(accept(consent));
        await settle();

        expect(ready(consent).outcome, const PluginConsentUpdateGone());
      });

      test('the report of one goes once the update is rejected', () async {
        final consent = await loaded();
        // The unit's own answer, which the server's for the running version
        // stands apart from.
        remote.onReview = (_) async => server.update = [
          own('low'),
          own('more', stagedOnly: true),
        ];
        consent.add(accept(consent));
        await settle();
        expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());

        server.update = null;
        consent.add(const PluginConsentLoadRequested());
        await settle();

        expect(ready(consent).outcome, isNull);
      });
    });

    group('refused in words of its own, with the update gone before it is '
        'read', () {
      late PluginConsentBloc consent;

      Future<void> refuse(void Function() meanwhile) async {
        consent = await loaded();
        remote
          ..onReview = ((_) async =>
              throw refused(PluginRefusalCode.consentUngrantable))
          ..onFetchStaged = () async {
            meanwhile();
            throw const PluginNotFoundException('gone', statusCode: 404);
          };
        consent.add(accept(consent));
        await settle();
      }

      test("says that the update isn't waiting", () async {
        await refuse(() => server.update = null);

        expect(ready(consent).outcome, const PluginConsentUpdateGone());
        expect(ready(consent).answers, 2);
      });

      test('says so after a read that failed in between, too', () async {
        await refuse(() {
          server.update = null;
          remote.onFetchConsent = () async => throw unreachable();
        });
        expect(consent.state, isA<PluginConsentFailed>());

        server.attachUnit(remote);
        consent.add(const PluginConsentLoadRequested());
        await settle();

        expect(ready(consent).outcome, const PluginConsentUpdateGone());
      });

      test('says that it is allowed where the running version has '
          'it', () async {
        await refuse(() {
          server
            ..change(
              'more',
              (p) => p.copyWith(decision: PluginConsentDecision.granted),
            )
            ..activate();
        });

        expect(ready(consent).outcome, isA<PluginConsentPreConsentRecorded>());
      });

      test('brings nothing back that was dismissed', () async {
        final again = Completer<PluginConsentSurface>();
        await refuse(() => remote.onFetchConsent = () => again.future);
        consent.add(const PluginConsentOutcomeDismissed());
        await settle();

        server.update = null;
        again.complete(server.surface);
        await settle();

        expect(ready(consent).outcome, isNull);
      });
    });

    group('whose plugin is switched off meanwhile', () {
      Future<PluginConsentBloc> sent(
        void Function(List<PluginConsentAnswer> answers) meanwhile, {
        Exception? error,
      }) async {
        final consent = await loaded();
        remote.onReview = (answers) async {
          server.state = PluginUnitState.off;
          meanwhile(answers);
          if (error != null) throw error;
        };
        consent.add(accept(consent));
        await settle();
        return consent;
      }

      for (final (name, error) in <(String, Exception?)>[
        ('confirmed', null),
        ('lost', unreachable()),
      ]) {
        test('a $name one the server recorded reads as agreed', () async {
          final consent = await sent(server.record, error: error);

          expect(
            ready(consent).outcome,
            isA<PluginConsentPreConsentRecorded>(),
          );
          expect(ready(consent).switchedOff, isTrue);
          // There is nothing to agree to while it is off.
          expect(ready(consent).update, isNull);
        });
      }

      test('a lost one the server did not record says so', () async {
        final consent = await sent((_) {}, error: unreachable());

        expect(ready(consent).outcome, isA<PluginConsentNotRecorded>());
      });

      test("one whose update was rejected too says that it isn't "
          'waiting', () async {
        final consent = await sent(
          (_) => server.update = null,
          error: unreachable(),
        );

        expect(ready(consent).outcome, const PluginConsentUpdateGone());
      });

      test('is reported once, and the update read no more', () async {
        final consent = await sent(server.record);
        final reported = ready(consent).answers;
        remote.calls.clear();

        consent.add(const PluginConsentLoadRequested());
        await settle();
        server.state = PluginUnitState.on;
        consent.add(const PluginConsentLoadRequested());
        await settle();

        expect(ready(consent).answers, reported);
        expect(remote.calls, [...reads, ...reads, updateRead]);
      });
    });
  });

  group('an answer about the running version', () {
    setUp(() {
      final waits = own('shared', decision: PluginConsentDecision.pending);
      server
        ..permissions = [own('low'), own('opt', required: false), waits]
        ..state = PluginUnitState.reviewPending
        ..update = [
          own('low'),
          own('opt', required: false),
          waits,
          added('more'),
        ];
    });

    PluginConsentToggled toggle(
      PluginConsentBloc consent, {
      required bool granted,
    }) => PluginConsentToggled(
      shown: ready(consent).surface,
      answer: PluginConsentAnswer.to(
        ready(consent).permissionOf('opt')!,
        granted: granted,
      ),
    );

    test('does not read the same update again', () async {
      final consent = await loaded();

      consent.add(toggle(consent, granted: false));
      await settle();

      expect(remote.calls, ['toggleConsent(opt, false)', ...reads]);
      expect(ready(consent).outcome, isA<PluginConsentRecorded>());
      expect(update(consent).surface, server.updateSurface);
    });

    test('shows in the update, which asks for the same', () async {
      final consent = await loaded();
      expect(
        [for (final permission in update(consent).required) permission.slug],
        ['shared', 'more'],
      );

      consent.add(
        PluginConsentReviewed(
          shown: ready(consent).surface,
          answers: [
            PluginConsentAnswer.to(
              ready(consent).permissionOf('shared')!,
              granted: true,
            ),
          ],
        ),
      );
      await settle();

      expect(remote.calls, isNot(contains(updateRead)));
      expect(
        [for (final permission in update(consent).required) permission.slug],
        ['more'],
      );
      expect(update(consent).surface, server.updateSurface);
    });

    test('reads one that took its place', () async {
      final consent = await loaded();
      server
        ..updateSha = 'sha-3'
        ..update = [own('low'), added('newer')];

      consent.add(toggle(consent, granted: false));
      await settle();

      expect(remote.calls, contains(updateRead));
      expect(update(consent).surface.manifestSha256, 'sha-3');
    });

    test('reads one whose last read it dropped', () async {
      final consent = await loaded();
      remote.onFetchStaged = () => Completer<PluginConsentSurface>().future;
      consent.add(const PluginConsentLoadRequested());
      await settle();
      expect(ready(consent).update, isA<PluginStagedUpdateRead>());
      server
        ..attachUnit(remote)
        ..change('more', (p) => p.copyWith(riskLevel: RiskLevel.high));

      consent.add(toggle(consent, granted: false));
      await settle();

      expect(update(consent).surface, server.updateSurface);
    });

    test('leaves the update to the next read of the page', () async {
      final consent = await loaded();
      consent.add(toggle(consent, granted: false));
      await settle();
      remote.calls.clear();

      consent.add(const PluginConsentLoadRequested());
      await settle();

      expect(remote.calls, [...reads, updateRead]);
    });
  });
}
