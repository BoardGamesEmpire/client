import 'package:app_shell/app_shell.dart';
import 'package:di/di.dart';
import 'package:drift_storage/drift_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_platform/native_platform.dart';

/// Native's user-scope list holds the home layout hydrate installer (#1371),
/// in an order its dependencies make load-bearing.
///
/// The installer's own behaviour is tested where it lives
/// (`packages/app_shell/test/home/sync/home_layout_hydrate_installer_test.dart`).
/// What stays here is the part about *this* composition root. The web list has
/// its own equivalent in
/// `packages/platform/web/test/web_user_scope_installers_test.dart`.
void main() {
  test('the list holds the home layout hydrate installer once', () {
    expect(
      buildNativeUserScopeInstallers().whereType<HomeLayoutHydrateInstaller>(),
      hasLength(1),
    );
  });

  test('it runs after the installers registering the repository it resolves '
      'and the rehydrator it registers with', () {
    final installers = buildNativeUserScopeInstallers();

    final rehydrator = installers.indexWhere(
      (i) => i is SessionRehydratorInstaller,
    );
    final storage = installers.indexWhere(
      (i) => i is UserSessionScopeInstaller,
    );
    final hydrate = installers.indexWhere(
      (i) => i is HomeLayoutHydrateInstaller,
    );

    expect(rehydrator, isNonNegative);
    expect(storage, isNonNegative);
    expect(hydrate, greaterThan(rehydrator));
    expect(hydrate, greaterThan(storage));
  });
}
