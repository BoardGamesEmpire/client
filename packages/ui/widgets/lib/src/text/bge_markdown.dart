import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:ui/src/text/markdown_text.dart';

/// Markdown the server sent, drawn safely: a game's description (#472) and a
/// person's bio (#540).
///
/// The server sends it as CommonMark with GitHub's extensions, already
/// sanitized: raw HTML stripped, and a link or image whose address
/// is not `http`, `https` or `mailto` reduced to its text. This is the second
/// layer behind that, not a replacement for it.
///
/// ## Raw HTML is never rendered
///
/// Measured with a probe against the pinned Flutter (#42): the renderer has
/// no HTML path. An HTML block is dropped, and inline HTML shows as the
/// literal text of its tags. The inline HTML syntax is left out of the
/// extension set anyway, so the tags are plain text from the start rather
/// than an HTML node the renderer happens to print.
///
/// ## Links go outside the app
///
/// Only an `http`, `https` or `mailto` address is a link, which
/// [onOpenLink] opens; the text of any other is plain text.
///
/// A link is drawn as an in-app one is (`STYLE_GUIDE.md` §4, *Links*): in
/// `primary` and underlined in it, or `onSurface` in high contrast and in a
/// block quote (#1390). Each is a keyboard stop with the shared ring, and a
/// screen reader meets it where it stands in the text (#1391).
///
/// ## Line breaks and mentions
///
/// Markdown joins lines with a single break between them. A chat message
/// means its breaks, so [keepsLineBreaks] draws each as one. With
/// [mentionName] set, `<@id>` is a mention, drawn as `@` and the name; in
/// code it stays as typed (#1128).
///
/// ## Task boxes
///
/// A task's box is drawn in `onSurface` and says whether it is checked. It
/// has no label: the item's text follows it.
///
/// ## Images
///
/// An `http` or `https` image is fetched, falling back to an HTML element on
/// web where the host sends no CORS header, as the thumbnails do. Any other
/// address, and an image that fails, shows its description instead.
///
/// With [loadsImages] off, no image is fetched and every one shows its
/// description. A fetch tells the image's host the viewer's address and
/// when they looked, so Markdown that any user writes, such as a bio, turns
/// it off: its author must not learn who read it (#540).
///
/// Decoded no wider than the display, in device pixels, keeping its shape
/// ([ResizeImagePolicy.fit], which never enlarges), so a full-size original
/// is not held at tens of megabytes. The display, not the laid-out width:
/// measured against the pinned Flutter, a bound that follows the layout
/// fetches and decodes the image again at every new width, as a desktop
/// window is resized. Drawn the same either way.
///
/// ## Headings
///
/// By default `#` to `######` are styled text, as a bio or a description
/// wants. A page that is the Markdown's own, such as a policy, wants its
/// headings read as headings: with [headingBaseLevel] set, each is a heading
/// to a screen reader, at its own level counted up from that base. The page
/// title is level 1, so such a page passes 2, and `#` reads as level 2.
/// Levels stop at 6.
///
/// The heading's text is drawn here, from the parsed heading, in the style
/// the sheet gives it: emphasis, code and a link are kept, and a link is a
/// node of its own inside the heading's, so the two roles are never one node
/// (a web page can give a node only one). An image in a heading is fetched
/// or shown as its description just as one in the text is, on the line.
class BgeMarkdown extends StatefulWidget {
  const BgeMarkdown({
    required this.markdown,
    required this.onOpenLink,
    required this.imageAltLabel,
    this.loadsImages = true,
    this.headingBaseLevel,
    this.keepsLineBreaks = false,
    this.mentionName,
    super.key,
  }) : assert(
         headingBaseLevel == null ||
             (headingBaseLevel >= 1 && headingBaseLevel <= 6),
         'A heading level is 1 to 6.',
       );

  final String markdown;

  /// Opens a link the user tapped, outside the app.
  final void Function(Uri uri) onOpenLink;

  /// The text shown for an image that is not drawn, given the image's
  /// description. A string of the caller's, as this package has no
  /// localizations. A new answer for a description, as in another language,
  /// is drawn at the next build.
  final String Function(String alt) imageAltLabel;

  /// Whether an `http` or `https` image is fetched. Off, every image shows
  /// its description; see Images, above.
  final bool loadsImages;

  /// The level a screen reader gives a `#` heading, or null to leave the
  /// headings as styled text; see Headings, above. `##` is one more, and
  /// none goes past 6.
  final int? headingBaseLevel;

  /// Whether a single line break is drawn as one, rather than as a space.
  final bool keepsLineBreaks;

  /// The name of the user a mention's id stands for, or null to leave
  /// `<@id>` as the text it is. The name is never read as Markdown. A new
  /// answer for an id is drawn at the next build.
  final String Function(String userId)? mentionName;

  /// GitHub's extensions, less inline HTML.
  static final md.ExtensionSet extensions = md.ExtensionSet(
    md.ExtensionSet.gitHubFlavored.blockSyntaxes,
    [
      for (final syntax in md.ExtensionSet.gitHubFlavored.inlineSyntaxes)
        if (syntax is! md.InlineHtmlSyntax) syntax,
    ],
  );

  /// The schemes an image may be fetched from.
  static const Set<String> fetchableSchemes = {'http', 'https'};

  /// The schemes a link may be opened with.
  static const Set<String> _openableSchemes = {...fetchableSchemes, 'mailto'};

  /// [href] as a link the app may open, or null when it may not.
  static Uri? openableLink(String? href) {
    if (href == null) return null;
    final uri = Uri.tryParse(href);
    if (uri == null) return null;
    return _openableSchemes.contains(uri.scheme.toLowerCase()) ? uri : null;
  }

  /// [markdown] as one run of plain text, for a line that quotes it (#1128).
  ///
  /// Marks go, and so do the breaks between lines and blocks, each for a
  /// space. A mention and an image read as they are drawn.
  static String plainText(
    String markdown, {
    required String Function(String alt) imageAltLabel,
    String Function(String userId)? mentionName,
  }) => markdownPlainText(
    _parse(markdown, readsMentions: mentionName != null),
    imageAltLabel: imageAltLabel,
    mentionName: mentionName,
  );

  static List<md.Node> _parse(
    String markdown, {
    required bool readsMentions,
  }) => md.Document(
    extensionSet: extensions,
    inlineSyntaxes: [if (readsMentions) MarkdownMentionSyntax()],
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(markdown));

  @override
  State<BgeMarkdown> createState() => _BgeMarkdownState();
}

/// What the drawn Markdown was made from: a change in any of it draws the
/// Markdown again.
typedef _Source = ({
  String markdown,
  MarkdownStyleSheet styleSheet,
  bool loadsImages,
  bool keepsLineBreaks,
  int? headingBaseLevel,
  bool readsMentions,
});

/// Parses the Markdown and hands it to the renderer's [MarkdownBuilder].
///
/// `MarkdownBody` isn't used: it leaves no room between the two, where the
/// runs of text drawn here are picked out ([MarkdownRuns]), and it doesn't
/// draw again when a mentioned user's name arrives.
class _BgeMarkdownState extends State<BgeMarkdown>
    implements MarkdownBuilderDelegate {
  _Source? _source;
  late MarkdownRuns _runs;
  Map<String, String> _names = const {};
  Map<String, String> _altLabels = const {};

  /// Kept from build to build: the renderer keys each text anew, so drawing
  /// again drops a selection in it.
  late List<Widget> _children;

  /// The current callback, whichever one the links were drawn with.
  void _openLink(String? href) {
    final uri = BgeMarkdown.openableLink(href);
    if (uri != null) widget.onOpenLink(uri);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // `primary` falls short of 7:1 on a container, as it does for a title's
    // link.
    final styleSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      a: _linkStyle(
        MediaQuery.highContrastOf(context) ? scheme.onSurface : scheme.primary,
      ),
      checkbox: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final source = (
      markdown: widget.markdown,
      styleSheet: styleSheet,
      loadsImages: widget.loadsImages,
      keepsLineBreaks: widget.keepsLineBreaks,
      headingBaseLevel: widget.headingBaseLevel,
      readsMentions: widget.mentionName != null,
    );
    final changed = source != _source;
    if (changed) {
      _source = source;
      _runs = _parse();
    }
    final names = {
      for (final id in _runs.mentionIds) id: widget.mentionName!(id),
    };
    final altLabels = {
      for (final alt in _runs.imageAlts)
        if (alt.isNotEmpty) alt: widget.imageAltLabel(alt),
    };
    if (changed ||
        !mapEquals(names, _names) ||
        !mapEquals(altLabels, _altLabels)) {
      _names = names;
      _altLabels = altLabels;
      _children = _draw(
        styleSheet,
        // `primary` doesn't hold 4.5:1 on a quote's ground.
        quoteLinkStyle: _linkStyle(scheme.onSurface),
      );
    }

    if (_children.length == 1) return _children.single;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _children,
    );
  }

  static TextStyle _linkStyle(Color colour) => TextStyle(
    color: colour,
    decoration: TextDecoration.underline,
    decorationColor: colour,
  );

  MarkdownRuns _parse() => MarkdownRuns.of(
    BgeMarkdown._parse(
      widget.markdown,
      readsMentions: widget.mentionName != null,
    ),
    opens: (href) => BgeMarkdown.openableLink(href) != null,
    headings: widget.headingBaseLevel != null,
  );

  List<Widget> _draw(
    MarkdownStyleSheet styleSheet, {
    required TextStyle quoteLinkStyle,
  }) => MarkdownBuilder(
    delegate: this,
    selectable: false,
    styleSheet: styleSheet,
    imageDirectory: null,
    imageBuilder: (uri, title, alt) => _MarkdownImage(
      uri: uri,
      alt: alt,
      altLabel: widget.imageAltLabel,
      fetches: widget.loadsImages,
    ),
    checkboxBuilder: (checked) => Semantics(
      // A node of its own, or the item's text would become its label.
      container: true,
      checked: checked,
      child: Padding(
        padding: styleSheet.listBulletPadding!,
        child: Icon(
          checked ? Icons.check_box : Icons.check_box_outline_blank,
          size: styleSheet.checkbox!.fontSize,
          color: styleSheet.checkbox!.color,
        ),
      ),
    ),
    bulletBuilder: null,
    builders: {
      MarkdownRun.runTag: MarkdownRunBuilder(
        styleSheet: styleSheet,
        quoteLinkStyle: quoteLinkStyle,
        keepsLineBreaks: widget.keepsLineBreaks,
        mentionNames: _names,
        levelOf: (tag) =>
            math.min(int.parse(tag[1]) + widget.headingBaseLevel! - 1, 6),
        onOpenLink: _openLink,
        imageOf: (uri, alt) =>
            _MarkdownImage.fetchable(uri, fetches: widget.loadsImages)
            ? _MarkdownImage(
                uri: uri,
                alt: alt,
                altLabel: widget.imageAltLabel,
                fetches: true,
              )
            : null,
        imageAltLabel: widget.imageAltLabel,
      ),
    },
    paddingBuilders: const {},
    listItemCrossAxisAlignment: MarkdownListItemCrossAxisAlignment.baseline,
    fitContent: true,
    softLineBreak: widget.keepsLineBreaks,
  ).build(_runs.nodes);

  /// Never called: every link is in a [MarkdownRun], which the renderer
  /// doesn't look into.
  @override
  GestureRecognizer createLink(String text, String? href, String title) =>
      throw UnsupportedError('BgeMarkdown draws its own links.');

  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) => TextSpan(
    style: styleSheet.code,
    text: code.replaceFirst(RegExp(r'\n$'), ''),
  );
}

class _MarkdownImage extends StatelessWidget {
  const _MarkdownImage({
    required this.uri,
    required this.altLabel,
    required this.fetches,
    this.alt,
  });

  final Uri uri;
  final String? alt;
  final String Function(String alt) altLabel;
  final bool fetches;

  /// Whether [uri] is fetched, given whether images are fetched at all.
  static bool fetchable(Uri uri, {required bool fetches}) =>
      fetches &&
      BgeMarkdown.fetchableSchemes.contains(uri.scheme.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final alt = this.alt;
    final fallback = alt == null || alt.isEmpty
        ? const SizedBox.shrink()
        : Text(altLabel(alt));

    if (!fetchable(uri, fetches: fetches)) return fallback;

    return Image(
      image: ResizeImage(
        NetworkImage(
          uri.toString(),
          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        ),
        width: View.of(context).display.size.width.ceil(),
        policy: ResizeImagePolicy.fit,
      ),
      semanticLabel: alt,
      excludeFromSemantics: alt == null || alt.isEmpty,
      errorBuilder: (context, error, stackTrace) => fallback,
    );
  }
}
