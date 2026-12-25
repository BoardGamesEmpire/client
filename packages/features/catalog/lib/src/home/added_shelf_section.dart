import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/home/added_shelf_name.dart';
import 'package:game_catalog/src/home/added_shelf_state.dart';
import 'package:game_catalog/src/home/reshuffle_action.dart';
import 'package:game_catalog/src/home/shelf_failed.dart';
import 'package:game_catalog/src/home/shelf_loading.dart';
import 'package:game_catalog/src/quick_look/game_quick_look_seed.dart';
import 'package:game_catalog/src/widgets/catalog_facts.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

/// The home page's row for a shelf the user added (#1481).
///
/// Its heading stays in every state, and a shelf with nothing to show says why:
/// the user asked for it, so one that vanished would look like a fault. It
/// never shows another source's games in their place.
///
/// The cubit [create] makes lives as long as the section does with the same
/// games to read. A new title keeps it, and a new source, count or narrowing
/// makes another, which reads at once. Games found gone stay down across it. A
/// shelf of random games has [ReshuffleAction] while it has games up.
///
/// A state can take away the control that has focus: a retry that is answered
/// takes its button, and so does a reshuffle that finds no games. Focus then
/// goes to the message that says why there are none, or with no such message to
/// the heading, so that it doesn't fall to the page, and the next Tab goes on
/// from there. Neither does anything on a second Enter.
///
/// Every key carries [id], so two added shelves on one page are told apart.
class AddedShelfSection extends StatefulWidget {
  const AddedShelfSection({
    required this.id,
    required this.settings,
    required this.create,
    this.onOpen,
    super.key,
  });

  /// Key on the heading's text.
  static Key headingKey(String id) => Key('catalog.added_shelf_heading_$id');

  /// Key on the reshuffle button.
  static Key reshuffleKey(String id) =>
      Key('catalog.added_shelf_reshuffle_$id');

  /// Key on the spinner.
  static Key loadingKey(String id) => Key('catalog.added_shelf_loading_$id');

  /// Key on the text saying why there are no games.
  static Key messageKey(String id) => Key('catalog.added_shelf_message_$id');

  /// Key on the retry button.
  static Key retryKey(String id) => Key('catalog.added_shelf_retry_$id');

  /// Key on a game's cover.
  static Key coverKey(String id, String gameId) =>
      Key('catalog.added_shelf_cover_${id}_$gameId');

  /// The layout entry's id.
  final String id;

  /// The entry's settings. With no source the section draws nothing.
  final HomeShelfSettings settings;

  /// Makes the cubit that reads what [settings] say. It leaves out the games
  /// in `goneIds`, and adds to them each one it hears is gone.
  final AddedShelfCubit Function(
    HomeShelfSettings settings,
    Set<String> goneIds,
  )
  create;

  /// Opens one game's quick look from its cover, or null where there is
  /// nowhere to open it (#707).
  final void Function(BuildContext context, GameQuickLookSeed seed)? onOpen;

  @override
  State<AddedShelfSection> createState() => _AddedShelfSectionState();
}

class _AddedShelfSectionState extends State<AddedShelfSection> {
  /// The games found gone since the section was made. Kept here because new
  /// settings are a new cubit, and the user's collection still holds a game of
  /// theirs that was found gone.
  final Set<String> _goneIds = {};

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final source = settings.source;
    if (source == null) return const SizedBox.shrink();
    return BlocProvider<AddedShelfCubit>(
      // What is read, and nothing else.
      key: ValueKey((
        source,
        settings.count,
        settings.players,
        settings.maxMinutes,
      )),
      // Not lazy, so that the first read doesn't wait on a first reader.
      lazy: false,
      create: (_) => widget.create(settings, _goneIds),
      child: _Section(
        id: widget.id,
        source: source,
        settings: settings,
        onOpen: widget.onOpen,
      ),
    );
  }
}

class _Section extends StatefulWidget {
  const _Section({
    required this.id,
    required this.source,
    required this.settings,
    required this.onOpen,
  });

  final String id;
  final HomeShelfSource source;
  final HomeShelfSettings settings;
  final void Function(BuildContext context, GameQuickLookSeed seed)? onOpen;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  /// Around the shelf, to know whether focus is on anything in it. It takes
  /// none itself.
  final FocusNode _inShelf = FocusNode(
    debugLabel: 'added shelf',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// On the heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: 'added shelf heading',
    skipTraversal: true,
  );

  /// On the message saying why there are no games, which takes focus only
  /// when sent there.
  final FocusNode _why = FocusNode(debugLabel: 'added shelf message');

  String get id => widget.id;

  HomeShelfSource get source => widget.source;

  @override
  void dispose() {
    _inShelf.dispose();
    _heading.dispose();
    _why.dispose();
    super.dispose();
  }

  /// Hands focus on if the state just heard takes away the control in the
  /// shelf that has it. Runs before the frame that does so.
  void _keepFocus(BuildContext context, AddedShelfState state) {
    if (!_inShelf.hasFocus) return;
    handFocusOnAfterFrame(
      context,
      to: () => nodeIsBuilt(_why) ? _why : _heading,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AddedShelfCubit>();
    final l10n = GameCatalogLocalizations.of(context);
    final onOpen = widget.onOpen;

    return ReadAgainWhenUncovered(
      onUncovered: cubit.uncovered,
      child: BlocConsumer<AddedShelfCubit, AddedShelfState>(
        listener: _keepFocus,
        builder: (context, state) => switch (state) {
          AddedShelfLoading() => _shelf(
            context,
            placeholder: ShelfLoading(key: AddedShelfSection.loadingKey(id)),
          ),
          AddedShelfRefused() => _shelf(
            context,
            placeholder: _message(context, l10n.catalogShelfRefused),
          ),
          AddedShelfEmpty(:final reason) => _shelf(
            context,
            placeholder: _message(context, _whyEmpty(l10n, reason)),
          ),
          AddedShelfFailed(:final retrying) => _shelf(
            context,
            placeholder: ShelfFailed(
              message: source.readsCollection
                  ? l10n.catalogShelfFailedCollection
                  : l10n.catalogShelfFailed,
              messageKey: AddedShelfSection.messageKey(id),
              retryKey: AddedShelfSection.retryKey(id),
              retrying: retrying,
              onRetry: cubit.retry,
            ),
          ),
          AddedShelfReady(
            :final games,
            :final draw,
            :final drawing,
            :final offlineKept,
          ) =>
            _shelf(
              context,
              actions: [
                if (source.isRandom)
                  ReshuffleAction(
                    buttonKey: AddedShelfSection.reshuffleKey(id),
                    draw: draw,
                    drawing: drawing,
                    drawnMessage: l10n.catalogReshuffled,
                    onPressed: cubit.reshuffle,
                  ),
              ],
              note: offlineKept > 0
                  ? ReshuffleOfflineNote(offlineKept: offlineKept)
                  : null,
              resetToken: draw,
              children: [
                for (final game in games)
                  BgeCoverTile(
                    key: AddedShelfSection.coverKey(id, game.id),
                    label: gameTitle(l10n, game.title, game.subtitle),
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

  String _whyEmpty(
    GameCatalogLocalizations l10n,
    AddedShelfEmptyReason reason,
  ) => switch (reason) {
    AddedShelfEmptyReason.noGames => switch (source) {
      HomeShelfSource.serverRandom => l10n.catalogShelfNoGamesServer,
      HomeShelfSource.householdsRandom => l10n.catalogShelfNoGamesHouseholds,
      HomeShelfSource.collectionRecent ||
      HomeShelfSource.collectionRandom ||
      HomeShelfSource.collectionUnrated ||
      HomeShelfSource.collectionTopRated => l10n.catalogShelfNoGamesCollection,
    },
    AddedShelfEmptyReason.notSynced => l10n.catalogShelfNotSynced,
    AddedShelfEmptyReason.nothingFits => l10n.catalogShelfNothingFits,
    AddedShelfEmptyReason.allRated => l10n.catalogShelfAllRated,
    AddedShelfEmptyReason.noneRated => l10n.catalogShelfNoneRated,
  };

  /// Why there are no games, announced as it takes the spinner's place. A new
  /// reason is a new node, so that it is announced too.
  Widget _message(BuildContext context, String message) => KeyedSubtree(
    key: ValueKey(message),
    child: Semantics(
      container: true,
      liveRegion: true,
      child: Focus(
        focusNode: _why,
        skipTraversal: true,
        child: Text(
          message,
          key: AddedShelfSection.messageKey(id),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    ),
  );

  /// The same [BgeShelf] in every state, so that its header keeps its
  /// elements, and any focus, as what is under it changes.
  Widget _shelf(
    BuildContext context, {
    List<Widget> actions = const [],
    List<Widget> children = const [],
    Widget? placeholder,
    Widget? note,
    Object? resetToken,
  }) {
    final l10n = GameCatalogLocalizations.of(context);
    return Focus(
      focusNode: _inShelf,
      includeSemantics: false,
      child: BgeShelf(
        // Named, since the section draws nothing with no source.
        heading: addedShelfName(l10n, widget.settings)!,
        headingKey: AddedShelfSection.headingKey(id),
        headingFocus: _heading,
        previousLabel: l10n.catalogShelfPrevious,
        nextLabel: l10n.catalogShelfNext,
        actions: actions,
        placeholder: placeholder,
        note: note,
        resetToken: resetToken,
        children: children,
      ),
    );
  }
}
