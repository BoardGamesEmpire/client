import 'dart:async';

import 'package:app_shell/src/home/sync/home_layout_hydration_status.dart';
import 'package:app_shell/src/home/sync/home_layout_hydrator.dart';
import 'package:app_shell/src/home/sync/home_layout_refresher.dart';
import 'package:app_shell/src/home/sync/home_layout_saver.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Starts a read of the user's home layout when a user session activates, and
/// registers what Home and the Customize page follow and ask it through
/// (#1371).
///
/// Shared by both composition roots, `buildNativeUserScopeInstallers` and
/// `buildWebUserScopeInstallers`. It is in this package because Home is.
///
/// It resolves the [HomeLayoutRepository] that `UserSessionScopeInstaller`
/// registers, and the [HomeLayoutRemoteDataSource] the network installer
/// registers per server, or on web the session's own from
/// `SessionRemotesInstaller` (#587). So it runs after those, and after
/// `SessionRehydratorInstaller`, whose registry it joins under
/// `'home_layout'`.
///
/// It registers:
///
/// - a [HomeLayoutHydrationStatus], which the pass drives;
/// - a [HomeLayoutRefresher], for a read on demand;
/// - a [HomeLayoutSaver], for a change's immediate send. It looks the
///   [SyncOperationSender] up as it sends, because `SyncSenderInstaller` runs
///   after this.
///
/// The pass is the shared `HydratePass`, so it is single-flighted and asks
/// whose session it is as the event hydrate's is (#432).
///
/// ## Nothing here may throw
///
/// A throw from [install] aborts activation, and the shell ends the session.
/// So the first read is **unawaited**, which also keeps the network off the
/// sign-in path, and without the repository or the client nothing is
/// registered: Home then reads the store alone, as it does offline.
class HomeLayoutHydrateInstaller implements UserScopeInstaller {
  /// [now] overrides the clock [staleAfter] is measured on. Production leaves
  /// it null, which is the device clock.
  const HomeLayoutHydrateInstaller({this.now});

  /// How long a read that landed stays current. The other hydrates' window,
  /// and the same guess. A read costs one request.
  static const Duration staleAfter = Duration(minutes: 5);

  static final BgeLogger _log = BgeLogger('bge.home_layout.hydrate.install');

  /// See the constructor. Null is the device clock.
  final DateTime Function()? now;

  @override
  Future<void> install(
    DependencyContainer container,
    ScopedServer server,
    String userId,
  ) async {
    if (!container.isRegistered<HomeLayoutRemoteDataSource>() ||
        !container.isRegistered<HomeLayoutRepository>()) {
      _log.debug(
        'No home layout client or store on this server; skipping hydrate',
        context: {'serverId': server.serverId},
      );
      return;
    }

    final guard = container.isRegistered<SessionIdentityGuard>()
        ? container.get<SessionIdentityGuard>()
        : null;

    final saver = HomeLayoutSaver(
      () => container.isRegistered<SyncOperationSender>()
          ? container.get<SyncOperationSender>()
          : null,
    );
    final hydrator = HomeLayoutHydrator(
      repository: container.get<HomeLayoutRepository>(),
      remote: container.get<HomeLayoutRemoteDataSource>(),
      send: saver.send,
      confirmSession: guard == null
          ? null
          : () async =>
                await guard.confirm(userId) == SessionConfirmation.confirmed,
    );

    final status = HomeLayoutHydrationStatus(now: now);
    final pass = HydratePass<HomeLayoutHydrateOutcome>(
      feature: 'Home layout',
      drain: hydrator.hydrate,
      status: status,
      failed: HomeLayoutHydrateOutcome.failed,
      userId: userId,
      logger: _log,
      guard: guard,
      context: {'serverId': server.serverId},
    )..registerRehydrate(container, 'home_layout', staleAfter: staleAfter);

    container
      ..registerSingleton<HomeLayoutHydrationStatus>(
        status,
        // A pass still in flight when the scope tears down reports into a
        // closed status, which drops it.
        dispose: (s) => s.close(),
      )
      ..registerSingleton<HomeLayoutRefresher>(
        HomeLayoutRefresher(pass.run, afterChange: pass.runAfterSettled),
      )
      ..registerSingleton<HomeLayoutSaver>(saver);

    // Unawaited, so the status is running before this returns, and Home, which
    // can be built before the pass's first turn, waits for a pass under way.
    unawaited(pass.run());
  }
}
