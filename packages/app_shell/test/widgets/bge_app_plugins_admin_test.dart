import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/access.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/session.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:data_gateway/data_gateway.dart';
import 'package:di/di.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/plugins.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/plugins.dart';

import '../support/active_server_fakes.dart';
import '../support/fake_browser_history.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

/// One plugin, BoardGameGeek, listed and read. Its Server switch changes
/// [plugin].
class _Plugins implements PluginRemoteDataSource {
  /// Thrown by every read, when set.
  Exception? error;

  /// How many list reads were made.
  int lists = 0;

  /// What the server has, or null for nothing installed.
  InstalledPlugin? plugin = _bgg;

  @override
  Future<PaginatedResult<InstalledPlugin>> fetchPage({
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
    bool includeUninstalled = false,
  }) async {
    lists++;
    if (error case final error?) throw error;
    return PaginatedResult(
      items: [?plugin],
      meta: PaginationMeta(
        page: page,
        limit: limit,
        total: plugin == null ? 0 : 1,
        totalPages: 1,
        hasMore: false,
      ),
    );
  }

  @override
  Future<InstalledPlugin> fetchOne(String slug) async {
    if (error case final error?) throw error;
    return plugin ??
        (throw const PluginNotFoundException('gone', statusCode: 404));
  }

  @override
  Future<void> setEnabled(String slug, {required bool enabled}) async =>
      plugin = plugin!.copyWith(
        enabled: enabled,
        standing: PluginUnitStanding(
          state: enabled ? PluginUnitState.on : PluginUnitState.off,
          consent: const PluginConsentStanding(),
        ),
      );

  @override
  Future<void> setExecutionMode(String slug, PluginExecutionMode? mode) =>
      throw UnimplementedError('setExecutionMode');
}

/// BoardGameGeek's settings, with one field.
class _Units implements PluginUnitRemoteDataSource {
  @override
  Future<PaginatedResult<PluginUnitRow>> fetchPage(
    PluginUnit unit, {
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
  }) => throw UnimplementedError('fetchPage');

  @override
  Future<void> switchOn(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers, {
    PluginSettingsWrite? settings,
  }) => throw UnimplementedError('switchOn');

  @override
  Future<void> switchOff(PluginUnit unit, String slug) =>
      throw UnimplementedError('switchOff');

  @override
  Future<PluginSettings?> fetchSettings(PluginUnit unit, String slug) async =>
      const PluginSettings(
        schema: {
          'type': 'object',
          'properties': {
            'url': {'type': 'string', 'title': 'Webhook address'},
          },
        },
        config: {},
        secrets: [],
      );

  @override
  Future<void> saveSettings(
    PluginUnit unit,
    String slug,
    PluginSettingsWrite write,
  ) => throw UnimplementedError('saveSettings');

  @override
  Future<PluginConsentSurface> fetchConsent(
    PluginUnit unit,
    String slug, {
    bool staged = false,
  }) async => const PluginConsentSurface(
    displayName: 'BoardGameGeek',
    description: 'Game data from BoardGameGeek',
    version: '1.2.0',
    manifestSha256: _sha,
    locale: 'en',
    permissions: [],
  );

  @override
  Future<PluginUnitFeatures> fetchFeatures(
    PluginUnit unit,
    String slug,
  ) async => const PluginUnitFeatures(
    standing: PluginUnitStanding(
      state: PluginUnitState.on,
      consent: PluginConsentStanding(),
    ),
    served: true,
    serverEnabled: true,
    features: [],
  );

  @override
  Future<void> toggleConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    PluginConsentAnswer answer,
  ) => throw UnimplementedError('toggleConsent');

  @override
  Future<void> reviewConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers,
  ) => throw UnimplementedError('reviewConsent');
}

const _sha = 'a3f5c2b1d4e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2';

/// Takes any plugin artifact as BoardGameGeek, which has one critical
/// permission, and installs it on [_server].
class _Artifacts implements PluginArtifactRemoteDataSource {
  _Artifacts(this._server);

  final _Plugins _server;

  /// Holds a post until it completes, when set.
  Completer<void>? hold;

  /// Holds an install until it completes, when set.
  Completer<void>? holdInstall;

  /// The name another DataGateway has, when one has this plugin's.
  String? nameTaken;

  final List<PluginInstallRequest> installs = [];

  @override
  Future<PluginArtifactReview> post(
    PluginArtifactSource source, {
    required String sha256,
    void Function(int sent, int total)? onSendProgress,
    Future<void>? cancelled,
  }) async {
    await hold?.future;
    return _review;
  }

  @override
  Future<PluginArtifactReview> fetch(String sha256) async =>
      _review.copyWith(dataGatewayNameConflict: nameTaken);

  @override
  Future<PluginArtifactReview> recheckAdvisories(String sha256) =>
      throw UnimplementedError('recheckAdvisories');

  @override
  Future<InstalledPlugin> install(PluginInstallRequest request) async {
    installs.add(request);
    await holdInstall?.future;
    return _server.plugin = _bgg.copyWith(
      enabled: false,
      standing: const PluginUnitStanding(
        state: PluginUnitState.off,
        consent: PluginConsentStanding(),
      ),
    );
  }
}

final _review = PluginArtifactReview(
  sha256: _sha,
  slug: 'bgg',
  version: '1.2.0',
  compressedBytes: 2048,
  expiresAt: DateTime.utc(2026, 12, 30),
  displayName: 'BoardGameGeek',
  description: 'Game data from BoardGameGeek',
  category: PluginCategory.dataGateway,
  scope: PluginScope.server,
  locale: 'en',
  advisoryCheck: PluginAdvisoryCheck(
    outcome: PluginAdvisoryOutcome.checked,
    message: 'No known security problems.',
    checkedAt: DateTime.utc(2026, 12, 23),
    skipConfirmationRequired: false,
  ),
  installState: PluginInstallState.none,
  permissions: const [
    PluginPermissionRequest(
      slug: 'game:manage',
      required: true,
      consentScope: PluginConsentScope.server,
      riskLevel: RiskLevel.critical,
      reason: 'To add games',
    ),
  ],
  criticalSlugsToReenter: ['game:manage'],
);

class _NoFile implements PluginArtifactPicker {
  @override
  Future<PickedPluginArtifact?> pick() async => null;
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
  late _Artifacts artifacts;
  late FakeSessionLease lease;
  late FakeCallerAccessRepository access;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;

    plugins = _Plugins();
    artifacts = _Artifacts(plugins);
    lease = FakeSessionLease();
    access = FakeCallerAccessRepository();
  });

  /// Reads of DataGateways, and of plugins as [pluginsRead] says.
  CallerAccess reads(AccessExtent pluginsRead) =>
      FakeCallerAccessRepository.of({
        ResourceType.dataGateway: AccessExtent.all,
        ResourceType.plugin: pluginsRead,
      });

  /// Makes [lease]'s session of the server the active one.
  void serve({bool withPluginClient = true}) {
    when(() => cubit.activeServerScope).thenReturn(
      FakeActiveServerScope(
        buildActiveServer(
          FakeAuthRepository(initialSession: testAuthResponse()),
          dataGatewayRemoteDataSource: _Gateways(),
          pluginRemoteDataSource: withPluginClient ? plugins : null,
          pluginArtifactRemoteDataSource: withPluginClient ? artifacts : null,
          pluginUnitRemoteDataSource: withPluginClient ? _Units() : null,
          sessionLease: lease,
          callerAccess: access,
        ),
      ),
    );
  }

  Future<GoRouter> pumpHome(
    WidgetTester tester, {
    AccessExtent pluginsRead = AccessExtent.all,
    CallerAccess? answer,
    bool withPluginClient = true,
    bool withPicker = false,
  }) async {
    access.current = answer ?? reads(pluginsRead);
    serve(withPluginClient: withPluginClient);
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    final root = DependencyContainerImpl();
    if (withPicker) root.registerSingleton<PluginArtifactPicker>(_NoFile());
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit, rootContainer: root));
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
      AppRoutes.pluginSettingsOf('bgg'),
      AppRoutes.pluginAdd,
      AppRoutes.pluginReviewOf(_sha),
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

  /// The caller manages every plugin, as adding one needs.
  CallerAccess managesPlugins() => const CallerAccess.known({
    ResourceType.plugin: ResourceAccess(
      create: AccessExtent.all,
      read: AccessExtent.all,
      update: AccessExtent.all,
      delete: AccessExtent.all,
      manage: AccessExtent.all,
    ),
  });

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> fillLink(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(PluginAddScreen.linkKey),
      'https://plugins.example.com/bgg.tgz',
    );
    await tester.enterText(find.byKey(PluginAddScreen.checksumKey), _sha);
    await tester.pumpAndSettle();
  }

  testWidgets("a plugin's Settings row opens its settings, under its name", (
    tester,
  ) async {
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.pluginDetailOf('bgg'));
    await tester.pumpAndSettle();

    await press(tester, find.byKey(PluginDetailScreen.settingsKey));

    expect(find.byType(PluginSettingsScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'BoardGameGeek'), findsOneWidget);
    expect(find.text('Webhook address'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(PluginSettingsScreen), findsNothing);
    expect(find.byType(PluginDetailScreen), findsOneWidget);
  });

  testWidgets("a deep link to a plugin's settings has its page beneath, and "
      'goes by the slug', (tester) async {
    final router = await pumpHome(tester, answer: managesPlugins());

    router.go(AppRoutes.pluginSettingsOf('bgg'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, 'bgg'), findsOneWidget);
    expect(
      find.byType(PluginDetailScreen, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets("a plugin's page and its settings are keyed by the server and "
      'the session', (tester) async {
    final router = await pumpHome(tester, answer: managesPlugins());

    for (final (location, page) in [
      (AppRoutes.pluginDetailOf('bgg'), PluginDetailScreen),
      (AppRoutes.pluginSettingsOf('bgg'), PluginSettingsScreen),
    ]) {
      router.go(location);
      await tester.pumpAndSettle();

      expect(
        tester.widget(find.byType(page)).key,
        ValueKey<(ActiveServer, SessionLease)>((
          cubit.activeServerScope!.active!,
          lease,
        )),
        reason: location,
      );
    }
  });

  testWidgets("what was typed into a plugin's settings is gone for the next "
      'session', (tester) async {
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.pluginSettingsOf('bgg'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'typed');
    await tester.pumpAndSettle();
    expect(find.text('typed'), findsOneWidget);

    lease = FakeSessionLease();
    serve();
    // The route is built again in place, as its page stays the same one.
    router.go(AppRoutes.pluginSettingsOf('bgg'), extra: 'BoardGameGeek');
    await tester.pumpAndSettle();

    expect(find.byType(PluginSettingsScreen), findsOneWidget);
    expect(find.text('typed'), findsNothing);
  });

  testWidgets('a plugin is added by link, reviewed, installed and switched '
      'on', (tester) async {
    plugins.plugin = null;
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.adminPlugins);
    await tester.pumpAndSettle();
    expect(find.byKey(PluginListScreen.emptyKey), findsOneWidget);

    await press(tester, find.byKey(PluginListScreen.addKey));
    expect(find.byKey(PluginAddScreen.sourceKey), findsNothing);
    await fillLink(tester);
    await press(tester, find.byKey(PluginAddScreen.submitKey));

    expect(find.byType(PluginReviewScreen), findsOneWidget);
    expect(find.byType(PluginAddScreen, skipOffstage: false), findsNothing);
    final retype = find.byType(TextField);
    await tester.ensureVisible(retype);
    await tester.enterText(retype, 'game:manage');
    await press(tester, find.byKey(PluginReviewScreen.installKey));

    expect(artifacts.installs.single.confirmCriticalSlugs, ['game:manage']);
    expect(find.byType(PluginDetailScreen), findsOneWidget);
    expect(find.byType(PluginReviewScreen, skipOffstage: false), findsNothing);
    expect(
      find.text('BoardGameGeek is installed and switched off.'),
      findsOneWidget,
    );
    await press(tester, find.byKey(PluginDetailScreen.switchKey));
    expect(
      find.text('BoardGameGeek is installed and switched off.'),
      findsNothing,
    );
    expect(find.text('BoardGameGeek is switched on.'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(PluginListScreen), findsOneWidget);
    expect(find.text('Switched on'), findsOneWidget);
  });

  testWidgets('browser Back after an install is the list, past the spent '
      'form and review', (tester) async {
    plugins.plugin = null;
    final history = FakeBrowserHistory.install(tester);
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.adminPlugins);
    await tester.pumpAndSettle();
    await press(tester, find.byKey(PluginListScreen.addKey));
    await fillLink(tester);
    await press(tester, find.byKey(PluginAddScreen.submitKey));
    expect(history.locations.last, AppRoutes.pluginReviewOf(_sha));
    final retype = find.byType(TextField);
    await tester.ensureVisible(retype);
    await tester.enterText(retype, 'game:manage');
    await press(tester, find.byKey(PluginReviewScreen.installKey));

    expect(
      history.locations.skipWhile((uri) => uri != AppRoutes.adminPlugins),
      [AppRoutes.adminPlugins, AppRoutes.pluginDetailOf('bgg')],
    );
    await history.back();
    expect(find.byType(PluginListScreen), findsOneWidget);
    expect(find.byType(PluginDetailScreen), findsNothing);
  });

  testWidgets('the file is offered where the platform has a picker', (
    tester,
  ) async {
    final router = await pumpHome(
      tester,
      answer: managesPlugins(),
      withPicker: true,
    );

    router.go(AppRoutes.pluginAdd);
    await tester.pumpAndSettle();

    expect(find.byKey(PluginAddScreen.sourceKey), findsOneWidget);
  });

  testWidgets('a caller who only reads plugins is not offered Add', (
    tester,
  ) async {
    final router = await pumpHome(tester);

    router.go(AppRoutes.adminPlugins);
    await tester.pumpAndSettle();

    expect(find.byKey(PluginListScreen.addKey), findsNothing);
  });

  testWidgets('a post answered after the session ended goes nowhere', (
    tester,
  ) async {
    final hold = artifacts.hold = Completer<void>();
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.pluginAdd);
    await tester.pumpAndSettle();
    await fillLink(tester);
    await tester.ensureVisible(find.byKey(PluginAddScreen.submitKey));
    await tester.pump();
    await tester.tap(find.byKey(PluginAddScreen.submitKey));
    await tester.pump();

    lease.isLive = false;
    hold.complete();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(PluginAddScreen), findsOneWidget);
    expect(find.byType(PluginReviewScreen), findsNothing);
  });

  testWidgets('an install answered after the session ended goes nowhere', (
    tester,
  ) async {
    plugins.plugin = null;
    final hold = artifacts.holdInstall = Completer<void>();
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.pluginReviewOf(_sha));
    await tester.pumpAndSettle();
    final retype = find.byType(TextField);
    await tester.ensureVisible(retype);
    await tester.enterText(retype, 'game:manage');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PluginReviewScreen.installKey));
    await tester.pump();
    expect(artifacts.installs, hasLength(1));

    lease.isLive = false;
    hold.complete();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(PluginReviewScreen), findsOneWidget);
    expect(find.byType(PluginDetailScreen), findsNothing);
  });

  testWidgets('a deep link to a review reads it, with the list beneath', (
    tester,
  ) async {
    final router = await pumpHome(tester, answer: managesPlugins());

    router.go(AppRoutes.pluginReviewOf(_sha));
    await tester.pumpAndSettle();

    expect(find.text('Game data from BoardGameGeek'), findsOneWidget);
    expect(
      find.byType(PluginListScreen, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('a review stopped by a DataGateway of its name leads to the '
      'DataGateways, and is read again on the way back', (tester) async {
    artifacts.nameTaken = 'BGG';
    final router = await pumpHome(tester, answer: managesPlugins());
    router.go(AppRoutes.pluginReviewOf(_sha));
    await tester.pumpAndSettle();
    expect(find.byKey(PluginReviewScreen.installKey), findsNothing);

    await press(tester, find.byKey(PluginReviewScreen.openDataGatewaysKey));
    expect(find.byType(DataGatewayListScreen), findsOneWidget);

    artifacts.nameTaken = null;
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(PluginReviewScreen), findsOneWidget);
    expect(find.byKey(PluginReviewScreen.installKey), findsOneWidget);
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
