import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/bloc/game_import_bloc.dart';
import 'package:game_catalog/src/bloc/game_import_state.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:game_catalog/src/picks/import_picks_state.dart';
import 'package:game_catalog/src/widgets/catalog_fold_section.dart';
import 'package:game_catalog/src/widgets/game_import_progress.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A section for each game of [group] (#1047), in order: its title, folding
/// over its import's [GameImportProgress].
///
/// With more than [sectionsOpenUpTo] games the sections start folded. A
/// folded section says under its title where its import stands. An unfolded
/// one says nothing there, its status being right under it.
///
/// Every progress is quiet and stays where it is: the host's summary of the
/// group is what is heard and seen (see `GameImportGroupFooter`). None opens
/// its game by itself, there being no one page to open, and none offers Check
/// again, which the summary offers for them all. While the games can only be
/// sent again all together ([GameImportGroupState.resendsAll]), none offers
/// Try again either.
class GameImportGroupSections extends StatefulWidget {
  const GameImportGroupSections({
    required this.group,
    required this.onOpen,
    this.inset,
    super.key,
  });

  /// The imports listed. The host owns and closes it.
  final GameImportGroup group;

  /// Opens a game an import made, by its id. Null opens nothing, and no game
  /// offers Open.
  final void Function(BuildContext context, String gameId)? onOpen;

  /// How far each progress is inset from the sides, or null for
  /// [BgeTokens.spaceMd], which sets it under its heading's title where the
  /// sections span their box. A host whose scroll view insets them already
  /// passes 0.
  final double? inset;

  /// The section of the game [key], heading and all.
  static Key sectionKey(ImportGameKey key) =>
      Key('import_group.section.${key.gatewayId}.${key.externalId}');

  @override
  State<GameImportGroupSections> createState() =>
      _GameImportGroupSectionsState();
}

class _GameImportGroupSectionsState extends State<GameImportGroupSections> {
  /// The games whose sections are folded.
  late Set<ImportGameKey> _folded = _foldedAtFirst();

  Set<ImportGameKey> _foldedAtFirst() {
    final games = widget.group.games;
    if (games.length <= sectionsOpenUpTo) return {};
    return {for (final grouped in games) _keyOf(grouped)};
  }

  static ImportGameKey _keyOf(GroupedGame grouped) => (
    gatewayId: grouped.game.gatewayId,
    externalId: grouped.game.externalId,
  );

  @override
  void didUpdateWidget(GameImportGroupSections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.group, oldWidget.group)) _folded = _foldedAtFirst();
  }

  void _setFolded(ImportGameKey key, {required bool folded}) => setState(() {
    if (folded) {
      _folded.add(key);
    } else {
      _folded.remove(key);
    }
  });

  @override
  Widget build(BuildContext context) =>
      BlocSelector<GameImportGroup, GameImportGroupState, bool>(
        bloc: widget.group,
        selector: (state) => state.resendsAll,
        builder: (context, resendsAll) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final grouped in widget.group.games)
              KeyedSubtree(
                key: GameImportGroupSections.sectionKey(_keyOf(grouped)),
                child: _section(
                  context,
                  grouped,
                  offersTryAgain: !resendsAll,
                ),
              ),
          ],
        ),
      );

  Widget _section(
    BuildContext context,
    GroupedGame grouped, {
    required bool offersTryAgain,
  }) {
    final l10n = GameCatalogLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final key = _keyOf(grouped);
    final folded = _folded.contains(key);

    return BlocProvider<GameImportBloc>.value(
      value: widget.group.blocOf(key),
      child: BlocBuilder<GameImportBloc, GameImportState>(
        builder: (context, state) => CatalogFoldSection(
          title: grouped.title,
          subtitle: folded ? _stage(l10n, state) : null,
          folded: folded,
          onFoldedChanged: (value) => _setFolded(key, folded: value),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              widget.inset ?? tokens.spaceMd,
              0,
              widget.inset ?? tokens.spaceMd,
              tokens.spaceMd,
            ),
            child: GameImportProgress(
              requestedTitle: grouped.title,
              // The game's own, so an External ID that two DataGateways
              // share names each one's game rightly.
              titlesByExternalId: grouped.titlesByExternalId,
              // Folding takes the progress down, with its import still
              // running.
              press: widget.group.pressOf(key),
              announce: false,
              reveal: false,
              openWhenImported: false,
              offersCheckAgain: false,
              offersTryAgain: offersTryAgain,
              onImported: widget.onOpen,
            ),
          ),
        ),
      ),
    );
  }

  /// Where the import in [state] stands, in a word or two.
  static String _stage(
    GameCatalogLocalizations l10n,
    GameImportState state,
  ) => switch (state) {
    // Too large is never drawn: the host goes back to choosing.
    GameImportStarting() ||
    GameImportTooLarge() ||
    GameImportInProgress(running: false) => l10n.catalogImportJobWaiting,
    GameImportInProgress() => l10n.catalogImportJobImporting,
    GameImportCompleted() => l10n.catalogImportJobImported,
    GameImportPartlyCompleted() => l10n.catalogImportStagePartly,
    GameImportStillRunning() => l10n.catalogImportStageStillRunning,
    GameImportFailed(failure: GameImportFailure.cancelled) =>
      l10n.catalogImportJobCancelled,
    GameImportFailed() => l10n.catalogImportJobFailed,
  };
}
