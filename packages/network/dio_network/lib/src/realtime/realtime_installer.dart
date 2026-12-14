import 'package:dio_network/src/games/game_search_channel_impl.dart';
import 'package:dio_network/src/games/session_confirmed_game_search.dart';
import 'package:dio_network/src/realtime/live_topics_impl.dart';
import 'package:dio_network/src/realtime/realtime_connection_impl.dart';
import 'package:dio_network/src/realtime/realtime_endpoint.dart';
import 'package:dio_network/src/realtime/socket_manager.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/services.dart' show SessionRejectionSignal;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Registers the session's [RealtimeConnection] when a user session activates,
/// the [GameSearchStreamSource] that opens search channels on it (#473), and
/// the [LiveTopics] that follows live topics on its `live` namespace (#1127).
///
/// It lives in the user scope, so the connection is the session's: the
/// scope's teardown closes it, and the next sign-in, whoever signs in, opens
/// its own with its own credential. Nothing connects here. The first lease
/// does, which for search is a screen opening its channel. The source holds
/// nothing of its own to close.
///
/// [LiveTopics] is the session's too, built on the same connection, and
/// follows nothing until a feature does, which takes the first lease on
/// `live`. It is registered after the connection, which is the tidy order,
/// not a required one: the container disposes in reverse order, so the
/// scope's teardown closes [LiveTopics] first, which ends its subscriptions'
/// events and lets go of its lease while the connection is still open, and
/// then the connection. Either order ends cleanly, as the connection closing
/// ends the lease, and the service closes itself.
///
/// The [RealtimeEndpoint] comes from the server scope, which the network
/// installer of each platform fills (`registerServerNetwork`,
/// `registerServerNetworkWeb`), and is reached because the user-scope view
/// falls through to it. A server scope without one gets neither, and a
/// feature does what it does without a socket: search goes over REST.
///
/// The server scope's [SessionRejectionSignal], when it has one, is found the
/// same way and handed to the search source, so a socket's `auth:error`
/// reaches the same session re-read as a REST 401 (#484). [LiveTopics] gets it
/// too, for the same reason (#1127).
///
/// Its [SessionIdentityGuard], which only web has, is found the same way too.
/// With one, the source registered is a [SessionConfirmedGameSearchSource],
/// which asks it whose session this is before a search and before each of its
/// answers (#666). Without one, it is the bare [GameSearchStreamSourceImpl].
/// [LiveTopics] is handed the guard and the user as well, and asks before each
/// batch of subscribes (#1127).
///
/// It never throws or waits, so it may sit anywhere in an installer list.
class RealtimeInstaller implements UserScopeInstaller {
  const RealtimeInstaller({this._managerFactory = socketIoManager});

  /// Builds the connection's socket.io manager. A seam for tests.
  final SocketManagerFactory _managerFactory;

  static final BgeLogger _log = BgeLogger('bge.network.realtime');

  @override
  Future<void> install(
    DependencyContainer container,
    ScopedServer server,
    String userId,
  ) async {
    if (!container.isRegistered<RealtimeEndpoint>()) {
      _log.debug(
        'No realtime endpoint on this server; the session has no socket',
        context: {'serverId': server.serverId},
      );
      return;
    }

    final connection = RealtimeConnectionImpl(
      endpoint: container.get<RealtimeEndpoint>(),
      managerFactory: _managerFactory,
    );
    final sessionRejection = container.isRegistered<SessionRejectionSignal>()
        ? container.get<SessionRejectionSignal>()
        : null;
    final search = GameSearchStreamSourceImpl(
      connection,
      sessionRejection: sessionRejection,
    );
    final guard = container.isRegistered<SessionIdentityGuard>()
        ? container.get<SessionIdentityGuard>()
        : null;
    final liveTopics = LiveTopicsImpl(
      connection,
      sessionRejection: sessionRejection,
      guard: guard,
      userId: guard == null ? null : userId,
    );
    container
      ..registerSingleton<RealtimeConnection>(
        connection,
        dispose: (_) => connection.close(),
      )
      // After the connection, so the scope closes it first (#1127).
      ..registerSingleton<LiveTopics>(
        liveTopics,
        dispose: (_) => liveTopics.close(),
      )
      ..registerSingleton<GameSearchStreamSource>(
        guard == null
            ? search
            : SessionConfirmedGameSearchSource(
                inner: search,
                guard: guard,
                userId: userId,
              ),
      );
  }
}
