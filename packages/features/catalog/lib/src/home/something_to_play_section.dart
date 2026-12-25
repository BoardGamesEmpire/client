import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/home/reshuffle_action.dart';
import 'package:game_catalog/src/home/shelf_loading.dart';
import 'package:game_catalog/src/home/something_to_play_cubit.dart';
import 'package:game_catalog/src/quick_look/game_quick_look_seed.dart';
import 'package:game_catalog/src/widgets/catalog_facts.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

/// The home page's "Something to play" row (#616): a random pick of games from
/// the households the user is in and their own collection, or the server's when
/// those have none. See [SomethingToPlayCubit] for what is drawn and when.
///
/// ## A cover opens a quick look
///
/// A cover is the game's picture alone, and a tap on it opens the game's quick
/// look over home rather than its page (#707): the facts come to the user, who
/// stays where they were. The row holds summaries, with a title and pictures
/// and no more, so [onOpen] gets a seed of those, and the quick look reads the
/// rest. Where the quick look opens, and what opens from it, is the host's:
/// the section does no routing.
///
/// ## Reshuffle
///
/// Draws again. It stays enabled and stays the same widget while the draw runs,
/// because a button that goes disabled drops the focus it holds (#607), and a
/// second press starts a newer draw. It shows a spinner meanwhile. The old
/// rows stay up until the answer lands, when the row returns to its start and
/// a screen reader hears that there are new games: see [ReshuffleAction].
///
/// A press that finds nothing because it couldn't ask leaves the rows as they
/// were. Where that is because the app is offline, a note says so, each time,
/// until a draw lands or the connection returns: see [ReshuffleOfflineNote].
///
/// With nothing to show the section draws nothing, heading included. A
/// reshuffle comes to that only when the server says it has no games and the
/// user has none of their own. That takes the button down with it, and its
/// focus falls back to the route, whose first control is the next Tab's stop.
///
/// The cubit is created with the section, and lives as long as it does with
/// one [count]. When the section is uncovered it draws again only if there is
/// nothing up, as the server may have been filled meanwhile, or the first
/// draw may have failed with nothing else to try it again. With rows up it
/// doesn't, so that the pick stays as the user left it. With none up, nothing
/// can change under them: see [SomethingToPlayCubit.drawIfNothing].
///
/// A new [count] starts over with no rows to keep. So for a user with no games
/// of their own who changes it while offline, the section draws nothing until
/// the connection returns. Games found gone stay down across it.
class SomethingToPlaySection extends StatefulWidget {
  const SomethingToPlaySection({
    required this.remote,
    this.pool,
    this.collection,
    this.households,
    this.connectivity,
    this.gone,
    this.onOpen,
    this.count = HomeShelfSettings.defaultCount,
    super.key,
  });

  /// Key on the heading's text.
  static const Key headingKey = Key('catalog.something_to_play_heading');

  /// Key on the reshuffle button.
  static const Key reshuffleKey = Key('catalog.something_to_play_reshuffle');

  /// Key on the spinner.
  static const Key loadingKey = Key('catalog.something_to_play_loading');

  /// Per-game key: `catalog.something_to_play_cover_<gameId>`.
  static Key coverKey(String gameId) =>
      Key('catalog.something_to_play_cover_$gameId');

  /// Reads the server's random games.
  final GamesRemoteDataSource remote;

  /// Reads a sample of the games the user's households share. Null asks for
  /// none, and isn't counted as a read that was missed.
  final HouseholdRemoteDataSource? pool;

  /// The user's own games, saved on this device. Null is none.
  final GameCollectionRepository? collection;

  /// Gives the stream of the user's households, whose filling up after a draw
  /// of the server's random games is worth a new draw. Read once, when the
  /// section is created. Null, or a null stream, never triggers one.
  final Stream<List<Household>>? Function()? households;

  /// Says when the server is worth asking again. Null reads as connected.
  final ConnectivityService? connectivity;

  /// Ids of games found gone, wherever they were found. A game named here
  /// comes down, and stays down.
  final Stream<String>? gone;

  /// Opens one game's quick look from its cover, given what the row holds of
  /// it (#707), or null where there is nowhere to open it.
  final void Function(BuildContext context, GameQuickLookSeed seed)? onOpen;

  /// How many games the row shows (#1480). A new count is a new cubit, which
  /// draws at once.
  final int count;

  @override
  State<SomethingToPlaySection> createState() => _SomethingToPlaySectionState();
}

class _SomethingToPlaySectionState extends State<SomethingToPlaySection> {
  /// The games found gone since the section was made. Kept here because a new
  /// count is a new cubit, and the user's collection still holds a game of
  /// theirs that was found gone.
  final Set<String> _goneIds = {};

  @override
  Widget build(BuildContext context) {
    return BlocProvider<SomethingToPlayCubit>(
      key: ValueKey(widget.count),
      // Not lazy, so that the first draw doesn't wait on a first reader.
      lazy: false,
      create: (_) => SomethingToPlayCubit(
        count: widget.count,
        remote: widget.remote,
        pool: widget.pool,
        collection: widget.collection,
        households: widget.households?.call(),
        connectivity: widget.connectivity,
        gone: widget.gone,
        goneIds: _goneIds,
      ),
      child: _Section(onOpen: widget.onOpen),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.onOpen});

  final void Function(BuildContext context, GameQuickLookSeed seed)? onOpen;

  @override
  Widget build(BuildContext context) {
    final onOpen = this.onOpen;
    return ReadAgainWhenUncovered(
      onUncovered: context.read<SomethingToPlayCubit>().drawIfNothing,
      child: BlocBuilder<SomethingToPlayCubit, SomethingToPlayState>(
        builder: (context, state) => switch (state) {
          SomethingToPlayNothing() => const SizedBox.shrink(),
          SomethingToPlayLoading() => _shelf(
            context,
            placeholder: const ShelfLoading(
              key: SomethingToPlaySection.loadingKey,
            ),
          ),
          SomethingToPlayReady(
            :final games,
            :final draw,
            :final drawing,
            :final offlineKept,
          ) =>
            _shelf(
              context,
              actions: [
                ReshuffleAction(
                  buttonKey: SomethingToPlaySection.reshuffleKey,
                  draw: draw,
                  drawing: drawing,
                  drawnMessage: GameCatalogLocalizations.of(
                    context,
                  ).catalogReshuffled,
                  onPressed: context.read<SomethingToPlayCubit>().reshuffle,
                ),
              ],
              note: offlineKept > 0
                  ? ReshuffleOfflineNote(offlineKept: offlineKept)
                  : null,
              resetToken: draw,
              children: [
                for (final game in games)
                  BgeCoverTile(
                    key: SomethingToPlaySection.coverKey(game.id),
                    label: gameTitle(
                      GameCatalogLocalizations.of(context),
                      game.title,
                      game.subtitle,
                    ),
                    imageUrl: game.thumbnail,
                    onTap: onOpen == null
                        ? null
                        : () => onOpen(
                            context,
                            GameQuickLookSeed.fromSummary(game),
                          ),
                  ),
              ],
            ),
        },
      ),
    );
  }

  Widget _shelf(
    BuildContext context, {
    List<Widget> actions = const [],
    List<Widget> children = const [],
    Widget? placeholder,
    Widget? note,
    Object? resetToken,
  }) {
    final l10n = GameCatalogLocalizations.of(context);
    return BgeShelf(
      heading: l10n.catalogSomethingToPlayHeading,
      headingKey: SomethingToPlaySection.headingKey,
      previousLabel: l10n.catalogShelfPrevious,
      nextLabel: l10n.catalogShelfNext,
      actions: actions,
      placeholder: placeholder,
      note: note,
      resetToken: resetToken,
      children: children,
    );
  }
}
