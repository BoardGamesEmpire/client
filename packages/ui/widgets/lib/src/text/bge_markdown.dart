import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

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
/// Every link tap reaches one callback, whatever its scheme, which the same
/// probe confirmed. Only `http`, `https` and `mailto` are passed on to
/// [onOpenLink]; any other tap does nothing.
///
/// A link is drawn as an in-app one is (`STYLE_GUIDE.md` §4, *Links*): in
/// `primary` and underlined in it, or `onSurface` in high contrast (#1390).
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
class BgeMarkdown extends StatelessWidget {
  const BgeMarkdown({
    required this.markdown,
    required this.onOpenLink,
    required this.imageAltLabel,
    this.loadsImages = true,
    this.headingBaseLevel,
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
  /// localizations.
  final String Function(String alt) imageAltLabel;

  /// Whether an `http` or `https` image is fetched. Off, every image shows
  /// its description; see Images, above.
  final bool loadsImages;

  /// The level a screen reader gives a `#` heading, or null to leave the
  /// headings as styled text; see Headings, above. `##` is one more, and
  /// none goes past 6.
  final int? headingBaseLevel;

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // `primary` falls short of 7:1 on a container, as it does for a title's
    // link.
    final linkColour = MediaQuery.highContrastOf(context)
        ? scheme.onSurface
        : scheme.primary;
    final styleSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      a: TextStyle(
        color: linkColour,
        decoration: TextDecoration.underline,
        decorationColor: linkColour,
      ),
    );
    final base = headingBaseLevel;
    void openLink(String? href) {
      final uri = openableLink(href);
      if (uri != null) onOpenLink(uri);
    }

    return MarkdownBody(
      data: markdown,
      extensionSet: extensions,
      styleSheet: styleSheet,
      builders: {
        if (base != null)
          for (var level = 1; level <= 6; level++)
            'h$level': _HeadingBuilder(
              level: math.min(level + base - 1, 6),
              styleSheet: styleSheet,
              onOpenLink: openLink,
              imageAltLabel: imageAltLabel,
              loadsImages: loadsImages,
            ),
      },
      onTapLink: (text, href, title) => openLink(href),
      checkboxBuilder: (checked) => Semantics(
        // A node of its own, or the item's text would become its label.
        container: true,
        checked: checked,
        child: Padding(
          padding: styleSheet.listBulletPadding!,
          child: Icon(
            checked ? Icons.check_box : Icons.check_box_outline_blank,
            size: styleSheet.checkbox!.fontSize,
            color: scheme.onSurface,
          ),
        ),
      ),
      imageBuilder: (uri, title, alt) => _MarkdownImage(
        uri: uri,
        alt: alt,
        altLabel: imageAltLabel,
        fetches: loadsImages,
      ),
    );
  }
}

/// Draws a heading as a heading to a screen reader, at [level].
///
/// It takes the whole element: the renderer hands the text inside a heading
/// to the builder, and a builder that builds nothing from it drops it. So the
/// heading's inline content is read from the parsed element here.
class _HeadingBuilder extends MarkdownElementBuilder {
  _HeadingBuilder({
    required this.level,
    required this.styleSheet,
    required this.onOpenLink,
    required this.imageAltLabel,
    required this.loadsImages,
  });

  final int level;
  final MarkdownStyleSheet styleSheet;
  final void Function(String? href) onOpenLink;
  final String Function(String alt) imageAltLabel;
  final bool loadsImages;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => Semantics(
    header: true,
    headingLevel: level,
    child: _HeadingText(
      element: element,
      style: preferredStyle ?? parentStyle,
      styleSheet: styleSheet,
      onOpenLink: onOpenLink,
      imageAltLabel: imageAltLabel,
      loadsImages: loadsImages,
    ),
  );
}

/// The text of a heading: its emphasis, code, links and images, as the sheet
/// styles them. Stateful for the recognizers its links hold.
class _HeadingText extends StatefulWidget {
  const _HeadingText({
    required this.element,
    required this.style,
    required this.styleSheet,
    required this.onOpenLink,
    required this.imageAltLabel,
    required this.loadsImages,
  });

  final md.Element element;
  final TextStyle? style;
  final MarkdownStyleSheet styleSheet;
  final void Function(String? href) onOpenLink;
  final String Function(String alt) imageAltLabel;
  final bool loadsImages;

  @override
  State<_HeadingText> createState() => _HeadingTextState();
}

class _HeadingTextState extends State<_HeadingText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  /// The spans of [nodes]. A span's recognizer is its own and not its
  /// children's, so [link], the recognizer of the link they are in, goes to
  /// each piece of text.
  List<InlineSpan> _spans(List<md.Node>? nodes, {TapGestureRecognizer? link}) =>
      [
        for (final node in nodes ?? const <md.Node>[])
          if (node is md.Text)
            TextSpan(text: node.text, recognizer: link)
          else if (node is md.Element)
            _span(node, link),
      ];

  InlineSpan _span(md.Element node, TapGestureRecognizer? link) {
    final sheet = widget.styleSheet;
    switch (node.tag) {
      case 'a':
        final href = node.attributes['href'];
        final recognizer = TapGestureRecognizer()
          ..onTap = () => widget.onOpenLink(href);
        _recognizers.add(recognizer);
        return TextSpan(
          style: sheet.a,
          children: _spans(node.children, link: recognizer),
        );
      case 'img':
        return _image(node, link);
      case 'br':
        return const TextSpan(text: '\n');
      default:
        return TextSpan(
          style: switch (node.tag) {
            'em' || 'i' => sheet.em,
            'strong' || 'b' => sheet.strong,
            'code' => sheet.code,
            'del' => sheet.del,
            _ => null,
          },
          children: _spans(node.children, link: link),
        );
    }
  }

  /// An image in the heading, as [BgeMarkdown] draws one in the text: an
  /// image it may not fetch is its description, as text of the heading, and
  /// one it fetches sits on the line, opening the link it is in.
  InlineSpan _image(md.Element node, TapGestureRecognizer? link) {
    final alt = node.attributes['alt'];
    // The address as the renderer reads it, less any `#WxH` size.
    final uri = Uri.tryParse(node.attributes['src']?.split('#').first ?? '');
    if (uri == null ||
        !_MarkdownImage.fetchable(uri, fetches: widget.loadsImages)) {
      return TextSpan(
        text: alt == null || alt.isEmpty ? null : widget.imageAltLabel(alt),
        recognizer: link,
      );
    }

    final Widget image = _MarkdownImage(
      uri: uri,
      alt: alt,
      altLabel: widget.imageAltLabel,
      fetches: true,
    );
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      // The line already scales what it holds with the text, so the
      // description shown if the fetch fails must not scale again.
      child: MediaQuery.withNoTextScaling(
        child: DefaultTextStyle.merge(
          style: widget.style,
          child: link == null
              ? image
              : GestureDetector(onTap: link.onTap, child: image),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The recognizers belong to this build's spans.
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    final style = widget.style;
    return Text.rich(
      TextSpan(style: style, children: _spans(widget.element.children)),
      // The renderer's own strut for a text block, so a heading's lines are
      // as tall as they are with no base level.
      strutStyle: style == null
          ? null
          : StrutStyle(
              fontFamily: style.fontFamily,
              fontSize: style.fontSize ?? widget.styleSheet.p?.fontSize,
              height: style.height ?? widget.styleSheet.p?.height,
              leading: 0,
              forceStrutHeight: true,
            ),
    );
  }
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
