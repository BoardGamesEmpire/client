import 'package:flutter/material.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A section under a heading that folds it and unfolds it (#595).
///
/// The heading is one button, with an expanded state and [spokenTitle] for
/// its words ("Catan, 12 expansions, expanded"), and a chevron at its end
/// that turns as the section folds. Its host holds [folded] and gets each
/// press through [onFoldedChanged]. #595's pop-up heads each picked game's
/// expansions with one; #1047's family sections are meant to share it.
///
/// The heading is a button and not a heading as well. Flutter's web engine
/// gives a node one role, and a heading's role wins there, which would take
/// the button's press away; a heading level around the button would be a
/// node of its own. A screen reader finds the sections by their buttons.
///
/// ## Focus
///
/// Unfolding moves no focus. Folding while focus is inside [child] moves it
/// to the heading, as [child] leaves the tree: otherwise it would fall back
/// to whatever the page focused before, away from the user's place. The
/// heading is ringed on keyboard focus, as a checklist's rows are.
///
/// ## Motion
///
/// [child] goes from the tree as soon as the section folds, and the room it
/// took closes over [BgeTokens.motionShort]. Under reduced motion the room
/// closes at once, with no `AnimatedSize` (which can't run for no time), and
/// the chevron turns at once. The two build different trees, so turning
/// reduced motion on or off while the section shows builds [child] again.
class CatalogFoldSection extends StatefulWidget {
  const CatalogFoldSection({
    required this.title,
    required this.folded,
    required this.onFoldedChanged,
    required this.child,
    this.spokenTitle,
    this.subtitle,
    this.headingFocusNode,
    this.subtitleRoom,
    super.key,
  });

  /// The heading's words, drawn.
  final String title;

  /// What a screen reader says for the heading, when it differs from
  /// [title], such as "Catan, 12 expansions".
  final String? spokenTitle;

  /// A line under the title, such as where a folded section's import stands.
  /// Part of the heading's one node.
  final String? subtitle;

  /// Whether the section is folded: its heading alone.
  final bool folded;

  /// Called with the folded state a press on the heading asks for.
  final ValueChanged<bool> onFoldedChanged;

  /// The section's content, dropped from the tree while [folded].
  final Widget child;

  /// The longest words [subtitle] can come to, whose height the heading keeps
  /// for it, drawn by no one. A count that grows longer as rows under it are
  /// ticked then moves no row from under a pointer (#1047). Null keeps only
  /// what [subtitle] needs.
  final String? subtitleRoom;

  /// The heading's focus node, for a host that hands focus to the heading, or
  /// null for one the section keeps. The host disposes of its own.
  final FocusNode? headingFocusNode;

  /// Key on the heading's tile, inside each section: find it as a
  /// descendant of the section.
  static const Key headingKey = Key('catalog_fold.heading');

  /// Gives the heading of the section around [context] focus, where focus is
  /// in that section's content. Content about to take its focused control
  /// away calls this first. Does nothing where no section is around it.
  static void focusHeadingIfFocusWithin(BuildContext context) {
    final section = context.findAncestorStateOfType<_CatalogFoldSectionState>();
    if (section != null && section._contentNode.hasFocus) {
      section._headingNode.requestFocus();
    }
  }

  @override
  State<CatalogFoldSection> createState() => _CatalogFoldSectionState();
}

class _CatalogFoldSectionState extends State<CatalogFoldSection> {
  /// The section's own node, made the first time the host gives none.
  FocusNode? _ownHeadingNode;

  FocusNode get _headingNode =>
      widget.headingFocusNode ??
      (_ownHeadingNode ??= FocusNode(debugLabel: 'CatalogFoldSection.heading'));

  /// Above [CatalogFoldSection.child], to tell whether focus is inside it.
  /// Not a focus stop itself.
  final _contentNode = FocusNode(
    debugLabel: 'CatalogFoldSection.content',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void didUpdateWidget(CatalogFoldSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Read while the child is still in the tree. The request waits for the
    // frame's end, after the child and its focus have gone, so nothing the
    // child does as it leaves comes after it. A section unfolded again in
    // that frame keeps the focus where it is.
    if (widget.folded && !oldWidget.folded && _contentNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.folded) _headingNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _ownHeadingNode?.dispose();
    _contentNode.dispose();
    super.dispose();
  }

  void _toggle() => widget.onFoldedChanged(!widget.folded);

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final duration = BgeMotion.durationOf(context, tokens.motionShort);
    final folded = widget.folded;

    // One node: the tile's tap and focus, the words and the state. The
    // chevron is drawn only; the expanded state says what it shows.
    final heading = MergeSemantics(
      child: Semantics(
        button: true,
        expanded: !folded,
        child: BgeRowFocusRing(
          focusNode: _headingNode,
          builder: (context, row) => ListTile(
            key: CatalogFoldSection.headingKey,
            focusNode: row.focusNode,
            onFocusChange: row.onFocusChange,
            focusColor: row.focusColor,
            onTap: row.onTap(_toggle),
            title: Text(
              widget.title,
              semanticsLabel: widget.spokenTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            subtitle: switch ((widget.subtitle, widget.subtitleRoom)) {
              (null, _) => null,
              (final subtitle?, null) => Text(subtitle),
              (final subtitle?, final room?) => Stack(
                children: [
                  // Takes its room, and is neither seen nor heard.
                  Visibility(
                    visible: false,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Text(room),
                  ),
                  Text(subtitle),
                ],
              ),
            },
            // Down while folded, up while open. A zero duration under
            // reduced motion turns it at once.
            trailing: AnimatedRotation(
              turns: folded ? 0 : 0.5,
              duration: duration,
              curve: BgeMotion.standard,
              child: const Icon(Icons.expand_more),
            ),
          ),
        ),
      ),
    );

    final content = folded
        ? const SizedBox(width: double.infinity)
        : Focus(
            focusNode: _contentNode,
            includeSemantics: false,
            child: widget.child,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        heading,
        // A zero-duration AnimatedSize asserts as its child's size changes:
        // under reduced motion the change is simply the layout.
        if (duration == Duration.zero)
          content
        else
          AnimatedSize(
            duration: duration,
            curve: BgeMotion.standard,
            alignment: AlignmentDirectional.topStart,
            child: content,
          ),
      ],
    );
  }
}
