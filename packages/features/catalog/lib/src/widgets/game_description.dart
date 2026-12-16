import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:ui/ui.dart';

/// A game's description, rendered as Markdown (#472).
///
/// A [BgeMarkdown] with the catalog's wording for an image that is not drawn;
/// the rules for raw HTML, links and images are documented there.
class GameDescription extends StatelessWidget {
  const GameDescription({
    required this.markdown,
    required this.onOpenLink,
    super.key,
  });

  final String markdown;

  /// Opens a link the user tapped, outside the app.
  final void Function(Uri uri) onOpenLink;

  /// GitHub's extensions, less inline HTML.
  static md.ExtensionSet get extensions => BgeMarkdown.extensions;

  /// The schemes an image may be fetched from.
  static const Set<String> fetchableSchemes = BgeMarkdown.fetchableSchemes;

  /// [href] as a link the app may open, or null when it may not.
  static Uri? openableLink(String? href) => BgeMarkdown.openableLink(href);

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    return BgeMarkdown(
      markdown: markdown,
      onOpenLink: onOpenLink,
      imageAltLabel: l10n.catalogImageAlt,
    );
  }
}
