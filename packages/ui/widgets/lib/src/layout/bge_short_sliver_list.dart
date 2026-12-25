import 'package:flutter/widgets.dart';

/// A short sliver list whose rows are all built at once, where a sliver list
/// builds them as they scroll near the view (#1381).
///
/// For a list that is short by design, a few dozen rows at most, and whose
/// rows must be able to take focus while they are off screen. Customize home
/// page is the case: Hide and Add move a section's row to another group and
/// hand it focus there, and focus lands only on a row that is built. A list
/// that is paged, or as long as the user's data, is a `BgeKeyedSliverList`.
///
/// What that gives a list, kept: each row is keyed by what it shows, so it
/// keeps its state as rows above it come and go (#549), and each is an item
/// of the page's list, counted on from the rows above this list
/// ([firstIndex]), so a screen reader says "3 of 9". The page still passes
/// the whole count as its `semanticChildCount`.
class BgeShortSliverList extends StatelessWidget {
  const BgeShortSliverList({
    required this.rows,
    this.firstIndex = 0,
    super.key,
  });

  /// The rows, in order, each with the key that identifies what it shows from
  /// one build to the next. The list puts the key on a wrapper round the row,
  /// so the row doesn't carry it too. The keys are unique among the rows.
  final List<(Key, Widget)> rows;

  /// The first row's place among the page's items: how many items the lists
  /// above this one hold.
  final int firstIndex;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, (key, row)) in rows.indexed)
          IndexedSemantics(key: key, index: firstIndex + index, child: row),
      ],
    ),
  );
}
