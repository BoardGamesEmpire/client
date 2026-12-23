import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_artifacts.dart';
import '../support/fake_plugin_remote.dart' show plugin;

PluginPermissionRequest permission(
  String slug, {
  RiskLevel risk = RiskLevel.low,
  PluginConsentScope scope = PluginConsentScope.server,
  bool required = true,
}) => PluginPermissionRequest(
  slug: slug,
  required: required,
  consentScope: scope,
  riskLevel: risk,
  reason: 'Because of $slug',
);

/// The refusals that a read of the review and a new check answer with, other
/// than the one about the caller.
const List<PluginRefusalCode> _refusesTheRead = [
  PluginRefusalCode.manifestInvalid,
  PluginRefusalCode.unknownCorePermission,
  PluginRefusalCode.forbiddenPermission,
  PluginRefusalCode.analysisUnavailable,
];

void main() {
  late FakePluginArtifactRemote remote;
  late PluginReviewBloc bloc;

  PluginReviewBloc make([String sha256 = sha]) {
    final made = PluginReviewBloc(remote: remote, sha256: sha256);
    addTearDown(made.close);
    return made;
  }

  setUp(() {
    remote = FakePluginArtifactRemote()..onFetch = (_) async => review();
    bloc = make();
  });

  Future<void> send(PluginReviewEvent event) async {
    bloc.add(event);
    await pumpEventQueue();
  }

  Future<void> load() => send(const PluginReviewLoadRequested());
  Future<void> install() => send(const PluginReviewInstallRequested());

  PluginReviewReady ready() => bloc.state as PluginReviewReady;

  group('the read', () {
    test('is by the checksum, in lower case', () async {
      bloc = make(sha.toUpperCase());

      await load();

      expect(remote.calls, ['fetch($sha)']);
      expect(bloc.state, PluginReviewReady(review()));
    });

    for (final (name, error, state) in <(String, Exception, Object)>[
      (
        'gone',
        refused(PluginRefusalCode.artifactNotFound),
        const PluginReviewGone(),
      ),
      (
        'denied',
        const PluginForbiddenException('no', statusCode: 403),
        const PluginReviewDenied(),
      ),
      (
        'denied by a coded refusal',
        refused(PluginRefusalCode.installAuthority),
        const PluginReviewDenied(),
      ),
      (
        'failed',
        const PluginTransientException('lost'),
        const PluginReviewFailed(),
      ),
    ]) {
      test('can end $name', () async {
        remote.onFetch = (_) async => throw error;

        await load();

        expect(bloc.state, state);
      });
    }

    for (final code in _refusesTheRead) {
      test('refused with ${code.name} keeps why, and can be tried '
          'again', () async {
        remote.onFetch = (_) async => throw refused(code);

        await load();
        expect(
          bloc.state,
          isA<PluginReviewFailed>().having(
            (s) => s.refusal?.code,
            'refusal',
            code,
          ),
        );

        remote.onFetch = (_) async => review();
        await load();
        expect(bloc.state, PluginReviewReady(review()));
      });
    }

    test('asked for twice goes once, so a late failure takes nothing '
        'away', () async {
      final reads = [
        Completer<PluginArtifactReview>(),
        Completer<PluginArtifactReview>(),
      ];
      final waiting = [...reads];
      remote.onFetch = (_) => waiting.removeAt(0).future;
      bloc
        ..add(const PluginReviewLoadRequested())
        ..add(const PluginReviewLoadRequested());
      await pumpEventQueue();

      reads.first.complete(review());
      await pumpEventQueue();
      reads.last.completeError(const PluginTransientException('lost'));
      reads.last.future.ignore();
      await pumpEventQueue();

      expect(bloc.state, PluginReviewReady(review()));
      expect(remote.calls, hasLength(1));
    });

    test('asks nothing for an address that holds no checksum', () async {
      bloc = make('../../plugins');

      await load();

      expect(bloc.state, const PluginReviewGone());
      expect(remote.calls, isEmpty);
    });
  });

  group('a review on screen, read again', () {
    final blocked = review(dataGatewayNameConflict: 'BGG');

    test('stays, held, until the new one is in', () async {
      remote.onFetch = (_) async => blocked;
      await load();
      final answer = Completer<PluginArtifactReview>();
      remote.onFetch = (_) => answer.future;

      await load();
      expect(
        bloc.state,
        PluginReviewReady(blocked, activity: PluginReviewActivity.reading),
      );
      await send(const PluginReviewCheckRequested());
      await load();
      expect(remote.calls, ['fetch($sha)', 'fetch($sha)']);

      answer.complete(review());
      await pumpEventQueue();
      expect(bloc.state, PluginReviewReady(review()));
    });

    for (final (name, change) in <(String, PluginArtifactReview)>[
      ('what stopped the install', blocked),
      (
        'that it is installed',
        review(
          installState: PluginInstallState.installed,
          installedVersion: '1.1.0',
        ),
      ),
      (
        'how long it is kept',
        review().copyWith(expiresAt: DateTime.utc(2027)),
      ),
      (
        'when the advisory check ran',
        review(
          advisoryCheck: advisories().copyWith(checkedAt: DateTime.utc(2027)),
        ),
      ),
    ]) {
      test('says nothing of a change to $name', () async {
        await load();
        remote.onFetch = (_) async => change;

        await load();

        expect(bloc.state, PluginReviewReady(change));
      });
    }

    test('says that something changed when it asks for something '
        'else', () async {
      remote.onFetch = (_) async => blocked;
      await load();
      final raised = review(
        permissions: [permission('a:b', risk: RiskLevel.high)],
      );
      remote.onFetch = (_) async => raised;

      await load();

      expect(ready().review, raised);
      expect(ready().outcome, isA<PluginReviewChanged>());

      // Nobody has acted on that yet, so reading it once more says it again.
      await load();
      expect(ready().outcome, isA<PluginReviewChanged>());
    });

    test('keeps the review when the read fails, and says so', () async {
      await load();
      remote.onFetch = (_) async =>
          throw const PluginTransientException('lost');

      await load();

      expect(ready().review, review());
      expect(ready().held, isFalse);
      expect(ready().outcome, isA<PluginReviewReadFailed>());
    });

    test('goes when the server no longer holds it', () async {
      await load();
      remote.onFetch = (_) async =>
          throw refused(PluginRefusalCode.artifactNotFound);

      await load();

      expect(bloc.state, const PluginReviewGone());
    });

    test('is left alone while an install is out, and after it', () async {
      final answer = Completer<InstalledPlugin>();
      remote.onInstall = (_) => answer.future;
      await load();
      await install();

      await load();
      answer.complete(plugin('bgg'));
      await pumpEventQueue();
      await load();

      expect(remote.calls, ['fetch($sha)', 'install($sha)']);
      expect(ready().activity, PluginReviewActivity.installed);
    });
  });

  group('the install', () {
    test('sends what was shown and what was confirmed, exactly', () async {
      final shown = review(
        locale: 'de',
        permissions: [
          permission('server:manage', risk: RiskLevel.critical),
          permission('game:read', required: false),
          permission(
            'event:read',
            risk: RiskLevel.high,
            scope: PluginConsentScope.household,
          ),
          permission('user:read', scope: PluginConsentScope.user),
        ],
        criticalSlugsToReenter: ['server:manage'],
        forbiddenImportsToAccept: ['node:net'],
        advisoryCheck: advisories(
          outcome: PluginAdvisoryOutcome.failed,
          skipConfirmationRequired: true,
          packagesToReenter: ['lodash'],
        ),
      );
      remote
        ..onFetch = ((_) async => shown)
        ..onInstall = (_) async => plugin('bgg', enabled: false);
      await load();

      await install();

      final request = remote.installs.single;
      expect(request.sha256, sha);
      expect(request.locale, 'de');
      expect(
        [for (final r in request.shownRisks) (r.permissionSlug, r.riskLevel)],
        [
          ('server:manage', RiskLevel.critical),
          ('game:read', RiskLevel.low),
        ],
      );
      expect(request.confirmCriticalSlugs, ['server:manage']);
      expect(request.acknowledgeForbiddenImports, ['node:net']);
      expect(request.acknowledgeAdvisoryPackages, ['lodash']);
      expect(request.confirmAdvisorySkip, isTrue);
      expect(
        bloc.state,
        PluginReviewReady(shown, activity: PluginReviewActivity.installed),
      );
    });

    test('asked for twice goes once', () async {
      remote.onInstall = (_) => Completer<InstalledPlugin>().future;
      await load();

      bloc
        ..add(const PluginReviewInstallRequested())
        ..add(const PluginReviewInstallRequested())
        ..add(const PluginReviewCheckRequested());
      await pumpEventQueue();

      expect(remote.calls, ['fetch($sha)', 'install($sha)']);
      expect(ready().activity, PluginReviewActivity.installing);
    });

    for (final (name, blocked) in [
      ('installed', review(installState: PluginInstallState.installed)),
      ('name taken', review(dataGatewayNameConflict: 'BGG')),
      (
        'unknown permission',
        review(permissions: [permission('a:b', risk: RiskLevel.unknown)]),
      ),
    ]) {
      test('is not sent when blocked: $name', () async {
        remote.onFetch = (_) async => blocked;
        await load();

        await install();

        expect(remote.installs, isEmpty);
      });
    }

    test('is not blocked by a permission others decide', () async {
      remote
        ..onFetch = ((_) async => review(
          permissions: [
            permission(
              'a:b',
              risk: RiskLevel.unknown,
              scope: PluginConsentScope.user,
            ),
          ],
        ))
        ..onInstall = (_) async => plugin('bgg');
      await load();

      await install();

      expect(remote.installs.single.shownRisks, isEmpty);
    });

    test('with no answer keeps the review, and can be sent again', () async {
      remote.onInstall = (_) async =>
          throw const PluginTransientException('lost');
      await load();

      await install();
      expect(ready().outcome, isA<PluginReviewUnanswered>());
      expect(ready().held, isFalse);

      remote.onInstall = (_) async => plugin('bgg', enabled: false);
      await install();
      expect(ready().activity, PluginReviewActivity.installed);
    });

    for (final code in [
      PluginRefusalCode.consentStale,
      PluginRefusalCode.advisoryConfirmation,
      PluginRefusalCode.criticalConfirmation,
      PluginRefusalCode.staticAnalysis,
      PluginRefusalCode.installConflict,
      PluginRefusalCode.reinstallConflict,
      PluginRefusalCode.dataGatewayNameConflict,
      PluginRefusalCode.consentLocale,
    ]) {
      test('refused with ${code.name} reads the review again', () async {
        remote.onInstall = (_) async => throw refused(code);
        await load();
        final raised = review(description: 'Now more');
        remote.onFetch = (_) async => raised;

        await install();

        expect(remote.calls, [
          'fetch($sha)',
          'install($sha)',
          'fetch($sha)',
        ]);
        expect(ready().review, raised);
        expect(ready().outcome, isA<PluginReviewChanged>());
      });
    }

    test('says that something changed also when the new read has to be tried '
        'again', () async {
      remote.onInstall = (_) async =>
          throw refused(PluginRefusalCode.consentStale);
      await load();
      remote.onFetch = (_) async =>
          throw const PluginTransientException('lost');
      await install();
      expect(bloc.state, const PluginReviewFailed());

      remote.onFetch = (_) async => review();
      await load();

      expect(ready().outcome, isA<PluginReviewChanged>());
    });

    test('refused as out of date says why the new read was refused', () async {
      remote.onInstall = (_) async =>
          throw refused(PluginRefusalCode.consentStale);
      await load();
      remote.onFetch = (_) async =>
          throw refused(PluginRefusalCode.manifestInvalid);

      await install();

      expect(
        bloc.state,
        isA<PluginReviewFailed>().having(
          (s) => s.refusal?.code,
          'refusal',
          PluginRefusalCode.manifestInvalid,
        ),
      );
    });

    test('refused as out of date is denied when the new read is', () async {
      remote.onInstall = (_) async =>
          throw refused(PluginRefusalCode.consentStale);
      await load();
      remote.onFetch = (_) async =>
          throw refused(PluginRefusalCode.installAuthority);

      await install();

      expect(bloc.state, const PluginReviewDenied());
    });

    test('of a plugin artifact that is gone says so', () async {
      remote.onInstall = (_) async =>
          throw refused(PluginRefusalCode.artifactNotFound);
      await load();

      await install();

      expect(bloc.state, const PluginReviewGone());
    });

    for (final (name, error, matcher) in <(String, Exception, Matcher)>[
      (
        'refused',
        refused(PluginRefusalCode.permissionCollision),
        isA<PluginReviewRefused>(),
      ),
      (
        'forbidden',
        const PluginForbiddenException('no'),
        isA<PluginReviewForbidden>(),
      ),
      (
        'failed',
        const PluginPermanentException('odd'),
        isA<PluginReviewInstallFailed>(),
      ),
    ]) {
      test('$name keeps the review, until an edit', () async {
        remote.onInstall = (_) async => throw error;
        await load();

        await install();
        expect(ready().outcome, matcher);
        expect(remote.calls, hasLength(2));

        await send(const PluginReviewEdited());
        expect(bloc.state, PluginReviewReady(review()));
      });
    }
  });

  group('the advisory check', () {
    final failed = advisories(
      outcome: PluginAdvisoryOutcome.failed,
      message: 'npm did not answer.',
      skipConfirmationRequired: true,
      findings: null,
    );

    setUp(() async {
      remote.onFetch = (_) async => review(advisoryCheck: failed);
      await load();
    });

    test('replaces nothing but its own part', () async {
      final check = Completer<PluginArtifactReview>();
      remote.onRecheck = (_) => check.future;
      await send(const PluginReviewCheckRequested());
      expect(ready().activity, PluginReviewActivity.checking);

      check.complete(review(description: 'Something else'));
      await pumpEventQueue();

      expect(bloc.state, PluginReviewReady(review()));
    });

    for (final (error, state) in <(Exception, Matcher)>[
      (const PluginTransientException('lost'), isA<PluginReviewCheckFailed>()),
      (const PluginForbiddenException('no'), isA<PluginReviewForbidden>()),
      (
        refused(PluginRefusalCode.installAuthority),
        isA<PluginReviewForbidden>(),
      ),
      for (final code in _refusesTheRead)
        (
          refused(code),
          isA<PluginReviewCheckRefused>().having(
            (o) => o.refusal.code,
            'refusal',
            code,
          ),
        ),
    ]) {
      final code = error is PluginRefusedException ? error.refusal.code : null;
      test('says when it could not run: ${error.runtimeType} '
          '${code?.name ?? ''}', () async {
        remote.onRecheck = (_) async => throw error;

        await send(const PluginReviewCheckRequested());

        expect(ready().outcome, state);
        expect(ready().review.advisoryCheck, failed);
      });
    }

    test('of a plugin artifact that is gone says so', () async {
      remote.onRecheck = (_) async =>
          throw refused(PluginRefusalCode.artifactNotFound);

      await send(const PluginReviewCheckRequested());

      expect(bloc.state, const PluginReviewGone());
    });
  });
}
