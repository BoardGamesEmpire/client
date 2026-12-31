import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/widgets/catalog_facts.dart';
import 'package:game_filters/game_filters.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';

/// The Select all and the game rows of one checklist of games to import: a
/// DataGateway's group of expansions (#713) and a family's games (#1047).
///
/// Its host holds the ticks, by External ID, and says which rows can be
/// ticked. Select all ticks or clears the rows listed, and is partly ticked
/// while only some of those that can be are.
class ImportChecklistRows extends StatelessWidget {
  const ImportChecklistRows({
    required this.idPrefix,
    required this.selectAllKey,
    required this.rowKey,
    required this.hits,
    required this.ticked,
    required this.isTickable,
    required this.onToggle,
    required this.onSetAll,
    required this.selectAllLabel,
    this.selectAllSpoken,
    this.rowFocusNode,
    super.key,
  });

  /// What tells this list's rows from another's.
  final String idPrefix;

  /// The key on the Select all tile.
  final Key selectAllKey;

  /// The key on the tile of the game with an External ID.
  final Key Function(String externalId) rowKey;

  /// The games listed, in order.
  final List<GameSearchHit> hits;

  /// The External IDs ticked, which may name games listed elsewhere.
  final Set<String> ticked;

  /// Whether a row can be ticked.
  final bool Function(GameSearchHit hit) isTickable;

  /// Ticks or unticks the game with an External ID.
  final ValueChanged<String> onToggle;

  /// Ticks every row that can be, or clears them.
  final ValueChanged<bool> onSetAll;

  /// What Select all draws.
  final String selectAllLabel;

  /// What a screen reader says for it, where it differs: which games it
  /// ticks, where several lists share a screen.
  final String? selectAllSpoken;

  /// The focus node of a row the host moves focus to, or null for a node the
  /// row keeps.
  final FocusNode? Function(String externalId)? rowFocusNode;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final filterL10n = GameFiltersLocalizations.of(context);
    final tickable = hits.where(isTickable).length;
    final count = hits
        .where((hit) => isTickable(hit) && ticked.contains(hit.externalId))
        .length;
    final all = tickable > 0 && count == tickable;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Ringed on keyboard focus (#758). Each ring is keyed as its tile is:
        // it keeps the row's focus node, so it must stay with its list and
        // its game as the lists and their games change.
        BgeRowFocusRing(
          key: ValueKey('ring.select-all.$idPrefix'),
          builder: (context, row) => CheckboxListTile(
            key: selectAllKey,
            focusNode: row.focusNode,
            onFocusChange: row.onFocusChange,
            controlAffinity: ListTileControlAffinity.leading,
            tristate: true,
            value: all ? true : (count == 0 ? false : null),
            // With nothing to tick it stays, disabled (STYLE_GUIDE §5).
            onChanged: tickable == 0 ? null : (_) => onSetAll(!all),
            title: Text(selectAllLabel, semanticsLabel: selectAllSpoken),
          ),
        ),
        for (final hit in hits)
          BgeRowFocusRing(
            key: ValueKey('ring.$idPrefix.${hit.externalId}'),
            focusNode: rowFocusNode?.call(hit.externalId),
            builder: (context, row) => CheckboxListTile(
              key: rowKey(hit.externalId),
              focusNode: row.focusNode,
              onFocusChange: row.onFocusChange,
              controlAffinity: ListTileControlAffinity.leading,
              value: ticked.contains(hit.externalId),
              // A game the server holds is informational: it was never
              // available to tick, so nothing is disabled mid-interaction.
              onChanged: isTickable(hit)
                  ? (_) => onToggle(hit.externalId)
                  : null,
              title: Text(hit.title),
              subtitle: _subtitle(l10n, filterL10n, hit),
            ),
          ),
      ],
    );
  }

  static Widget? _subtitle(
    GameCatalogLocalizations l10n,
    GameFiltersLocalizations filterL10n,
    GameSearchHit hit,
  ) {
    final facts = [
      ...rowFacts(
        filterL10n,
        year: hit.yearPublished,
        minPlayers: hit.minPlayers,
        maxPlayers: hit.maxPlayers,
        gameType: hit.gameType,
        contentType: hit.contentType,
      ),
      if (hit.isOnServer) sameFact(l10n.catalogExpansionOnServer),
    ];
    return facts.isEmpty ? null : CatalogFactsText(facts);
  }
}
