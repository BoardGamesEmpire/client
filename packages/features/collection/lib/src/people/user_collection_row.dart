import 'package:flutter/material.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/copies/condition_label.dart';
import 'package:game_collection/src/copies/edition_label.dart';
import 'package:game_collection/src/medium_label.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

/// One entry of another person's collection (#540): the game's thumbnail and
/// title, its platform and medium, how many copies they own, each copy's
/// edition and condition where the server says them, and a heart where the
/// owner has favorited it.
///
/// Read-only and not tappable: there is no page for another person's entry.
/// It is one semantics node, which reads the title, the platform, the
/// medium, the copies and the heart in turn.
///
/// The server shows a viewer nothing of a copy but its edition and condition.
class UserCollectionRow extends StatelessWidget {
  const UserCollectionRow({required this.item, super.key});

  final GameCollectionWithSummary item;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final entry = item.snapshot.entry;
    final game = item.summary.game;
    final subtitle = game.subtitle;
    final title = subtitle == null || subtitle.isEmpty
        ? game.title
        : l10n.collectionListTitleWithSubtitle(game.title, subtitle);

    // The platform first, as in the user's own list: one game owned on two
    // platforms is two rows that differ only there.
    final overview = [
      item.summary.platformName,
      mediumLabel(l10n, entry.medium),
      l10n.collectionListQuantity(entry.quantity),
    ];
    final copies = [
      for (final copy in item.snapshot.copies)
        [
          editionLabel(l10n, copy.release),
          if (copy.condition case final condition?)
            conditionLabel(l10n, condition),
        ].nonNulls.toList(),
    ].where((parts) => parts.isNotEmpty);

    Widget line(List<String> parts) => Text(
      parts.join(l10n.collectionListDetailSeparator),
      // The separator's symbol would be read out.
      semanticsLabel: parts.join(l10n.collectionListDetailSpokenSeparator),
    );

    return BgeOutlinedRow(
      child: MergeSemantics(
        child: ListTile(
          titleAlignment: BgeThumbnail.titleAlignmentOf(context),
          minTileHeight: BgeThumbnail.minTileHeightOf(context),
          leading: BgeThumbnail(
            url:
                item.summary.thumbnail ??
                item.summary.image ??
                game.thumbnail ??
                game.image,
            placeholderIcon: Icons.casino_outlined,
          ),
          title: Text(title),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              line(overview),
              for (final parts in copies) line(parts),
            ],
          ),
          trailing: entry.hasFavorited
              ? Icon(
                  Icons.favorite,
                  semanticLabel: l10n.collectionListFavorite,
                )
              : null,
        ),
      ),
    );
  }
}
