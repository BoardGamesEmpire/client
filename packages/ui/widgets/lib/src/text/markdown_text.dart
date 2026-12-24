import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:ui/src/text/markdown_link.dart';

/// `<@id>`, a mention of a user, as an element with the id in its `id`
/// attribute (#1128). Code keeps it as typed, as code syntax is read first.
class MarkdownMentionSyntax extends md.InlineSyntax {
  /// Creates the syntax.
  MarkdownMentionSyntax()
    : super('<@([A-Za-z0-9]{1,64})>', startCharacter: 0x3C);

  /// The tag of a mention's element.
  static const String tag = 'mention';

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(_Mention(match[0]!)..attributes['id'] = match[1]!);
    return true;
  }
}

/// A mention's element. As text it is what was typed, for an image's
/// description, which is only text.
class _Mention extends md.Element {
  _Mention(this.textContent) : super.empty(MarkdownMentionSyntax.tag);

  @override
  final String textContent;
}

/// [nodes] as one run of plain text: see `BgeMarkdown.plainText`.
String markdownPlainText(
  List<md.Node> nodes, {
  required String Function(String alt) imageAltLabel,
  required String Function(String userId)? mentionName,
}) {
  final words = StringBuffer();
  void write(md.Node node) {
    if (node is! md.Element) {
      words.write(node.textContent);
      return;
    }
    switch (node.tag) {
      case MarkdownMentionSyntax.tag when mentionName != null:
        words.write('@${mentionName(node.attributes['id']!)}');
      case 'img':
        // With no description, one that isn't fetched draws nothing.
        final alt = node.attributes['alt'] ?? '';
        if (alt.isNotEmpty) words.write(imageAltLabel(alt));
      case 'br' || 'hr':
        words.write(' ');
      default:
        final inline = _inlineTags.contains(node.tag);
        if (!inline) words.write(' ');
        node.children?.forEach(write);
        if (!inline) words.write(' ');
    }
  }

  nodes.forEach(write);
  return words.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

const Set<String> _inlineTags = {'a', 'code', 'del', 'em', 'strong'};

/// A run of inline Markdown that `BgeMarkdown` draws itself, in place of the
/// renderer (#1391).
///
/// The renderer fixes every line to one height, so a link's box that wraps
/// is drawn over the lines after it, and its text gives a screen reader the
/// link after the whole paragraph. It offers no way to change either.
///
/// It has no children, so the renderer visits nothing in it.
class MarkdownRun extends md.Element {
  /// Creates the run of [nodes].
  MarkdownRun(this.nodes, {required this.inQuote, this.heading})
    : super.empty(runTag);

  /// The tag the renderer finds [MarkdownRunBuilder] by.
  static const String runTag = 'bge-run';

  /// The inline nodes the run holds.
  final List<md.Node> nodes;

  /// Whether the run is in a block quote.
  final bool inQuote;

  /// The tag of the heading the run is read as, or null for none.
  final String? heading;
}

/// The parsed Markdown, with each run of text that `BgeMarkdown` draws
/// itself in a [MarkdownRun]: one holding a link or a mention, and every
/// heading that is to be read as one. All other text is left to the
/// renderer.
class MarkdownRuns {
  MarkdownRuns._(this.nodes, this.mentionIds, this.imageAlts);

  /// Finds the runs in [parsed].
  ///
  /// A link for which [opens] is false becomes its text. With [headings],
  /// each heading is a run whatever it holds.
  factory MarkdownRuns.of(
    List<md.Node> parsed, {
    required bool Function(String? href) opens,
    required bool headings,
  }) {
    final ids = <String>[];
    final alts = <String>{};

    /// [nodes] with the links that may not be opened as their text.
    List<md.Node> openable(List<md.Node> nodes) => [
      for (final node in nodes)
        if (node is! md.Element || node.children == null)
          node
        else if (node.tag == 'a' && !opens(node.attributes['href']))
          ...openable(node.children!)
        else
          _with(node, openable(node.children!)),
    ];

    /// Whether [nodes] hold a link or a mention, noting whom they mention and
    /// how their images are described.
    bool special(List<md.Node> nodes) {
      var found = false;
      for (final node in nodes.whereType<md.Element>()) {
        if (node.tag == MarkdownMentionSyntax.tag) {
          ids.add(node.attributes['id']!);
          found = true;
        }
        if (node.tag == 'img') alts.add(node.attributes['alt'] ?? '');
        if (node.tag == 'a') found = true;
        if (special(node.children ?? const [])) found = true;
      }
      return found;
    }

    List<md.Node> within(
      List<md.Node> nodes, {
      required bool inQuote,
      String? heading,
    }) {
      final result = <md.Node>[];
      var run = <md.Node>[];
      void endRun() {
        if (run.isEmpty) return;
        final nodes = openable(run);
        // Not `heading != null || …`: the mentions and images are noted
        // either way.
        final drawn = special(nodes) || heading != null;
        result.addAll(
          drawn
              ? [MarkdownRun(nodes, inQuote: inQuote, heading: heading)]
              : nodes,
        );
        run = [];
      }

      for (final node in nodes) {
        if (node is! md.Element || !_blockTags.contains(node.tag)) {
          run.add(node);
          continue;
        }
        endRun();
        final children = node.children;
        if (node.tag == 'pre' || children == null) {
          result.add(node);
          continue;
        }
        result.add(
          _with(
            node,
            within(
              _boxFirst(node, children),
              inQuote: inQuote || node.tag == 'blockquote',
              heading: headings && _headingTags.contains(node.tag)
                  ? node.tag
                  : null,
            ),
          ),
        );
      }
      endRun();
      return result;
    }

    return MarkdownRuns._(within(parsed, inQuote: false), ids, alts);
  }

  /// The document for the renderer.
  final List<md.Node> nodes;

  /// The users mentioned, in order.
  final List<String> mentionIds;

  /// The descriptions of the images, in a run or not.
  final Set<String> imageAlts;

  static const Set<String> _headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

  /// The elements that break a run of text. A task's box is one here: the
  /// renderer looks for it as the first thing in its item.
  static const Set<String> _blockTags = {
    ..._headingTags,
    'p',
    'ul',
    'ol',
    'li',
    'blockquote',
    'pre',
    'hr',
    'table',
    'thead',
    'tbody',
    'tr',
    'th',
    'td',
    'section',
    'input',
  };

  /// The [children] of [parent], a task's box first where [parent] is its
  /// item. In a list with blank lines between its items the parser puts the
  /// box in the item's first paragraph, where the renderer misses it and
  /// draws a bullet.
  static List<md.Node> _boxFirst(md.Element parent, List<md.Node> children) {
    if (parent.tag != 'li' || children.isEmpty) return children;
    final first = children.first;
    if (first is! md.Element || first.tag != 'p') return children;
    final box = first.children?.firstOrNull;
    if (box is! md.Element || box.tag != 'input') return children;
    return [
      box,
      _with(first, first.children!.sublist(1)),
      ...children.skip(1),
    ];
  }

  static md.Element _with(md.Element element, List<md.Node> children) =>
      md.Element(element.tag, children)..attributes.addAll(element.attributes);
}

/// Draws each [MarkdownRun].
class MarkdownRunBuilder extends MarkdownElementBuilder {
  /// Creates the builder.
  MarkdownRunBuilder({
    required this.styleSheet,
    required this.quoteLinkStyle,
    required this.keepsLineBreaks,
    required this.mentionNames,
    required this.levelOf,
    required this.onOpenLink,
    required this.imageOf,
    required this.imageAltLabel,
  });

  /// The styles of the document. Its `a` is a link's outside a quote.
  final MarkdownStyleSheet styleSheet;

  /// A link's style in a block quote.
  final TextStyle quoteLinkStyle;

  /// Whether a single line break in the text is drawn as one.
  final bool keepsLineBreaks;

  /// The name shown for each user mentioned, by id.
  final Map<String, String> mentionNames;

  /// The level a screen reader gives a heading's tag.
  final int Function(String tag) levelOf;

  /// Opens a link's address.
  final void Function(String? href) onOpenLink;

  /// The image at an address, or null where it is not fetched.
  final Widget? Function(Uri uri, String? alt) imageOf;

  /// The text shown for an image that is not drawn.
  final String Function(String alt) imageAltLabel;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final run = element as MarkdownRun;
    final heading = run.heading;
    if (heading == null) {
      return _RunText(run: run, style: parentStyle, drawing: this);
    }
    return Semantics(
      header: true,
      headingLevel: levelOf(heading),
      child: _RunText(
        run: run,
        style: styleSheet.styles[heading] ?? parentStyle,
        drawing: this,
      ),
    );
  }
}

/// The text of a [MarkdownRun], styled as [drawing]'s sheet has it.
class _RunText extends StatelessWidget {
  const _RunText({
    required this.run,
    required this.style,
    required this.drawing,
  });

  final MarkdownRun run;
  final TextStyle? style;
  final MarkdownRunBuilder drawing;

  @override
  Widget build(BuildContext context) {
    final surrounding = DefaultTextStyle.of(context).style;
    final base = surrounding
        .merge(style)
        .copyWith(
          // The strut's, so that a line with a box is as tall as the others:
          // a table's header cell sets no leading, and the default isn't the
          // theme's.
          leadingDistribution:
              surrounding.leadingDistribution ??
              TextLeadingDistribution.proportional,
        );
    // Text scales a box in its line as a picture, which would double the
    // ring's stroke at 200% and scale an image. So the sizes are scaled
    // here, and the text is told not to scale.
    final scaler = MediaQuery.textScalerOf(context);
    final spans = _RunSpans(
      drawing: drawing,
      scaler: scaler,
      textAlign: switch ((
        DefaultTextStyle.of(context).textAlign ?? TextAlign.start,
        Directionality.of(context),
      )) {
        (TextAlign.start, TextDirection.ltr) ||
        (TextAlign.end, TextDirection.rtl) => TextAlign.left,
        (TextAlign.start, TextDirection.rtl) ||
        (TextAlign.end, TextDirection.ltr) => TextAlign.right,
        (final align, _) => align,
      },
      linkStyle: run.inQuote ? drawing.quoteLinkStyle : drawing.styleSheet.a!,
      // Each text has its height in its own style. In the paragraph's as
      // well, it makes a line that holds only a box taller than the others.
      lineStyle: base.copyWith(
        fontSize: scaler.scale(base.fontSize!),
        height: 1,
      ),
      strut: StrutStyle(
        fontFamily: base.fontFamily,
        fontSize: scaler.scale(base.fontSize!),
        height: base.height,
        leading: 0,
      ),
    );
    final children = spans.of(run.nodes, base);

    return Text.rich(
      TextSpan(
        style: (style ?? base).copyWith(
          fontSize: scaler.scale(base.fontSize!),
        ),
        children: [
          // With an identifier anywhere in it, even an empty one, a text's
          // parts are read in their order. Without, all its words are read
          // first and then its links. No node is made for an empty text.
          if (spans.hasLink) const TextSpan(text: '', semanticsIdentifier: ''),
          ...children,
        ],
      ),
      style: spans.hasBox ? spans.lineStyle : null,
      textScaler: TextScaler.noScaling,
      // The renderer's own strut for a text block, so that lines are as tall
      // as in the text it draws. Forced, a line doesn't grow for a box.
      strutStyle: spans.hasBox
          ? spans.strut
          : StrutStyle(
              fontFamily: spans.strut.fontFamily,
              fontSize: spans.strut.fontSize,
              height: spans.strut.height,
              leading: 0,
              forceStrutHeight: true,
            ),
    );
  }
}

/// Makes the spans of one [MarkdownRun].
class _RunSpans {
  _RunSpans({
    required this.drawing,
    required this.scaler,
    required this.textAlign,
    required this.linkStyle,
    required this.lineStyle,
    required this.strut,
  });

  final MarkdownRunBuilder drawing;
  final TextScaler scaler;

  /// The side the text around a link keeps to, whatever the direction of
  /// the link's words.
  final TextAlign textAlign;
  final TextStyle linkStyle;

  /// The style of a paragraph with a box in it, under its texts' own.
  final TextStyle lineStyle;
  final StrutStyle strut;

  /// Whether any span so far is a box in the line: a link or an image.
  bool hasBox = false;

  /// Whether any span so far is a link.
  bool hasLink = false;

  /// Whether the next text starts a line, where spaces are dropped.
  bool _startsLine = true;

  /// How many stretches of text the boxes so far have parted.
  int _stretches = 0;
  bool _inStretch = false;

  /// How many boxes stand next to each other here, with no text between.
  int _adjacentBoxes = 0;

  /// Where a screen reader meets the next box. The framework numbers a
  /// text's stretches from 0 and gives a box in it no place of its own, so
  /// one that begins or ends beside other lines is read out of turn.
  SemanticsSortKey _nextPlace() {
    _inStretch = false;
    _adjacentBoxes++;
    return OrdinalSortKey(_stretches - 1 + _adjacentBoxes / 1000);
  }

  static final _leadingSpaces = RegExp('^ *');
  static final _softBreak = RegExp(r' ?\n *');

  /// The spans of [nodes] in [style], whose size is not yet scaled. [inLink]
  /// keeps a link's look over that of the code in it.
  ///
  /// [after] gives the text that follows [nodes], and [closing] is the
  /// punctuation at its start, for a link that ends them. The text is put
  /// together only for a link, as each time reads all that is left of the run.
  List<InlineSpan> of(
    List<md.Node> nodes,
    TextStyle style, {
    bool inLink = false,
    TextSpan? closing,
    String Function() after = _nothing,
  }) {
    final spans = <InlineSpan>[];
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (node is! md.Element) {
        spans.add(_text(_trimmed(node.textContent), style));
        continue;
      }
      final isLast = i == nodes.length - 1;
      final next = isLast ? null : nodes[i + 1];
      var ending = isLast ? closing : null;
      String? rest;
      if (next is md.Text && _endsInLink(node)) {
        final marks = _closing.stringMatch(next.text) ?? '';
        final ends = marks.length == next.text.length;
        if (marks.isNotEmpty && (!ends || i + 2 == nodes.length)) {
          ending = TextSpan(text: marks, style: _scaled(style));
          rest = next.text.substring(marks.length);
        }
      }
      spans.add(
        _element(
          node,
          style,
          inLink: inLink,
          closing: ending,
          after: () => [
            for (final node in nodes.skip(i + 1)) node.textContent,
            after(),
          ].join(),
        ),
      );
      if (rest != null) {
        i++;
        if (rest.isNotEmpty) spans.add(_text(_trimmed(rest), style));
      }
    }
    return spans;
  }

  static String _nothing() => '';

  /// Punctuation that closes what is before it, with a space or nothing after
  /// it, unlike the mark in "Catan's". A line may break on either side of a
  /// box, and the text after a link that wraps starts beside its first line,
  /// so a full stop left outside would stand alone.
  static final _closing = RegExp(r'^[.,:;!?…)\]}”’»"\x27]+(?=\s|$)');

  /// Whether [node] is a link, or ends in one, as bold around a link does.
  static bool _endsInLink(md.Node? node) =>
      node is md.Element &&
      (node.tag == 'a' || _endsInLink(node.children?.lastOrNull));

  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _rightToLeft = RegExp(
    r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF\u{10800}-\u{10FFF}'
    r'\u{1E800}-\u{1EFFF}]',
    unicode: true,
  );

  static TextDirection _directionOf(String letter) =>
      _rightToLeft.hasMatch(letter) ? TextDirection.rtl : TextDirection.ltr;

  /// The direction of a link's [words], where the text [after] them goes on
  /// in it, or null for the app's. It decides the side the punctuation
  /// between the two is drawn on, as it would be with no box around the link.
  static TextDirection? _direction(String words, String after) {
    final letters = _letter.allMatches(words);
    final next = _letter.stringMatch(after);
    if (letters.isEmpty || next == null) return null;
    final direction = _directionOf(next);
    return _directionOf(letters.first[0]!) == direction &&
            _directionOf(letters.last[0]!) == direction
        ? direction
        : null;
  }

  /// [text] as the renderer trims it.
  String _trimmed(String text) {
    final trimmed = _startsLine ? text.replaceFirst(_leadingSpaces, '') : text;
    return drawing.keepsLineBreaks
        ? trimmed
        : trimmed.replaceAll(_softBreak, ' ');
  }

  TextSpan _text(String text, TextStyle style) {
    _noteText(text);
    return TextSpan(
      text: text,
      style: _scaled(style),
    );
  }

  TextStyle _scaled(TextStyle style) =>
      style.copyWith(fontSize: scaler.scale(style.fontSize!));

  /// Notes that [text] is drawn here. An empty one leaves the line, and the
  /// stretch, as they were.
  void _noteText(String text) {
    if (text.isEmpty) return;
    _startsLine = false;
    if (_inStretch) return;
    _inStretch = true;
    _stretches++;
    _adjacentBoxes = 0;
  }

  InlineSpan _element(
    md.Element node,
    TextStyle style, {
    required bool inLink,
    required TextSpan? closing,
    required String Function() after,
  }) {
    final sheet = drawing.styleSheet;
    switch (node.tag) {
      case 'a':
        return _link(node, style, closing: closing, after: after);
      case 'img':
        return _image(node, style, inLink: inLink);
      case 'br':
        _noteText('\n');
        _startsLine = true;
        return const TextSpan(text: '\n');
      case MarkdownMentionSyntax.tag:
        // As text, so nothing in a name is read as Markdown.
        return _text(
          '@${drawing.mentionNames[node.attributes['id']]}',
          style.copyWith(fontWeight: FontWeight.w600),
        );
    }
    var inner = style.merge(switch (node.tag) {
      'em' => sheet.em,
      'strong' => sheet.strong,
      'code' => sheet.code,
      'del' => sheet.del,
      'sup' => const TextStyle(fontFeatures: [FontFeature.superscripts()]),
      _ => null,
    });
    if (inLink) inner = _asLink(inner);
    return TextSpan(
      children: of(
        node.children ?? const [],
        inner,
        inLink: inLink,
        closing: closing,
        after: after,
      ),
    );
  }

  /// [style] in a link's colour and underline, struck through where it was.
  TextStyle _asLink(TextStyle style) {
    final struck =
        style.decoration?.contains(TextDecoration.lineThrough) ?? false;
    return style
        .merge(linkStyle)
        .copyWith(
          decoration: struck
              ? TextDecoration.combine([
                  linkStyle.decoration!,
                  TextDecoration.lineThrough,
                ])
              : null,
        );
  }

  /// The link [node], with the [closing] punctuation of the text [after] it
  /// in its box, in that text's style. A screen reader hears it with the
  /// link's name, so a question is still one.
  InlineSpan _link(
    md.Element node,
    TextStyle style, {
    required TextSpan? closing,
    required String Function() after,
  }) {
    final href = node.attributes['href'];
    // The link's words are a text of their own, with stretches of its own.
    final around = (_stretches, _inStretch, _adjacentBoxes);
    final text = TextSpan(
      children: of(node.children ?? const [], _asLink(style), inLink: true),
    );
    _stretches = around.$1;
    _inStretch = around.$2;
    _adjacentBoxes = around.$3;
    final words = text.toPlainText(includePlaceholders: false).trim();
    // Nothing to see or press.
    if (text.toPlainText().isEmpty) {
      if (closing == null) return const TextSpan();
      _noteText(closing.text!);
      return closing;
    }
    hasBox = hasLink = true;
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: MarkdownLink(
        text: closing == null ? text : TextSpan(children: [text, closing]),
        textDirection: _direction(words, after()),
        textAlign: textAlign,
        sortKey: _nextPlace(),
        style: lineStyle,
        strutStyle: strut,
        semanticsLabel: words.isEmpty && !_describesImage(node) ? href : null,
        onOpen: () => drawing.onOpenLink(href),
      ),
    );
  }

  /// Whether an image in [node] has a description, which names its link.
  static bool _describesImage(md.Element node) => [
    for (final child in (node.children ?? const []).whereType<md.Element>())
      (child.attributes['alt'] ?? '').isNotEmpty || _describesImage(child),
  ].contains(true);

  /// An image, as the renderer draws one: an image that isn't fetched is its
  /// description, as text, and one that is sits on the line.
  InlineSpan _image(
    md.Element node,
    TextStyle style, {
    required bool inLink,
  }) {
    final alt = node.attributes['alt'];
    // The address as the renderer reads it, less any `#WxH` size.
    final uri = Uri.tryParse(node.attributes['src']?.split('#').first ?? '');
    final image = uri == null ? null : drawing.imageOf(uri, alt);
    if (image == null) {
      return alt == null || alt.isEmpty
          ? const TextSpan()
          : _text(drawing.imageAltLabel(alt), style);
    }
    hasBox = true;
    _startsLine = false;
    final place = inLink ? null : _nextPlace();
    // For the description shown if the fetch fails.
    final drawn = DefaultTextStyle.merge(style: style, child: image);
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      // Built once the whole run is read. Only a run with a link keeps its
      // places to itself. In any other, a place would move the image among
      // the paragraphs around this one.
      child: Builder(
        builder: (context) => hasLink && place != null
            ? Semantics(sortKey: place, child: drawn)
            : drawn,
      ),
    );
  }
}
