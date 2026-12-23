import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/widgets/game_import_group_footer.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The error saying the server takes at most [max] games in one import
/// (#1047), pinned above the button that asked for more.
///
/// One focus node and one merged node, a live region, ringed while it has
/// focus from a keyboard, with the banner inside the ring by
/// [GameImportGroupFooter.reachOf]. Its host gives it focus as it arrives,
/// and hands focus on as it takes it down.
class ImportTooManyBanner extends StatelessWidget {
  const ImportTooManyBanner({
    required this.max,
    required this.focusNode,
    required this.bannerKey,
    super.key,
  });

  /// The most games the server takes.
  final int max;

  /// The host's. Best skipping traversal, the banner being no Tab stop.
  final FocusNode focusNode;

  /// Key on the banner, under the node a screen reader hears.
  final Key bannerKey;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final reach = GameImportGroupFooter.reachOf(tokens);
    return BgeFocusRing(
      // The banner's corners, out by the ring's reach.
      borderRadius: BorderRadius.circular(tokens.radiusMd + reach),
      builder: (context, onFocusChange) => MergeSemantics(
        child: Focus(
          focusNode: focusNode,
          onFocusChange: onFocusChange,
          child: Padding(
            key: bannerKey,
            padding: EdgeInsets.all(reach),
            child: BgeInlineBanner(
              tone: BgeBannerTone.error,
              message: l10n.catalogImportTooMany(max),
            ),
          ),
        ),
      ),
    );
  }
}
