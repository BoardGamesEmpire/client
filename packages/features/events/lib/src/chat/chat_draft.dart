import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// Someone named in a `ChatDraft`, by the range of its text that shows '@' and
/// their name.
typedef DraftMention = ({int start, int end, String userId, String name});

/// A chat message as it is typed (#1128): [text], and the people it names.
///
/// The field shows `@Ada`, and the server is sent `<@ana\|Ada>`, which
/// [toBody] writes. So what counts against the length limit is [toBody]'s.
final class ChatDraft extends Equatable {
  const ChatDraft(this.text, [this.mentions = const []]);

  /// [message] as its author edits it, with [nameOf] naming each person. A
  /// mention in code is only text, and stays as it is.
  factory ChatDraft.fromMessage(
    ChatMessage message,
    String Function(String id) nameOf,
  ) {
    final body = message.body ?? '';
    final literal = _Literal(body);
    final text = StringBuffer();
    final mentions = <DraftMention>[];
    var from = 0;
    for (final token in _token.allMatches(body)) {
      if (literal.has(token.start)) continue;
      text.write(body.substring(from, token.start));
      from = token.end;
      final userId = token[1]!;
      final name = nameOf(userId);
      final start = text.length;
      text.write('@$name');
      mentions.add(
        (start: start, end: text.length, userId: userId, name: name),
      );
    }
    text.write(body.substring(from));
    return ChatDraft('$text', List.unmodifiable(mentions));
  }

  /// The most characters a mention's name may have in what is sent, counted
  /// as the server counts them.
  static const int maxLabelLength = 100;

  /// The ids a mention can name.
  static final RegExp mentionableId = RegExp(r'^[A-Za-z0-9]{1,64}$');

  static final RegExp _token = RegExp('<@([A-Za-z0-9]{1,64})>');

  /// What [toBody] wrote, with its mentions as the server stores them: it
  /// keeps no names. It may change the rest too, where that isn't plain.
  static String asStored(String body) =>
      body.replaceAllMapped(_labelled, (match) => '<@${match[1]}>');

  static final RegExp _labelled = RegExp(
    r'<@([A-Za-z0-9]{1,64})\\?\|[^<>]*>',
  );

  final String text;

  /// In order, and apart.
  final List<DraftMention> mentions;

  bool get isEmpty => text.isEmpty;

  /// With its text now [next]. A mention wholly before the change stays, one
  /// after it moves with its text, and one the change touches is plain text
  /// from here on.
  ///
  /// The change is what the two texts don't share at their start and end. That
  /// can be read two ways, as when one of two people of one name goes, and
  /// [caret], where the change left the caret, says which.
  ChatDraft withText(String next, {int? caret}) {
    if (next == text) return this;
    final shorter = next.length < text.length ? next.length : text.length;
    final after = caret == null || caret < 0 || caret > next.length
        ? 0
        : next.length - caret;

    var suffix = 0;
    bool sameEnd() =>
        next.codeUnitAt(next.length - 1 - suffix) ==
        text.codeUnitAt(text.length - 1 - suffix);
    while (suffix < shorter && suffix < after && sameEnd()) {
      suffix++;
    }
    var prefix = 0;
    while (prefix < shorter - suffix &&
        next.codeUnitAt(prefix) == text.codeUnitAt(prefix)) {
      prefix++;
    }
    while (suffix < shorter - prefix && sameEnd()) {
      suffix++;
    }

    return ChatDraft(
      next,
      _moved(from: prefix, to: text.length - suffix, by: next.length),
    );
  }

  /// With '@' and [name] for the text from [at] to [end], naming [userId].
  ChatDraft withMention({
    required int at,
    required int end,
    required String userId,
    required String name,
  }) {
    final shown = '@$name';
    final next = text.replaceRange(at, end, shown);
    final mention = (
      start: at,
      end: at + shown.length,
      userId: userId,
      name: name,
    );
    final mentions = [..._moved(from: at, to: end, by: next.length), mention]
      ..sort((a, b) => a.start.compareTo(b.start));
    return ChatDraft(next, List.unmodifiable(mentions));
  }

  /// The mentions left once the text from [from] to [to] has been replaced,
  /// leaving [by] characters in all.
  List<DraftMention> _moved({
    required int from,
    required int to,
    required int by,
  }) {
    final shift = by - text.length;
    return List.unmodifiable([
      for (final mention in mentions)
        if (mention.end <= from)
          mention
        else if (mention.start >= to)
          _at(mention, mention.start + shift),
    ]);
  }

  static DraftMention _at(DraftMention mention, int start) => (
    start: start,
    end: start + mention.end - mention.start,
    userId: mention.userId,
    name: mention.name,
  );

  /// Without the white space around it.
  ChatDraft trimmed() {
    final start = text.length - text.trimLeft().length;
    final trimmed = text.trim();
    return ChatDraft(
      trimmed,
      List.unmodifiable([
        for (final mention in mentions)
          if (mention.start >= start && mention.end <= start + trimmed.length)
            _at(mention, mention.start - start),
      ]),
    );
  }

  /// With [next] on a line of its own after it.
  ChatDraft followedBy(ChatDraft next) => ChatDraft(
    '$text\n${next.text}',
    List.unmodifiable([
      ...mentions,
      for (final mention in next.mentions)
        _at(mention, mention.start + text.length + 1),
    ]),
  );

  /// [text] with letters for its mentions' names, whose own characters aren't
  /// Markdown's: they are sent escaped.
  String get _plain {
    var plain = text;
    for (final (:start, :end, userId: _, name: _) in mentions) {
      plain = plain.replaceRange(start, end, 'x' * (end - start));
    }
    return plain;
  }

  /// How many people it names. The server counts each once, one typed or
  /// pasted as `<@id>` included.
  int get people {
    final plain = _plain;
    final literal = _Literal(plain);
    return {
      for (final mention in mentions)
        if (!literal.has(mention.start)) mention.userId,
      for (final token in _typed.allMatches(plain))
        if (!literal.has(token.start)) token[1],
    }.length;
  }

  /// A mention as the server reads one from what was typed. One with an escape
  /// in its label is left for the server to count.
  static final RegExp _typed = RegExp(
    r'<@([A-Za-z0-9]{1,64})(?:\\?\|[^<>|\\\r\n]{1,100})?>',
  );

  /// The Markdown the server is sent. The bar before a name is escaped, as it
  /// would end the cell of a table otherwise, and reads the same elsewhere.
  ///
  /// In code the server would take a mention as text, and show its id, and a
  /// backslash asks for what follows it as text. There one is sent as the text
  /// it shows: as it is in code, which has no escapes, and escaped elsewhere.
  String toBody() {
    if (mentions.isEmpty) return text;
    final literal = _Literal(_plain);
    final body = StringBuffer();
    var from = 0;
    for (final mention in mentions) {
      if (literal.isCode(mention.start)) continue;
      body.write(text.substring(from, mention.start));
      if (literal.has(mention.start)) {
        body.write('@${_escaped(mention.name)}');
      } else {
        body.write('<@${mention.userId}');
        if (_label(mention.name) case final label?) body.write('\\|$label');
        body.write('>');
      }
      from = mention.end;
    }
    body.write(text.substring(from));
    return '$body';
  }

  /// [name] as a mention's label, or null for one the server wouldn't read as
  /// one: it names the person by their id all the same.
  static String? _label(String name) {
    if (name.trim().isEmpty ||
        name.length > maxLabelLength ||
        _notInLabel.hasMatch(name)) {
      return null;
    }
    return _escaped(name);
  }

  static String _escaped(String name) =>
      name.replaceAllMapped(_punctuation, (match) => '\\${match[0]}');

  /// What would end the label, have Markdown make a link of it, or end code
  /// that a backtick before it might have begun.
  static final RegExp _notInLabel = RegExp(
    r'[@<>|`\n\r\u{2028}\u{2029}\u{85}\v\f]|://|www\.',
    caseSensitive: false,
    unicode: true,
  );

  /// Every ASCII punctuation mark, each of which Markdown lets be escaped.
  static final RegExp _punctuation = RegExp(r'[!-/:-@\[-`{-~]');

  @override
  List<Object?> get props => [text, mentions];

  /// Leaves out what was typed.
  @override
  String toString() =>
      'ChatDraft(mentions: ${[for (final each in mentions) each.userId]})';
}

/// Where a text's mentions are only text: in code, as the server reads
/// Markdown, and after a backslash, which asks for what follows it as text.
/// The server itself would read a mention there.
class _Literal {
  /// A line may end in any of the three ways Markdown lets it. Each is read as
  /// a line feed, with a space before it where it was two characters, so that
  /// every offset stays as it is in [text].
  _Literal(String text)
    : _text = text.replaceAll('\r\n', ' \n').replaceAll('\r', '\n') {
    if (_mayHoldCode.hasMatch(_text)) _read();
  }

  static final RegExp _mayHoldCode = RegExp('`|~~~|\t|    ');

  final String _text;
  final List<({int start, int end})> _code = [];

  bool has(int offset) => _isEscaped(offset) || isCode(offset);

  bool isCode(int offset) =>
      _code.any((range) => offset >= range.start && offset < range.end);

  bool _isEscaped(int offset) {
    var slashes = 0;
    while (slashes < offset && _text[offset - 1 - slashes] == r'\') {
      slashes++;
    }
    return slashes.isOdd;
  }

  static final RegExp _fence = RegExp(r'^(`{3,}|~{3,})(.*)$');
  static final RegExp _item = RegExp(r'^(?:[-*+]|(\d{1,9})[.)])(?= |$)');
  static final RegExp _heading = RegExp(r'^#{1,6}(?: |$)');
  static final RegExp _underline = RegExp(r'^(?:=+|-+) *$');
  static final RegExp _rule = RegExp(
    r'^(?:(?:\* *){3,}|(?:- *){3,}|(?:_ *){3,})$',
  );
  static final RegExp _tableRule = RegExp(
    r'^\|? *:?-+:? *(?:\| *:?-+:? *)*\|?$',
  );

  /// Reads the text as CommonMark does, a line at a time: through the quotes
  /// and list items the line goes on with, and those it opens, to what is
  /// left, which is code, or belongs to a paragraph that can hold code.
  void _read() {
    // Those open: how far a list item's content is indented, or null for a
    // quote.
    final open = <int?>[];
    int? paragraph;
    // The line before, where the paragraph goes on from it: a table's header,
    // should a delimiter row follow.
    ({int at, String text})? above;
    // Where the paragraph's rows start, once it has a table.
    int? rows;
    // Whether the last item opened has had nothing in it.
    var empty = false;
    // Whether the line before was indented code, which a list interrupts by the
    // rules it interrupts a paragraph by.
    var indented = false;
    String? fence;
    var at = 0;

    void endParagraph() {
      if (paragraph case final start?) {
        _spans(start, rows ?? at);
        if (rows case final rows?) _rowSpans(rows, at);
      }
      paragraph = null;
      above = null;
      rows = null;
    }

    for (final source in _text.split('\n')) {
      final end = at + source.length;
      final line = _Line(source);

      var kept = 0;
      while (kept < open.length && line.goesOn(open[kept])) {
        kept++;
      }

      if (fence case final mark? when kept == open.length) {
        // A line of a fence, or the end of it.
        final match = _fence.firstMatch(line.rest);
        final closes =
            line.indent < 4 &&
            match != null &&
            match[1]!.startsWith(mark) &&
            match[2]!.trim().isEmpty;
        _code.add((start: at, end: end));
        if (closes) fence = null;
        at = end + 1;
        continue;
      }
      fence = null;

      if (line.isBlank) {
        endParagraph();
        indented = false;
        // It ends a quote, and an item that began with nothing.
        open.length = kept;
        if (empty && kept > 0) open.removeLast();
        empty = false;
        at = end + 1;
        continue;
      }

      final follows = indented || (paragraph != null && rows == null);
      indented = false;
      var opened = false;
      void opens(int? container) {
        if (!opened) {
          endParagraph();
          open.length = kept;
          opened = true;
        }
        open.add(container);
      }

      final underlines =
          paragraph != null &&
          kept == open.length &&
          line.indent < 4 &&
          _underline.hasMatch(line.rest);
      while (!underlines && line.indent < 4) {
        final rest = line.rest;
        if (rest.startsWith('>')) {
          opens(null);
          line.goesOn(null);
          continue;
        }
        final item = _rule.hasMatch(rest) ? null : _item.firstMatch(rest);
        if (item == null) break;
        final interrupts = follows && !opened && kept == open.length;
        final number = item[1];
        if (interrupts &&
            (rest.substring(item.end).trim().isEmpty ||
                (number != null && int.parse(number) != 1))) {
          break;
        }
        opens(line.takeItem(item.end));
      }

      final rest = line.rest;
      final fenced = line.indent < 4 ? _fence.firstMatch(rest) : null;
      empty = rest.isEmpty;
      if (empty) {
        // Nothing to read.
      } else if (underlines) {
        endParagraph();
      } else if (line.indent >= 4 && (paragraph == null || rows != null)) {
        endParagraph();
        if (!opened) open.length = kept;
        indented = true;
        _code.add((start: at, end: end));
      } else if (fenced != null &&
          !(fenced[1]!.startsWith('`') && fenced[2]!.contains('`'))) {
        endParagraph();
        if (!opened) open.length = kept;
        fence = fenced[1];
        _code.add((start: at, end: end));
      } else if (line.indent < 4 &&
          (_heading.hasMatch(rest) || _rule.hasMatch(rest))) {
        endParagraph();
        if (!opened) open.length = kept;
        _spans(at, end);
      } else {
        // A table's rows don't go on past the end of its quote or item.
        if (rows != null && kept < open.length) endParagraph();
        if (paragraph == null) {
          if (!opened) open.length = kept;
          paragraph = at;
        } else if (above case final header?
            when rows == null &&
                line.indent < 4 &&
                _tableRule.hasMatch(rest.trimRight()) &&
                _columns(header.text) == _columns(rest)) {
          rows = header.at;
        }
        above = (at: at, text: rest);
      }
      at = end + 1;
    }
    at = _text.length;
    endParagraph();
  }

  /// How many cells the table row [row] has.
  static int _columns(String row) {
    final text = row.trim();
    final bars = _bars(text).toList();
    return bars.length +
        1 -
        (bars.contains(0) ? 1 : 0) -
        (text.length > 1 && bars.contains(text.length - 1) ? 1 : 0);
  }

  /// Where [row]'s cells are parted: at each bar with no backslash before it,
  /// in code too.
  static Iterable<int> _bars(String row) => _bar
      .allMatches(row)
      .where((match) => match[0] == '|')
      .map((match) => match.start);

  static final RegExp _bar = RegExp(r'\\[\\|]|\|');

  /// Adds the code in each cell of the table's rows from [start] to [end].
  /// None goes on into another cell.
  void _rowSpans(int start, int end) {
    var at = start;
    for (final row in _text.substring(start, end).split('\n')) {
      var cell = at;
      for (final bar in _bars(row)) {
        _spans(cell, at + bar);
        cell = at + bar + 1;
      }
      _spans(cell, at + row.length);
      at += row.length + 1;
    }
  }

  /// Adds the code between runs of backticks of one length, from [start] to
  /// [end], a paragraph or a cell of a table.
  void _spans(int start, int end) {
    int run(int from) {
      var to = from;
      while (to < end && _text[to] == '`') {
        to++;
      }
      return to - from;
    }

    var at = start;
    while (at < end) {
      if (_text[at] == r'\') {
        at += 2;
        continue;
      }
      final length = run(at);
      if (length == 0) {
        at++;
        continue;
      }
      var close = at + length;
      while (close < end) {
        final other = run(close);
        if (other == length) break;
        close += other == 0 ? 1 : other;
      }
      if (close < end) {
        _code.add((start: at, end: close + length));
        at = close + length;
      } else {
        at += length;
      }
    }
  }
}

/// What is left of a line of Markdown as it is read from its start. A tab goes
/// to the next column of four, as it is columns that an indent is counted in.
class _Line {
  _Line(String source) : _left = _spaced(source);

  static String _spaced(String source) {
    if (!source.contains('\t')) return source;
    return source
        .split('\t')
        .reduce((line, next) => '$line${' ' * (4 - line.length % 4)}$next');
  }

  static final RegExp _spaces = RegExp('^ *');

  String _left;

  int get indent => _spaces.firstMatch(_left)!.end;

  /// What is left, without its indent.
  String get rest => _left.substring(indent);

  bool get isBlank => _left.trim().isEmpty;

  /// Reads past what goes on with [container], a list item whose content is
  /// indented so far, or with null a quote. False where the line doesn't.
  bool goesOn(int? container) {
    if (container == null) {
      if (indent > 3 || !rest.startsWith('>')) return false;
      _left = rest.substring(1);
      if (_left.startsWith(' ')) _left = _left.substring(1);
      return true;
    }
    if (isBlank) return true;
    if (indent < container) return false;
    _left = _left.substring(container);
    return true;
  }

  /// Reads past a list item's marker, [length] long, and answers how far the
  /// item's content is indented.
  int takeItem(int length) {
    final before = indent + length;
    _left = rest.substring(length);
    // More than four spaces are one, and an indent.
    final gap = isBlank || indent > 4 ? 1 : indent;
    _left = isBlank ? '' : _left.substring(gap);
    return before + gap;
  }
}
