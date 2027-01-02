import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/live_topics.dart';
import 'package:bge_test_support/session.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:data_gateway/data_gateway.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:household/household.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';
import 'package:server_logs/server_logs.dart';
import 'package:server_settings/server_settings.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_user_session_scope.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

PaginatedResult<T> _onePage<T>(List<T> items) => PaginatedResult(
  items: items,
  meta: PaginationMeta(
    page: 1,
    limit: 100,
    total: items.length,
    totalPages: 1,
    hasMore: false,
  ),
);

/// One plugin, BoardGameGeek, switched on.
class _Plugins implements PluginRemoteDataSource {
  @override
  Future<PaginatedResult<InstalledPlugin>> fetchPage({
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
    bool includeUninstalled = false,
  }) async => _onePage([_bgg]);

  @override
  Future<InstalledPlugin> fetchOne(String slug) async => _bgg;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final _bgg = InstalledPlugin(
  id: 'p1',
  slug: 'bgg',
  displayName: 'BoardGameGeek',
  category: PluginCategory.dataGateway,
  scope: PluginScope.server,
  version: '1.2.0',
  enabled: true,
  installedAt: DateTime.utc(2026, 12),
  provenance: const PluginProvenance(sha256: 'abc'),
  standing: const PluginUnitStanding(
    state: PluginUnitState.on,
    consent: PluginConsentStanding(),
  ),
  effectiveMode: PluginExecutionMode.separateProcess,
);

/// One DataGateway, which the plugin provides, with no language links.
class _Gateways implements DataGatewayRemoteDataSource {
  static const _gateway = DataGateway(
    id: 'dg_1',
    name: 'BGG',
    connectionUrl: null,
    connectionPort: null,
    enabled: true,
    authType: null,
    pluginId: 'p1',
  );

  @override
  Future<PaginatedResult<DataGateway>> fetchPage({
    int page = 1,
    int limit = DataGatewayRemoteDataSource.maxPageSize,
  }) async => _onePage([_gateway]);

  @override
  Future<DataGateway> fetchOne(String id) async => _gateway;

  @override
  Future<PaginatedResult<LanguageLink>> fetchLanguageLinks(
    String id, {
    Set<LanguageLinkStatus>? statuses,
    int page = 1,
    int limit = DataGatewayRemoteDataSource.languageLinkPageSize,
  }) async => _onePage([]);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Languages implements LanguageRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Its reads never answer: the tests here look only at the access its
/// screens were given.
class _Households implements AdminHouseholdRemoteDataSource {
  @override
  Future<PaginatedResult<AdminHouseholdRow>> fetchPage({
    AdminHouseholdStatus status = AdminHouseholdStatus.live,
    String? query,
    AdminHouseholdSort sort = AdminHouseholdSort.name,
    int page = 1,
    int limit = AdminHouseholdRemoteDataSource.pageSize,
  }) => Completer<PaginatedResult<AdminHouseholdRow>>().future;

  @override
  Future<AdminHouseholdDetail> fetchDetail(String id) =>
      Completer<AdminHouseholdDetail>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Its read never answers, as [_Households]'s.
class _SystemSettings implements SystemSettingsRemoteDataSource {
  @override
  Future<SystemSettings> fetch() => Completer<SystemSettings>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Notifications implements NotificationRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The admin screens on a cold start, such as a reload or a pasted link: the
/// route is built while the session scope is still being installed, before it
/// has registered its access reader (#1290), and nothing builds it again.
void main() {
  late _MockAppBootstrapCubit cubit;
  late FakeCallerAccessRepository access;
  late FakeLiveTopics topics;
  late Completer<void> starting;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;

    topics = FakeLiveTopics();
    access = FakeCallerAccessRepository(
      CallerAccess.known({
        for (final type in const [
          ResourceType.dataGateway,
          ResourceType.household,
          ResourceType.plugin,
          ResourceType.serverLog,
          ResourceType.systemSetting,
        ])
          type: const ResourceAccess(
            create: AccessExtent.all,
            read: AccessExtent.all,
            update: AccessExtent.all,
            delete: AccessExtent.all,
            manage: AccessExtent.all,
          ),
      }),
    );
  });

  /// A page may spin until the session is live, so this doesn't settle.
  Future<void> pumpAWhile(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }

  /// Opens [location] while the session is still being installed.
  Future<void> open(WidgetTester tester, String location) async {
    // Made here, not in setUp: a future from outside the test's fake clock
    // completes where no pump sees it.
    starting = Completer<void>();
    when(() => cubit.activeServerScope).thenReturn(
      FakeActiveServerScope(
        buildActiveServer(
          FakeAuthRepository(initialSession: testAuthResponse()),
          dataGatewayRemoteDataSource: _Gateways(),
          languageRemoteDataSource: _Languages(),
          pluginRemoteDataSource: _Plugins(),
          adminHouseholdRemoteDataSource: _Households(),
          systemSettingsRemoteDataSource: _SystemSettings(),
          notificationRemoteDataSource: _Notifications(),
          userSessionScope: StartingUserSessionScope(starting.future),
          sessionLease: FakeSessionLease(),
        ),
      ),
    );
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(HomeScreen))).go(location);
    await pumpAWhile(tester);
  }

  /// The session scope finishes installing.
  Future<void> goLive(WidgetTester tester) async {
    cubit.activeServerScope!.active!.container
      ..registerSingleton<LiveTopics>(topics)
      ..registerSingleton<CallerAccessRepository>(access);
    starting.complete();
    await pumpAWhile(tester);
  }

  testWidgets("a plugin's page offers its switch once the session is live", (
    tester,
  ) async {
    await open(tester, AppRoutes.pluginDetailOf('bgg'));
    expect(find.byType(PluginDetailScreen), findsOneWidget);
    expect(find.byKey(PluginDetailScreen.switchKey), findsNothing);

    await goLive(tester);

    expect(find.byKey(PluginDetailScreen.switchKey), findsOneWidget);
  });

  testWidgets('the DataGateway list names a plugin once the session is live', (
    tester,
  ) async {
    await open(tester, AppRoutes.adminDataGateways);
    expect(find.text('Comes from a plugin'), findsOneWidget);

    await goLive(tester);

    expect(find.text('Comes from the plugin BoardGameGeek'), findsOneWidget);
  });

  testWidgets("a DataGateway's page names its plugin once the session is "
      'live', (tester) async {
    final named = find.descendant(
      of: find.byType(DataGatewayDetailScreen),
      matching: find.text('Comes from the plugin BoardGameGeek'),
    );
    await open(tester, AppRoutes.dataGatewayDetailOf('dg_1'));
    expect(find.byType(DataGatewayDetailScreen), findsOneWidget);
    expect(named, findsNothing);

    await goLive(tester);

    expect(named, findsOneWidget);
  });

  testWidgets('the dashboard waits for the session, then lists its sections', (
    tester,
  ) async {
    await open(tester, AppRoutes.admin);
    expect(find.byKey(AdminDashboardScreen.loadingKey), findsOneWidget);

    await goLive(tester);

    expect(
      find.byKey(AdminDashboardScreen.entryKey('plugins')),
      findsOneWidget,
    );
    // Nothing the server registers beforehand guards this one.
    expect(
      find.byKey(AdminDashboardScreen.entryKey('server_logs')),
      findsOneWidget,
    );
  });

  testWidgets('the logs wait for the session, then are followed', (
    tester,
  ) async {
    await open(tester, AppRoutes.adminLogs);
    expect(find.byKey(ServerLogsScreen.loadingKey), findsOneWidget);
    expect(topics.isFollowed, isFalse);

    await goLive(tester);

    expect(topics.isFollowed, isTrue);
  });

  CallerAccessRepository? accessOf<T extends Widget>(
    WidgetTester tester,
    CallerAccessRepository? Function(T screen) access,
  ) => access(tester.widget<T>(find.byType(T)));

  for (final (location, read)
      in <(String, CallerAccessRepository? Function(WidgetTester))>[
        (
          AppRoutes.admin,
          (tester) => accessOf<AdminDashboardScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.adminDataGateways,
          (tester) => accessOf<DataGatewayListScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.dataGatewayAdd,
          (tester) => accessOf<DataGatewayFormScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.dataGatewayDetailOf('dg_1'),
          (tester) =>
              accessOf<DataGatewayDetailScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.adminPlugins,
          (tester) => accessOf<PluginListScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.pluginDetailOf('bgg'),
          (tester) => accessOf<PluginDetailScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.adminHouseholds,
          (tester) =>
              accessOf<AdminHouseholdListScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.adminHouseholdDetailOf('h_1'),
          (tester) =>
              accessOf<AdminHouseholdDetailScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.adminSettings,
          (tester) => accessOf<ServerSettingsScreen>(tester, (s) => s.access),
        ),
        (
          AppRoutes.adminLogs,
          (tester) => accessOf<ServerLogsScreen>(tester, (s) => s.access),
        ),
      ]) {
    testWidgets("$location was given the session's access once it is live", (
      tester,
    ) async {
      await open(tester, location);
      // What the screen's bloc took when it was made, and keeps.
      final given = read(tester);
      expect(given?.current, const CallerAccess.unknown());

      await goLive(tester);

      expect(given?.current, access.current);
    });
  }
}
