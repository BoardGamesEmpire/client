import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';
import 'package:privacy_policy/privacy_policy.dart';

import 'support/fake_privacy_policy_remote.dart';

/// Pins how the privacy policy is read (#593): what each read asks the
/// server for, and that only the newest read's answer is shown.
void main() {
  late FakePrivacyPolicyRemote remote;
  String? acceptLanguage;

  PrivacyPolicyCubit build() => PrivacyPolicyCubit(
    remote: remote,
    endpoint: '/api/privacy-policy',
    acceptLanguage: () => acceptLanguage,
  );

  setUp(() {
    remote = FakePrivacyPolicyRemote();
    acceptLanguage = 'de-AT';
  });

  blocTest<PrivacyPolicyCubit, PrivacyPolicyState>(
    "loads with no lang and the app's Accept-Language",
    build: build,
    act: (cubit) {
      final loading = cubit.load();
      remote.last.answer.complete(policyFixture(language: 'de'));
      return loading;
    },
    expect: () => [
      const PrivacyPolicyLoading(),
      PrivacyPolicyLoaded(policyFixture(language: 'de')),
    ],
    verify: (_) {
      expect(remote.reads, hasLength(1));
      expect(remote.last.endpoint, '/api/privacy-policy');
      expect(remote.last.lang, isNull);
      expect(remote.last.acceptLanguage, 'de-AT');
    },
  );

  blocTest<PrivacyPolicyCubit, PrivacyPolicyState>(
    'a switch of language keeps the policy shown, and says what it waits for',
    build: build,
    act: (cubit) async {
      final first = cubit.load();
      remote.last.answer.complete(policyFixture());
      await first;
      final second = cubit.load(lang: 'de');
      remote.last.answer.complete(policyFixture(language: 'de'));
      await second;
    },
    expect: () => [
      const PrivacyPolicyLoading(),
      PrivacyPolicyLoaded(policyFixture()),
      PrivacyPolicyLoaded(policyFixture(), switchingTo: 'de'),
      PrivacyPolicyLoaded(policyFixture(language: 'de')),
    ],
  );

  blocTest<PrivacyPolicyCubit, PrivacyPolicyState>(
    'a switch that fails ends Failed, and a retry asks for that language',
    build: build,
    act: (cubit) async {
      final first = cubit.load();
      remote.last.answer.complete(policyFixture());
      await first;
      final switching = cubit.load(lang: 'de');
      remote.last.answer.completeError(
        const PrivacyPolicyRemoteTransientException('down'),
      );
      await switching;
      final retrying = cubit.retry();
      remote.last.answer.complete(policyFixture(language: 'de'));
      await retrying;
    },
    expect: () => [
      const PrivacyPolicyLoading(),
      PrivacyPolicyLoaded(policyFixture()),
      PrivacyPolicyLoaded(policyFixture(), switchingTo: 'de'),
      const PrivacyPolicyFailed(),
      const PrivacyPolicyFailed(retrying: true),
      PrivacyPolicyLoaded(policyFixture(language: 'de')),
    ],
    verify: (_) => expect(remote.reads.map((r) => r.lang), [null, 'de', 'de']),
  );

  blocTest<PrivacyPolicyCubit, PrivacyPolicyState>(
    'a retry keeps the failure shown while it runs, and again when it fails',
    build: build,
    act: (cubit) async {
      final first = cubit.load();
      remote.last.answer.completeError(
        const PrivacyPolicyRemoteTransientException('down'),
      );
      await first;
      final retrying = cubit.retry();
      remote.last.answer.completeError(
        const PrivacyPolicyRemoteTransientException('down'),
      );
      await retrying;
    },
    expect: () => [
      const PrivacyPolicyLoading(),
      const PrivacyPolicyFailed(),
      const PrivacyPolicyFailed(retrying: true),
      const PrivacyPolicyFailed(),
    ],
  );

  test('a retry pressed while one runs asks the server once', () async {
    final cubit = build();
    addTearDown(cubit.close);
    final first = cubit.load();
    remote.last.answer.completeError(
      const PrivacyPolicyRemoteTransientException('down'),
    );
    await first;

    final retrying = cubit.retry();
    unawaited(cubit.retry());
    remote.last.answer.complete(policyFixture());
    await retrying;

    expect(remote.reads, hasLength(2));
    expect(cubit.state, PrivacyPolicyLoaded(policyFixture()));
  });

  test('the newest switch wins over one still waiting', () async {
    final cubit = build();
    addTearDown(cubit.close);
    final first = cubit.load();
    remote.last.answer.complete(policyFixture());
    await first;

    final de = cubit.load(lang: 'de');
    final deRead = remote.last;
    final fr = cubit.load(lang: 'fr');
    expect(
      cubit.state,
      PrivacyPolicyLoaded(policyFixture(), switchingTo: 'fr'),
    );
    deRead.answer.complete(policyFixture(language: 'de'));
    await de;
    expect(
      cubit.state,
      PrivacyPolicyLoaded(policyFixture(), switchingTo: 'fr'),
    );

    remote.last.answer.complete(policyFixture(language: 'fr'));
    await fr;
    expect(cubit.state, PrivacyPolicyLoaded(policyFixture(language: 'fr')));
  });

  test('Accept-Language is read at each load', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final first = cubit.load();
    remote.last.answer.complete(policyFixture());
    await first;
    acceptLanguage = 'fr';
    final second = cubit.load();
    remote.last.answer.complete(policyFixture());
    await second;

    expect(remote.reads.map((r) => r.acceptLanguage), ['de-AT', 'fr']);
  });

  test('load(lang: de) sends lang', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final loading = cubit.load(lang: 'de');
    remote.last.answer.complete(policyFixture(language: 'de'));
    await loading;

    expect(remote.last.lang, 'de');
  });

  test('retry after a failed load(lang: de) sends de again', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final failing = cubit.load(lang: 'de');
    remote.last.answer.completeError(
      const PrivacyPolicyRemoteTransientException('down'),
    );
    await failing;
    expect(cubit.state, isA<PrivacyPolicyFailed>());

    final retrying = cubit.retry();
    expect(cubit.state, const PrivacyPolicyFailed(retrying: true));
    remote.last.answer.complete(policyFixture(language: 'de'));
    await retrying;

    expect(remote.reads.map((r) => r.lang), ['de', 'de']);
    expect(cubit.state, PrivacyPolicyLoaded(policyFixture(language: 'de')));
  });

  test('retry after a read with no lang sends none', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final failing = cubit.load();
    remote.last.answer.completeError(
      const PrivacyPolicyRemoteTransientException('down'),
    );
    await failing;
    final retrying = cubit.retry();
    remote.last.answer.complete(policyFixture());
    await retrying;

    expect(remote.reads.map((r) => r.lang), [null, null]);
  });

  test('a transient failure ends Failed', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final loading = cubit.load();
    remote.last.answer.completeError(
      const PrivacyPolicyRemoteTransientException('down', statusCode: 503),
    );
    await loading;

    expect(cubit.state, const PrivacyPolicyFailed());
  });

  test('a permanent failure ends Failed', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final loading = cubit.load();
    remote.last.answer.completeError(
      const PrivacyPolicyRemotePermanentException('bad', statusCode: 400),
    );
    await loading;

    expect(cubit.state, const PrivacyPolicyFailed());
  });

  test('anything else propagates', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final loading = cubit.load();
    remote.last.answer.completeError(StateError('a bug'));

    await expectLater(loading, throwsStateError);
  });

  test('a late answer to an earlier language is dropped', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final de = cubit.load(lang: 'de');
    final en = cubit.load(lang: 'en');
    final deRead = remote.reads.first;
    final enRead = remote.reads.last;

    enRead.answer.complete(policyFixture());
    await en;
    deRead.answer.complete(policyFixture(language: 'de'));
    await de;

    expect(cubit.state, PrivacyPolicyLoaded(policyFixture()));
  });

  test('a late failure of an earlier read is dropped', () async {
    final cubit = build();
    addTearDown(cubit.close);

    final first = cubit.load();
    final firstRead = remote.last;
    final second = cubit.retry();
    firstRead.answer.completeError(
      const PrivacyPolicyRemoteTransientException('down'),
    );
    await first;
    expect(cubit.state, isA<PrivacyPolicyLoading>());

    remote.last.answer.complete(policyFixture());
    await second;
    expect(cubit.state, PrivacyPolicyLoaded(policyFixture()));
  });

  test('an answer after close changes nothing and throws nothing', () async {
    final cubit = build();

    final loading = cubit.load();
    await cubit.close();
    remote.last.answer.complete(policyFixture());
    await loading;

    expect(cubit.state, isA<PrivacyPolicyLoading>());
  });
}
