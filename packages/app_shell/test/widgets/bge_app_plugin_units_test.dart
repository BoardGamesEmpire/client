import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/session.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:di/di.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:household/household.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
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

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

const _slug = 'alice.s3-storage';
const _home = PluginHouseholdUnit('hh_a');
const _user = PluginUserUnit();

/// S3 storage, which each unit switches on for itself, and whose settings have
/// one field.
class _Units implements PluginUnitRemoteDataSource {
  final Set<PluginUnit> on = {};

  /// Every call, with the unit it was for.
  final List<(String, PluginUnit)> calls = [];

  PluginUnitStanding _standing(PluginUnit unit) => PluginUnitStanding(
    state: on.contains(unit) ? PluginUnitState.on : PluginUnitState.off,
    consent: const PluginConsentStanding(),
  );

  @override
  Future<PaginatedResult<PluginUnitRow>> fetchPage(
    PluginUnit unit, {
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
  }) async {
    calls.add(('list', unit));
    return PaginatedResult(
      items: [
        PluginUnitRow(
          id: 'p1',
          slug: _slug,
          category: PluginCategory.storageDriver,
          scope: PluginScope.household,
          serverEnabled: true,
          anchored: true,
          enabled: on.contains(unit),
          displayName: 'S3 storage',
          description: 'Keeps files in a bucket',
          standing: _standing(unit),
        ),
      ],
      meta: PaginationMeta(
        page: 1,
        limit: limit,
        total: 1,
        totalPages: 1,
        hasMore: false,
      ),
    );
  }

  @override
  Future<PluginConsentSurface> fetchConsent(
    PluginUnit unit,
    String slug, {
    bool staged = false,
  }) async {
    calls.add(('consent $slug', unit));
    return PluginConsentSurface(
      displayName: 'S3 storage',
      description: 'Keeps files in a bucket',
      version: '1.2.0',
      manifestSha256: 'sha-1',
      locale: 'en',
      permissions: [
        // A user can only switch on a plugin that asks something of them.
        PluginRequestedPermission(
          slug: 'game:read',
          required: true,
          consentScope: unit is PluginUserUnit
              ? PluginConsentScope.user
              : PluginConsentScope.household,
          decidableByUnit: true,
          decision: PluginConsentDecision.pending,
          riskLevel: RiskLevel.low,
          staleRisk: false,
          grantable: true,
          reason: 'To name the files',
        ),
      ],
    );
  }

  @override
  Future<PluginUnitFeatures> fetchFeatures(
    PluginUnit unit,
    String slug,
  ) async => PluginUnitFeatures(
    standing: _standing(unit),
    served: true,
    serverEnabled: true,
    features: const [],
  );

  @override
  Future<PluginSettings?> fetchSettings(PluginUnit unit, String slug) async {
    calls.add(('settings $slug', unit));
    return const PluginSettings(
      schema: {
        'type': 'object',
        'properties': {
          'bucket': {'type': 'string', 'title': 'Bucket'},
        },
      },
      config: {},
      secrets: [],
    );
  }

  @override
  Future<void> switchOn(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers, {
    PluginSettingsWrite? settings,
  }) async {
    calls.add(('switch on $slug', unit));
    on.add(unit);
  }

  @override
  Future<void> switchOff(PluginUnit unit, String slug) async => on.remove(unit);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The plugin pages of a household and of the user as the composition builds
/// them (#801, #1241): the row that opens each list, what a page opens, and
/// that both are left out on a server with no client for them.
void main() {
  late _MockAppBootstrapCubit cubit;
  late _Units units;
  late SessionLease lease;
  late HouseholdRole role;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    units = _Units();
    lease = FakeSessionLease();
    role = HouseholdRole.householdOwner;
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    bool withUnits = true,
  }) async {
    // Tall enough for every Settings row, which the list builds as it scrolls.
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final me = HouseholdMember(
      id: 'm_1',
      userId: 'u-me',
      householdId: 'hh_a',
      role: role,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final household = Household(
      id: 'hh_a',
      name: 'Alpha Crew',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final repository = _MockHouseholdRepository();
    when(repository.watchHouseholds)
        .thenAnswer((_) => Stream.value([household]));
    when(() => repository.getHousehold(any()))
        .thenAnswer((_) async => household);
    when(() => repository.watchMembers(any()))
        .thenAnswer((_) => Stream.value([me]));
    when(() => repository.getCurrentUserMember(any()))
        .thenAnswer((_) async => me);
    final server = buildActiveServer(
      FakeAuthRepository(initialSession: testAuthResponse()),
      householdRepository: repository,
      pluginUnitRemoteDataSource: withUnits ? units : null,
    );
    server.container.registerFactory<SessionLease>(() => lease);
    when(() => cubit.activeServerScope)
        .thenReturn(FakeActiveServerScope(server));
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    final root = DependencyContainerImpl();
    addTearDown(root.dispose);
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit, rootContainer: root));
    await tester.pumpAndSettle();
    return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
        as GoRouter;
  }

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  final householdRow = find.byKey(HouseholdSettingsScreen.pluginsKey);
  final settingsRow = find.byKey(const Key('settings_plugins'));

  for (final (unit, above, row, title, pluginAt, settingsAt)
      in <(PluginUnit, String, Finder, String, String, String)>[
        (
          _home,
          AppRoutes.householdSettingsOf('hh_a'),
          householdRow,
          'Household plugins',
          AppRoutes.householdPluginOf('hh_a', _slug),
          AppRoutes.householdPluginSettingsOf('hh_a', _slug),
        ),
        (
          _user,
          AppRoutes.settings,
          settingsRow,
          'Your plugins',
          AppRoutes.settingsPluginOf(_slug),
          AppRoutes.settingsPluginSettingsOf(_slug),
        ),
      ]) {
    group('${unit.runtimeType}', () {
      testWidgets('the row opens the list, and the list a plugin, which '
          'switches on and opens its settings under its name', (tester) async {
        final router = await pumpApp(tester);
        router.go(above);
        await tester.pumpAndSettle();

        await press(tester, row);
        expect(find.widgetWithText(AppBar, title), findsOneWidget);

        await press(tester, find.text('S3 storage'));
        expect(router.state.uri.path, pluginAt);

        await press(tester, find.byKey(const Key('plugin_unit.switch_on')));
        expect(units.on, {unit});

        await press(tester, find.byKey(PluginUnitScreen.settingsKey));
        expect(router.state.uri.path, settingsAt);
        expect(find.byType(PluginSettingsScreen), findsOneWidget);
        expect(find.widgetWithText(AppBar, 'S3 storage'), findsOneWidget);
        expect(find.text('Bucket'), findsOneWidget);

        for (final beneath in [
          find.byType(PluginUnitScreen),
          find.byType(PluginUnitListScreen),
          row,
        ]) {
          router.pop();
          await tester.pumpAndSettle();
          expect(beneath, findsOneWidget);
        }
        // Nothing was asked for anyone else.
        expect({for (final (_, asked) in units.calls) asked}, {unit});
      });

      testWidgets("a deep link to a plugin's settings has its page and the "
          'list beneath, and goes by the slug', (tester) async {
        final router = await pumpApp(tester);

        router.go(settingsAt);
        await tester.pumpAndSettle();

        expect(find.byType(PluginSettingsScreen), findsOneWidget);
        expect(find.widgetWithText(AppBar, _slug), findsOneWidget);
        for (final beneath in [PluginUnitScreen, PluginUnitListScreen]) {
          router.pop();
          await tester.pumpAndSettle();
          expect(find.byType(beneath), findsOneWidget);
        }
      });

      testWidgets('each page is keyed by the server and the session', (
        tester,
      ) async {
        final router = await pumpApp(tester);

        for (final (location, page) in [
          (settingsAt, PluginSettingsScreen),
          (pluginAt, PluginUnitScreen),
          (Uri.parse(pluginAt).resolve('.').path, PluginUnitListScreen),
        ]) {
          router.go(location.replaceFirst(RegExp(r'/$'), ''));
          await tester.pumpAndSettle();

          expect(
            tester.widget(find.byType(page)).key,
            ValueKey((cubit.activeServerScope!.active!, lease)),
            reason: location,
          );
        }
      });

      testWidgets('a server with no client for it has no row, and its '
          'locations fall back', (tester) async {
        final router = await pumpApp(tester, withUnits: false);
        router.go(above);
        await tester.pumpAndSettle();
        expect(find.byType(NotYetAvailableScreen), findsNothing);
        expect(row, findsNothing);

        for (final location in [pluginAt, settingsAt]) {
          router.go(location);
          await tester.pumpAndSettle();
          expect(
            find.byType(NotYetAvailableScreen),
            findsOneWidget,
            reason: location,
          );
        }
      });
    });
  }

  testWidgets('a member has no Plugins row in the household, and still has '
      'their own', (tester) async {
    role = HouseholdRole.householdMember;
    final router = await pumpApp(tester);

    router.go(AppRoutes.householdSettingsOf('hh_a'));
    await tester.pumpAndSettle();
    expect(find.byType(HouseholdSettingsScreen), findsOneWidget);
    expect(householdRow, findsNothing);

    router.go(AppRoutes.settings);
    await tester.pumpAndSettle();
    expect(settingsRow, findsOneWidget);
  });
}
