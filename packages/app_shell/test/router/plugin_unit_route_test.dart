import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:models/domain.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    implements AppBootstrapCubit {}

const _household = PluginHouseholdUnit('hh 1');
const _user = PluginUserUnit();

/// The plugin pages of a household, beneath its settings, and of the user,
/// beneath theirs (#801, #1241): each unit's list, one plugin's page beneath
/// it, and the plugin's settings beneath that.
void main() {
  late _MockAppBootstrapCubit cubit;

  /// What each page was built for, in order.
  late List<(String, PluginUnit, String?, String?)> built;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    built = [];
  });

  Widget page(String name) => Scaffold(body: Text(name));

  Future<GoRouter> pumpRouter(
    WidgetTester tester, {
    PluginUnitListScreenBuilder? list,
    PluginUnitScreenBuilder? plugin,
    PluginUnitSettingsScreenBuilder? settings,
  }) async {
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    final listenable = BootstrapStreamListenable(cubit.stream);
    final router = buildAppRouter(
      bootstrapCubit: cubit,
      refreshListenable: listenable,
      settingsBuilder: (_) => page('your settings'),
      householdSettingsBuilder: (_, _) => page('household settings'),
      pluginUnitListBuilder: list,
      pluginUnitBuilder: plugin,
      pluginUnitSettingsBuilder: settings,
    );
    addTearDown(() {
      router.dispose();
      listenable.dispose();
    });
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
      ),
    );
    await tester.pump();
    return router;
  }

  Future<GoRouter> pumpAll(WidgetTester tester) => pumpRouter(
    tester,
    list: (_, unit) {
      built.add(('list', unit, null, null));
      return page('list');
    },
    plugin: (_, unit, slug) {
      built.add(('plugin', unit, slug, null));
      return page('plugin');
    },
    settings: (_, unit, slug, name) {
      built.add(('settings', unit, slug, name));
      return page('settings');
    },
  );

  test("the locations, each beneath its unit's settings", () {
    expect(
      AppRoutes.householdPluginsOf('hh_1'),
      '/household/hh_1/settings/plugins',
    );
    expect(
      AppRoutes.householdPluginOf('hh_1', 'alice.s3-storage'),
      '/household/hh_1/settings/plugins/alice.s3-storage',
    );
    expect(
      AppRoutes.householdPluginSettingsOf('hh_1', 'alice.s3-storage'),
      '/household/hh_1/settings/plugins/alice.s3-storage/settings',
    );
    expect(AppRoutes.settingsPlugins, '/settings/plugins');
    expect(
      AppRoutes.settingsPluginOf('alice.s3-storage'),
      '/settings/plugins/alice.s3-storage',
    );
    expect(
      AppRoutes.settingsPluginSettingsOf('alice.s3-storage'),
      '/settings/plugins/alice.s3-storage/settings',
    );
    // A reserved character in either id is encoded, never a segment of its
    // own.
    expect(
      AppRoutes.householdPluginSettingsOf('hh/1', 'a b/c?d'),
      '/household/hh%2F1/settings/plugins/a%20b%2Fc%3Fd/settings',
    );
    expect(
      AppRoutes.settingsPluginOf('a b/c?d'),
      '/settings/plugins/a%20b%2Fc%3Fd',
    );
  });

  for (final (unit, above, listAt, pluginOf, settingsOf)
      in <
        (
          PluginUnit,
          String,
          String,
          String Function(String),
          String Function(String),
        )
      >[
        (
          _household,
          'household settings',
          AppRoutes.householdPluginsOf('hh 1'),
          (slug) => AppRoutes.householdPluginOf('hh 1', slug),
          (slug) => AppRoutes.householdPluginSettingsOf('hh 1', slug),
        ),
        (
          _user,
          'your settings',
          AppRoutes.settingsPlugins,
          AppRoutes.settingsPluginOf,
          AppRoutes.settingsPluginSettingsOf,
        ),
      ]) {
    group('${unit.runtimeType}', () {
      for (final slug in [
        'alice.s3-storage',
        // 104 characters, the longest a slug is.
        '${'a' * 39}.${'b' * 64}',
        'a b/c?d#e%f',
        'settings',
      ]) {
        testWidgets("a deep link to $slug's settings builds its page, the "
            'list and the settings beneath, and hands each the slug', (
          tester,
        ) async {
          final router = await pumpAll(tester);

          router.go(settingsOf(slug));
          await tester.pumpAndSettle();
          expect(find.text('settings'), findsOneWidget);
          expect(
            built.toSet(),
            {
              ('list', unit, null, null),
              ('plugin', unit, slug, null),
              ('settings', unit, slug, null),
            },
          );

          for (final beneath in ['plugin', 'list', above]) {
            router.pop();
            await tester.pumpAndSettle();
            expect(find.text(beneath), findsOneWidget);
          }
        });
      }

      testWidgets('a deep link to a plugin has the list beneath', (
        tester,
      ) async {
        final router = await pumpAll(tester);

        router.go(pluginOf('alice.s3-storage'));
        await tester.pumpAndSettle();
        expect(find.text('plugin'), findsOneWidget);
        expect(built, contains(('plugin', unit, 'alice.s3-storage', null)));

        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('list'), findsOneWidget);
      });

      testWidgets("a plugin's settings are handed the name they were pushed "
          'with', (tester) async {
        final router = await pumpAll(tester);

        unawaited(
          router.push<void>(
            settingsOf('alice.s3-storage'),
            extra: 'S3 storage',
          ),
        );
        await tester.pumpAndSettle();

        expect(
          built,
          contains(('settings', unit, 'alice.s3-storage', 'S3 storage')),
        );
      });

      for (final (name, location) in [
        ('the list', listAt),
        ('a plugin', pluginOf('alice.s3-storage')),
        ("a plugin's settings", settingsOf('alice.s3-storage')),
      ]) {
        for (final (how, answersNull) in [
          ('with no builder', false),
          ('when the builder answers null', true),
        ]) {
          testWidgets('$name falls back to NotYetAvailableScreen $how', (
            tester,
          ) async {
            final router = await pumpRouter(
              tester,
              list: answersNull ? (_, _) => null : null,
              plugin: answersNull ? (_, _, _) => null : null,
              settings: answersNull ? (_, _, _, _) => null : null,
            );

            router.go(location);
            await tester.pumpAndSettle();

            expect(find.byType(NotYetAvailableScreen), findsOneWidget);
          });
        }
      }
    });
  }
}
