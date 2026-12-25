import 'package:flutter/widgets.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:game_collection/game_collection.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Builds the shelves the user added to Home (#1481), for one session.
///
/// It resolves what they read when it is made, and nothing later. A new source
/// or a shelf shown again can need another read after the user's services have
/// gone, as Home leaves (#456).
///
/// The shelves that ask the server for random games share their reads, by
/// source: see [RandomGamesDealer].
class AddedShelfBuilder {
  /// Resolves what the shelves of [container]'s session read.
  ///
  /// [connectivity] says when the server is worth asking, [gone] names each
  /// game found gone, and [onOpen] opens a cover's quick look, or is null
  /// where there is none to open.
  factory AddedShelfBuilder(
    DependencyContainer container, {
    required ConnectivityService? connectivity,
    required Stream<String> gone,
    required void Function(BuildContext context, GameQuickLookSeed seed)?
    onOpen,
  }) {
    T? resolve<T extends Object>() =>
        container.isRegistered<T>() ? container.get<T>() : null;
    final games = resolve<GamesRemoteDataSource>();
    final households = resolve<HouseholdRemoteDataSource>();
    final collection = resolve<GameCollectionRepository>();
    return AddedShelfBuilder._(
      games: games == null
          ? null
          : RandomGamesDealer((size) => games.fetchRandom(size: size)),
      households: households == null
          ? null
          : RandomGamesDealer(
              (size) async =>
                  (await households.fetchGamePoolSample(size: size)).games,
            ),
      collection: collection,
      hydration: resolve<GameCollectionHydrationStatus>(),
      connectivity: connectivity,
      gone: gone,
      onOpen: onOpen,
      // On native the remotes outlive a user, so a shelf is keyed on what the
      // session has of its own, where it has something: another user's session
      // is a new shelf. Not on this builder, which Home makes again within a
      // session, and which would then read every shelf again.
      key: ObjectKey(
        collection ?? resolve<GameRepository>() ?? games ?? households,
      ),
    );
  }

  AddedShelfBuilder._({
    required this._games,
    required this._households,
    required this._collection,
    required this._hydration,
    required this._connectivity,
    required this._gone,
    required this._onOpen,
    required this._key,
  });

  final RandomGamesDealer? _games;
  final RandomGamesDealer? _households;
  final GameCollectionRepository? _collection;
  final GameCollectionHydrationStatus? _hydration;
  final ConnectivityService? _connectivity;
  final Stream<String> _gone;
  final void Function(BuildContext context, GameQuickLookSeed seed)? _onOpen;
  final Key _key;

  /// What a shelf may show for [container]'s session: each source whose
  /// games it can read.
  static Set<HomeShelfSource> sourcesOf(DependencyContainer container) => {
    if (container.isRegistered<GamesRemoteDataSource>())
      HomeShelfSource.serverRandom,
    if (container.isRegistered<HouseholdRemoteDataSource>())
      HomeShelfSource.householdsRandom,
    if (container.isRegistered<GameCollectionRepository>())
      for (final source in HomeShelfSource.values)
        if (source.readsCollection) source,
  };

  /// The shelf [entry] places, whose source is one of [sourcesOf]'s.
  Widget build(HomeLayoutEntry entry) => AddedShelfSection(
    key: _key,
    id: entry.id,
    settings: HomeShelfSettings.parse(entry.settings),
    create: _read,
    onOpen: _onOpen,
  );

  AddedShelfCubit _read(HomeShelfSettings settings, Set<String> goneIds) =>
      switch (settings.source!) {
        HomeShelfSource.serverRandom => _ask(_games!, settings, goneIds),
        HomeShelfSource.householdsRandom => _ask(
          _households!,
          settings,
          goneIds,
        ),
        HomeShelfSource.collectionRecent ||
        HomeShelfSource.collectionRandom ||
        HomeShelfSource.collectionUnrated ||
        HomeShelfSource.collectionTopRated => CollectionShelfCubit(
          collection: _collection!,
          settings: settings,
          // A watch for each cubit: one can be listened to once.
          confirmed: _hydration?.watch().map(
            (hydration) => hydration.everConfirmed,
          ),
          gone: _gone,
          goneIds: goneIds,
        ),
      };

  ServerShelfCubit _ask(
    RandomGamesDealer dealer,
    HomeShelfSettings settings,
    Set<String> goneIds,
  ) => ServerShelfCubit(
    read: () => dealer.deal(settings.count),
    connectivity: _connectivity,
    gone: _gone,
    goneIds: goneIds,
  );
}
