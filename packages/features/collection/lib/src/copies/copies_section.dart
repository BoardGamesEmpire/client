import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/copies/condition_label.dart';
import 'package:game_collection/src/copies/copy_row_shell.dart';
import 'package:game_collection/src/copies/edition_label.dart';
import 'package:game_collection/src/entry/collection_entry_state.dart';
import 'package:game_collection/src/sync_label.dart';
import 'package:game_collection/src/values/partial_date_format.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The copies of one collection entry, on its page (#1134): a heading that
/// counts them, a row for each one this device holds, and "Add a copy".
///
/// ## A row
///
/// Its edition and the edition's year, else its place in the list, "Copy 2".
/// Then, as each is known, its condition, where the entry is physical, and
/// when it was acquired, as exactly as that is known. A copy the server has
/// yet to get carries the sync badge. What the owner paid, what it is worth,
/// where it came from and the note stay off the row: they are on the copy's
/// own page.
///
/// A screen reader hears one node a row: the copy's place among the copies
/// owned first, which makes every row's name its own, then the same facts.
///
/// ## Copies not cached yet
///
/// The entry counts the copies owned, and this device can hold fewer: one
/// cached before copies were has none until a refresh brings them. A line
/// under the rows says so while any is missing. Before the copies have been
/// read there is neither a row nor the line.
///
/// The count and the copies are two reads, so a copy can be listed just
/// before it is counted. The heading then counts what is listed. A copy that
/// is counted just before it is listed shows the line for as long.
///
/// A row kept though its copy has gone ([CollectionEntryCopy.kept]) is drawn
/// and counted beside the copies owned. It stands in for none of them, listed
/// or not cached.
///
/// ## Where rows keep their place
///
/// Each row is keyed by [CollectionEntryCopy.rowId], the id its copy was first
/// listed under, so it keeps its state, focus included, as rows above it come
/// and go, and as its own copy takes the id the server gave it.
///
/// The rows are laid out whole: an entry owns at most
/// `GameCollectionRepository.maxCopies`.
///
/// ## Where a row's focus goes with it
///
/// A row whose copy goes hands the focus it has to the next row still there,
/// else to the one before it, else to "Add a copy", so a user stays among the
/// copies. So does the row whose copy's page has closed, its copy removed from
/// there, whether or not it had the focus: a screen reader's tap gives it
/// none. The removal may land after the return, and counts until the user
/// moves on ([BgeOpenedRowWatch], #1361). Focus anywhere else on the page is
/// left alone.
///
/// While the rows are [held], the focus is with the `BgeFocusPark` round the
/// row, and goes on to the one round the next control (#1354).
///
/// A section beside it hands the focus in through [focus]: "Past copies" does,
/// for a copy brought back from its page (#1134).
class CopiesSection extends StatefulWidget {
  const CopiesSection({
    required this.entry,
    required this.copies,
    required this.held,
    this.onOpenCopy,
    this.onAddCopy,
    this.focus,
    super.key,
  });

  /// Key on "Add a copy".
  static const Key addKey = Key('collection_copies.add');

  /// Key on the line for copies not cached yet.
  static const Key notCachedKey = Key('collection_copies.not_cached');

  /// Per-row key: `collection_copies.row_<rowId>`.
  static Key rowKey(String rowId) => Key('collection_copies.row_$rowId');

  /// The entry the copies are of.
  final GameCollection entry;

  /// The copies held, in the order they are listed, or null until they have
  /// been read.
  final List<CollectionEntryCopy>? copies;

  /// Whether the rows and "Add a copy" do nothing for now, as while the
  /// entry's removal runs. They stay in place, disabled, and a `BgeFocusPark`
  /// round each keeps the focus it had until it is available again, since no
  /// press of its own made it unavailable (STYLE_GUIDE §5, #1191, #1354).
  final bool held;

  /// Opens a copy's own page, called with a context in the section and the
  /// copy's id as it is now. Null leaves the rows inert content.
  final void Function(BuildContext context, String copyId)? onOpenCopy;

  /// Asks for another copy, called with a context in the section. "Add a
  /// copy" is there only when this is set.
  final void Function(BuildContext context)? onAddCopy;

  /// Where a section beside this one finds a copy's row, to hand the focus
  /// to it, or null where none does.
  final CopiesSectionFocus? focus;

  @override
  State<CopiesSection> createState() => _CopiesSectionState();
}

/// The way into a [CopiesSection]'s focus from beside it (#1134), which the
/// page holding both makes and gives to each, for as long as both are there.
class CopiesSectionFocus {
  _CopiesSectionState? _section;

  /// The node of the row that lists the copy [copyId] as owned, else "Add a
  /// copy"'s, else null: where focus goes for a copy that is owned again. It
  /// can be held, and is then for [BgeFocusPark.orParked].
  FocusNode? rowOrAdd(String copyId) => _section?._rowOrAdd(copyId);
}

class _CopiesSectionState extends State<CopiesSection> {
  /// Each row's node, by its [CollectionEntryCopy.rowId]. The rows own them.
  final Map<String, FocusNode> _rowFocus = {};

  final FocusNode _addFocus = FocusNode(debugLabel: 'Add a copy');

  /// On the row whose copy's page was opened from here.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (rowId) => widget.copies == null
        ? BgeRowStanding.unknown
        : _rowIds.contains(rowId)
        ? BgeRowStanding.listed
        : BgeRowStanding.gone,
    target: _firstLeft,
  );

  /// Whether a row was pressed in this frame.
  bool _opening = false;

  List<String> get _rowIds => _rowIdsOf(widget);

  @override
  void initState() {
    super.initState();
    widget.focus?._section = this;
  }

  static List<String> _rowIdsOf(CopiesSection section) => [
    for (final row in section.copies ?? const <CollectionEntryCopy>[])
      row.rowId,
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void didUpdateWidget(CopiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focus != widget.focus) {
      if (oldWidget.focus?._section == this) oldWidget.focus?._section = null;
      widget.focus?._section = this;
    }
    final before = _rowIdsOf(oldWidget);
    final now = _rowIds;
    if (listEquals(before, now)) return;
    _watch.listChanged(before: before);
    final left = before
        .where(
          (rowId) =>
              !now.contains(rowId) && BgeFocusPark.hasFocusOf(_rowFocus[rowId]),
        )
        .firstOrNull;
    if (left == null) return;
    handFocusOnAfterFrame(
      context,
      to: () => _firstLeft(rowsAround(before, left)),
    );
  }

  /// The first of [candidates] still listed, else any row, else "Add a copy":
  /// what takes the focus of a row that has gone. Null where there is none of
  /// them, and where it is held: the park round it has then taken the focus.
  FocusNode? _firstLeft(List<String> candidates) {
    final rowIds = _rowIds;
    final rowId =
        candidates.where(rowIds.contains).firstOrNull ?? rowIds.firstOrNull;
    return BgeFocusPark.orParked(
      rowId != null
          ? _rowFocus[rowId]
          : widget.onAddCopy == null
          ? null
          : _addFocus,
    );
  }

  /// See [CopiesSectionFocus.rowOrAdd]. A row that opens nothing takes no
  /// focus. One that is held is still the copy's place.
  FocusNode? _rowOrAdd(String copyId) {
    final row = widget.copies
        ?.where((row) => !row.kept && row.copy.id == copyId)
        .firstOrNull;
    final node = row == null ? null : _rowFocus[row.rowId];
    if (node != null && widget.onOpenCopy != null) return node;
    return widget.onAddCopy == null ? null : _addFocus;
  }

  @override
  void dispose() {
    if (widget.focus?._section == this) widget.focus?._section = null;
    _watch.dispose();
    _addFocus.dispose();
    super.dispose();
  }

  /// Opens [row]'s copy, unless one is being opened.
  ///
  /// A router's page is there a frame after its push, and till then nothing
  /// says it is coming. By the end of that frame it is over this one, or never
  /// will be, as where the push failed or led elsewhere, and the rows open
  /// again.
  void _open(CollectionEntryCopy row) {
    if (_opening || anyRouteOver(context)) return;
    _opening = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _opening = false)
      ..ensureVisualUpdate();
    _watch.open(
      row.rowId,
      focused: _rowFocus[row.rowId]?.hasFocus ?? false,
    );
    widget.onOpenCopy!(context, row.copy.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);
    final CopiesSection(:entry, :copies, :held) = widget;
    final listed = copies?.length ?? 0;
    final kept = copies?.where((row) => row.kept).length ?? 0;
    final owned = math.max(entry.quantity, listed - kept) + kept;
    final opens = widget.onOpenCopy != null;
    final add = widget.onAddCopy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgeHeading(
          l10n.collectionCopiesHeading(owned),
          headingLevel: 2,
          style: theme.textTheme.titleMedium,
        ),
        const BgeGap.sm(),
        // Their own column, so what comes and goes under them moves none.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, row) in (copies ?? const []).indexed)
              _CopyRow(
                key: CopiesSection.rowKey(row.rowId),
                rowId: row.rowId,
                focusNodes: _rowFocus,
                copy: row.copy,
                entry: entry,
                number: index + 1,
                owned: owned,
                held: held,
                onOpen: opens ? () => _open(row) : null,
              ),
          ],
        ),
        if (copies != null && listed < owned)
          Text(
            key: CopiesSection.notCachedKey,
            l10n.collectionCopiesNotCached,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        if (add != null) ...[
          const BgeGap.sm(),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MergeSemantics(
              child: Semantics(
                // Disabled, the merged node says so itself, for the
                // text-contrast check (#1123).
                enabled: held ? false : null,
                child: BgeFocusPark(
                  child: BgeInertButton(
                    inert: false,
                    label: l10n.collectionCopiesAdd,
                    focusNode: _addFocus,
                    onPressed: held ? null : () => add(context),
                    builder: (context, focusNode, onPressed) => OutlinedButton(
                      key: CopiesSection.addKey,
                      focusNode: focusNode,
                      onPressed: onPressed,
                      child: Text(l10n.collectionCopiesAdd),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// One copy, as an outlined row (#647) that opens its page, in the shell a
/// past copy's row shares ([CopyRowShell]).
///
/// While [held] the row is disabled, and its place is kept for the focus it
/// had (#1354).
class _CopyRow extends StatefulWidget {
  const _CopyRow({
    required this.rowId,
    required this.focusNodes,
    required this.copy,
    required this.entry,
    required this.number,
    required this.owned,
    required this.held,
    required this.onOpen,
    super.key,
  });

  /// The row's own id, which its key says too.
  final String rowId;

  /// Where the row keeps its focus node, under its id, for as long as it is
  /// there.
  final Map<String, FocusNode> focusNodes;

  final CollectionCopy copy;
  final GameCollection entry;

  /// The copy's place in the list, from 1.
  final int number;

  /// The copies the entry owns, listed or not, and the rows kept beside them.
  final int owned;

  final bool held;

  /// Null for a row that opens nothing, and is no control.
  final VoidCallback? onOpen;

  @override
  State<_CopyRow> createState() => _CopyRowState();
}

class _CopyRowState extends State<_CopyRow> {
  // Owned here so that the section can hand the row focus, and tell whether it
  // has it.
  final FocusNode _focusNode = FocusNode(debugLabel: 'Collection copy');

  @override
  void initState() {
    super.initState();
    widget.focusNodes[widget.rowId] = _focusNode;
  }

  @override
  void dispose() {
    widget.focusNodes.remove(widget.rowId);
    _focusNode.dispose();
    super.dispose();
  }

  /// Where the copy stands on its way to the server, or null once it has it.
  ///
  /// Looked up under the copy's own id, which a stuck add names beside its
  /// entry's. The entry's is there while any change to it is stuck, and this
  /// copy's add may only be waiting.
  BgeSyncState? _syncState(BuildContext context) => widget.copy.isLocalOnly
      ? BgeSyncStatusScope.stateOf(
          context,
          recordId: widget.copy.id,
          unsynced: true,
        )
      : null;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final copy = widget.copy;
    final edition = editionLabel(l10n, copy.release);
    // The server takes one for a physical copy only.
    final condition = switch (widget.entry.medium) {
      GameMedium.physical => copy.condition,
      GameMedium.digital => null,
    };
    final acquiredOn = copy.acquiredOn;
    final details = [
      if (condition != null) conditionLabel(l10n, condition),
      if (acquiredOn != null)
        l10n.collectionCopyAcquired(
          formatPartialDate(acquiredOn, l10n.localeName),
        ),
    ];
    final syncState = _syncState(context);
    final syncWords = syncState == null ? null : syncLabel(l10n, syncState);
    final spoken = [
      l10n.collectionCopyPosition(widget.number, widget.owned),
      ?edition,
      if (condition != null)
        l10n.collectionCopyConditionSpoken(conditionLabel(l10n, condition)),
      if (acquiredOn != null)
        l10n.collectionCopyAcquired(
          spokenPartialDate(acquiredOn, l10n.localeName),
        ),
      ?syncWords,
    ].join(l10n.collectionListDetailSpokenSeparator);

    return CopyRowShell(
      focusNode: _focusNode,
      label: spoken,
      held: widget.held,
      onOpen: widget.onOpen,
      title: Text(edition ?? l10n.collectionCopyNumbered(widget.number)),
      subtitle: details.isEmpty && syncState == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (details.isNotEmpty)
                  Text(details.join(l10n.collectionListDetailSeparator)),
                if (syncState != null) ...[
                  if (details.isNotEmpty) const BgeGap.xs(),
                  BgeSyncBadge(state: syncState, label: syncWords!),
                ],
              ],
            ),
    );
  }
}
