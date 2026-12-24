import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/active_server_fakes.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

/// One plugin, BoardGameGeek, listed and read; nothing is written here.
class _Plugins implements PluginRemoteDataSource {
  /// Thrown by every read, when set.
  Exception? error;

  /// How many list reads were made.
  int lists = 0;

  @override
  Future<PaginatedResult<InstalledPlugin>> fetchPage({
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
    bool includeUninstalled = false,
  }) async {
    lists++;
    if (error case final error?) throw error;
    return PaginatedResult(
      items: [_bgg],
      meta: PaginationMeta(
        page: page,
        limit: limit,
        total: 1,
        totalPages: 1,
        hasMore: false,
      ),
    );
  }

  @override
  Future<InstalledPlugin> fetchOne(String slug) async {
    if (error case final error?) throw error;
    return _bgg;
  }

  @override
  Future<void> setEnabled(String slug, {required bool enabled}) =>
      throw UnimplementedError('setEnabled');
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
  state: PluginUnitState.on,
);

/// One DataGateway, which the plugin provides.
class _Gateways implements DataGatewayRemoteDataSource {
  @override
  Future<PaginatedResult<DataGateway>> fetchPage({
    int page = 1,
    int limit = DataGatewayRemoteDataSource.maxPageSize,
  }) async => const PaginatedResult(
    items: [
      DataGateway(
        id: 'dg_1',
        name: 'BGG',
        connectionUrl: null,
        connectionPort: null,
        enabled: true,
        authType: null,
        pluginId: 'p1',
      ),
    ],
    meta: PaginationMeta(
      page: 1,
      limit: 100,
      total: 1,
      totalPages: 1,
      hasMore: false,
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The plugin admin screens as the composition builds them (#238): the
/// dashboard's entry, the list and a plugin's page, and the plugin's name on a
/// DataGateway it provides (#962).
void main() {
  late _MockAppBootstrapCubit cubit;
  late _Plugins plugins;
  late FakeCallerAccessRepository access;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;

    plugins = _Plugins();
    access = FakeCallerAccessRepository();
  });

  /// Reads of DataGateways, and of plugins as [pluginsRead] says.
  CallerAccess reads(AccessExtent pluginsRead) =>
      FakeCallerAccessRepository.of({
        ResourceType.dataGateway: AccessExtent.all,
        ResourceType.plugin: pluginsRead,
      });

  Future<GoRouter> pumpHome(
    WidgetTester tester, {
    AccessExtent pluginsRead = AccessExtent.all,
    CallerAccess? answer,
    bool withPluginClient = true,
  }) async {
    access.current = answer ?? reads(pluginsRead);
    when(() => cubit.activeServerScope).thenReturn(
      FakeActiveServerScope(
        buildActiveServer(
          FakeAuthRepository(initialSession: testAuthResponse()),
          dataGatewayRemoteDataSource: _Gateways(),
          pluginRemoteDataSource: withPluginClient ? plugins : null,
          callerAccess: access,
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
    return GoRouter.of(tester.element(find.byType(HomeScreen)));
  }

  testWidgets('the dashboard entry opens the list, whose row opens the '
      'plugin, and each is left by a pop', (tester) async {
    final router = await pumpHome(tester);
    router.go(AppRoutes.admin);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(AdminDashboardScreen.entryKey('plugins')));
    await tester.pumpAndSettle();
    expect(find.byType(PluginListScreen), findsOneWidget);

    await tester.tap(find.text('BoardGameGeek'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PluginDetailScreen>(find.byType(PluginDetailScreen)).slug,
      'bgg',
    );

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(PluginDetailScreen), findsNothing);
    expect(find.byType(PluginListScreen), findsOneWidget);
  });

  testWidgets('a deep link to a plugin builds the list beneath it', (
    tester,
  ) async {
    final router = await pumpHome(tester);

    router.go(AppRoutes.pluginDetailOf('bgg'));
    await tester.pumpAndSettle();

    expect(find.byType(PluginDetailScreen), findsOneWidget);
    expect(
      find.byType(PluginListScreen, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('a session with no plugin client falls back', (tester) async {
    final router = await pumpHome(tester, withPluginClient: false);

    for (final location in [
      AppRoutes.adminPlugins,
      AppRoutes.pluginDetailOf('bgg'),
    ]) {
      router.go(location);
      await tester.pumpAndSettle();

      expect(
        find.byType(NotYetAvailableScreen),
        findsOneWidget,
        reason: location,
      );
    }
  });

  testWidgets('a DataGateway names its plugin to a caller who reads every '
      'plugin', (tester) async {
    final router = await pumpHome(tester);

    router.go(AppRoutes.adminDataGateways);
    await tester.pumpAndSettle();

    expect(find.text('Comes from the plugin BoardGameGeek'), findsOneWidget);
  });

  testWidgets('a DataGateway reads no plugin names without read on every '
      'plugin', (tester) async {
    final router = await pumpHome(tester, pluginsRead: AccessExtent.some);

    router.go(AppRoutes.adminDataGateways);
    await tester.pumpAndSettle();

    expect(find.text('Comes from a plugin'), findsOneWidget);
    expect(plugins.lists, 0);
  });

  testWidgets('a DataGateway names its plugin once access arrives', (
    tester,
  ) async {
    final router = await pumpHome(
      tester,
      answer: const CallerAccess.unknown(),
    );
    router.go(AppRoutes.adminDataGateways);
    await tester.pumpAndSettle();
    expect(find.text('Comes from a plugin'), findsOneWidget);

    access.current = reads(AccessExtent.all);
    await tester.pumpAndSettle();

    expect(find.text('Comes from the plugin BoardGameGeek'), findsOneWidget);
  });

  testWidgets('a refused names read keeps the row and asks access again', (
    tester,
  ) async {
    plugins.error = const PluginForbiddenException('refused', statusCode: 403);
    final router = await pumpHome(tester);

    router.go(AppRoutes.adminDataGateways);
    await tester.pumpAndSettle();

    expect(find.text('Comes from a plugin'), findsOneWidget);
    expect(access.refreshCount, 1);
  });
}
