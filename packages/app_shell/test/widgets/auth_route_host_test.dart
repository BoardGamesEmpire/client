import 'dart:async';

import 'package:app_shell/src/widgets/auth_route_host.dart';
import 'package:auth/auth.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:di/di.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// A scope whose watch a test can fail.
class _FailingScope implements ActiveServerScope {
  _FailingScope([this.active]);

  final changes = StreamController<ActiveServer?>.broadcast();

  @override
  final ActiveServer? active;

  @override
  Stream<ActiveServer?> watchActive() => changes.stream;
}

/// A scope with one server active, which never changes.
class _FixedScope implements ActiveServerScope {
  _FixedScope(this.active);

  @override
  final ActiveServer? active;

  @override
  Stream<ActiveServer?> watchActive() => const Stream<ActiveServer?>.empty();
}

/// A [PrivacyPolicyRemoteDataSource] the host only needs to find registered.
class _UnusedPrivacyPolicyRemote implements PrivacyPolicyRemoteDataSource {
  @override
  Future<PrivacyPolicy> fetchPrivacyPolicy({
    required String endpoint,
    String? lang,
    String? acceptLanguage,
  }) => throw UnimplementedError();
}

class _MockAuthBloc extends MockBloc<AuthEvent, AuthBlocState>
    implements AuthBloc {}

void main() {
  /// Every record logged for the rest of the test.
  List<LogRecord> captureLogs() {
    final records = <LogRecord>[];
    final previousLevel = Logger.root.level;
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen(records.add);
    addTearDown(() async {
      await subscription.cancel();
      Logger.root.level = previousLevel;
    });
    return records;
  }

  // The page stays on the server it has, which is right, but with nothing
  // logged a report of a sign-in screen naming the wrong server could not
  // be explained.
  testWidgets('a failed active-server watch is logged, and the page stays', (
    tester,
  ) async {
    final scope = _FailingScope();
    addTearDown(scope.changes.close);
    final records = captureLogs();
    await tester.pumpWidget(
      MaterialApp(
        home: AuthRouteHost(
          scope: scope,
          splash: const Text('Splash'),
          unsentChangesCountOf: (_) => null,
        ),
      ),
    );
    expect(find.text('Splash'), findsOneWidget);

    final error = StateError('reset');
    scope.changes.addError(error, StackTrace.current);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Splash'), findsOneWidget);
    final logged = records.where(
      (record) => record.loggerName == 'bge.shell.auth_route_host',
    );
    expect(logged, hasLength(1));
    expect(logged.single.level, Level.WARNING);
    expect(logged.single.error, same(error));
    expect(logged.single.stackTrace, isNotNull);
  });

  testWidgets("a failed active-server watch logs the server's own id, not the "
      "client's key for it (#702)", (tester) async {
    final container = DependencyContainerImpl();
    addTearDown(container.dispose);
    final scope = _FailingScope(
      ActiveServer(
        serverId: 'local-1',
        displayName: 'Test BGE Server',
        identity: testServerIdentity(),
        container: container,
      ),
    );
    addTearDown(scope.changes.close);
    final bloc = _MockAuthBloc();
    whenListen(
      bloc,
      const Stream<AuthBlocState>.empty(),
      initialState: const AuthInitial(),
    );
    final records = captureLogs();
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<AuthBloc>.value(
          value: bloc,
          child: AuthRouteHost(
            scope: scope,
            splash: const Text('Splash'),
            unsentChangesCountOf: (_) => null,
          ),
        ),
      ),
    );

    scope.changes.addError(StateError('reset'), StackTrace.current);
    await tester.pump();

    final logged = records.singleWhere(
      (record) => record.loggerName == 'bge.shell.auth_route_host',
    );
    expect((logged.object! as ContextLogMessage).context, {
      'serverId': testServerIdentity().serverId,
    });
  });

  group('the privacy policy link (#593)', () {
    late _MockAuthBloc bloc;

    setUp(() {
      bloc = _MockAuthBloc();
      whenListen(
        bloc,
        const Stream<AuthBlocState>.empty(),
        initialState: const AuthUnauthenticated(),
      );
      when(
        () => bloc.providerSignInAvailability,
      ).thenReturn(const ProviderSignInAvailable());
    });

    Future<void> pumpHost(
      WidgetTester tester, {
      required ServerIdentity identity,
      VoidCallback? onOpenPrivacyPolicy,
      bool withRemote = true,
    }) async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);
      if (withRemote) {
        container.registerSingleton<PrivacyPolicyRemoteDataSource>(
          _UnusedPrivacyPolicyRemote(),
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AuthLocalizations.localizationsDelegates,
          supportedLocales: AuthLocalizations.supportedLocales,
          home: BlocProvider<AuthBloc>.value(
            value: bloc,
            child: AuthRouteHost(
              scope: _FixedScope(
                ActiveServer(
                  serverId: 'srv-1',
                  displayName: 'Test BGE Server',
                  identity: identity,
                  container: container,
                ),
              ),
              splash: const Text('Splash'),
              unsentChangesCountOf: (_) => null,
              onOpenPrivacyPolicy: onOpenPrivacyPolicy,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('passes the callback when the identity names an endpoint', (
      tester,
    ) async {
      var calls = 0;
      await pumpHost(
        tester,
        identity: testServerIdentity().copyWith(
          privacyPolicyEndpoint: '/api/privacy-policy',
        ),
        onOpenPrivacyPolicy: () => calls++,
      );

      await tester.ensureVisible(find.text('Privacy policy'));
      await tester.tap(find.text('Privacy policy'));

      expect(calls, 1);
    });

    testWidgets('passes no callback when the identity has no endpoint', (
      tester,
    ) async {
      await pumpHost(
        tester,
        identity: testServerIdentity(),
        onOpenPrivacyPolicy: () {},
      );

      expect(find.text('Privacy policy'), findsNothing);
    });

    testWidgets('passes none when the endpoint would leave the server', (
      tester,
    ) async {
      await pumpHost(
        tester,
        identity: testServerIdentity().copyWith(
          privacyPolicyEndpoint: 'https://elsewhere.test/p',
        ),
        onOpenPrivacyPolicy: () {},
      );

      expect(find.text('Privacy policy'), findsNothing);
    });

    testWidgets('passes none when the server has an endpoint but its scope '
        'cannot read it', (tester) async {
      // The link and Settings' row agree: neither is offered for a page that
      // would show not-found.
      await pumpHost(
        tester,
        identity: testServerIdentity().copyWith(
          privacyPolicyEndpoint: '/api/privacy-policy',
        ),
        onOpenPrivacyPolicy: () {},
        withRemote: false,
      );

      expect(find.text('Privacy policy'), findsNothing);
    });

    testWidgets('passes none when the shell gives no way to open it', (
      tester,
    ) async {
      await pumpHost(
        tester,
        identity: testServerIdentity().copyWith(
          privacyPolicyEndpoint: '/api/privacy-policy',
        ),
      );

      expect(find.text('Privacy policy'), findsNothing);
    });
  });
}
