import 'package:flutter/material.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One household: a control when it can open something, content when it
/// cannot — see `HouseholdListScreen`.
class HouseholdRow extends StatelessWidget {
  const HouseholdRow({required this.household, this.onOpen, super.key});

  final Household household;
  final void Function(BuildContext context, String householdId)? onOpen;

  /// Local work the server has not acknowledged: created offline
  /// ([Household.isLocalOnly]) or edited since ([Household.isDirty]).
  ///
  /// One badge for both, deliberately (#269): a created household stays
  /// local-only until the queue delivers it, which can be indefinitely when
  /// the server refused it and its op is parked for a retry by hand (#121),
  /// and a list that silently shows a household the server has never heard
  /// of is worse than no list. [BgeSyncBadge] says it (#47), and says
  /// "Couldn't sync" instead when the household's queued op is stuck.
  bool get _unsynced => household.isLocalOnly || household.isDirty;

  @override
  Widget build(BuildContext context) {
    final l10n = HouseholdLocalizations.of(context);
    final syncState = BgeSyncStatusScope.stateOf(
      context,
      recordId: household.id,
      unsynced: _unsynced,
    );
    final description = household.description;
    final hasDescription = description != null && description.isNotEmpty;
    final open = onOpen;

    // MergeSemantics rather than a Semantics container, and it is the tap
    // target that forces the change. A tappable ListTile builds an InkWell,
    // and that InkWell publishes its OWN semantics node — so the node
    // carrying the tap action stopped being the node carrying the name and
    // the badge, and a screen reader read an unlabelled button followed by
    // loose text. Merging collapses the pair back into the single node the
    // row has always been.
    //
    // Nothing here declares `button`: the tile is a control exactly when it
    // has an `onTap`, and letting the InkWell's own semantics say so keeps
    // one source of truth instead of two that can disagree.
    return BgeOutlinedRow(
      child: MergeSemantics(
        child: BgeRowFocusRing(
          builder: (context, row) => ListTile(
            focusNode: row.focusNode,
            onFocusChange: row.onFocusChange,
            focusColor: row.focusColor,
            // The tap target, the focus stop and the keyboard activation all
            // come from this one callback — ListTile builds an InkWell when it
            // has an onTap and nothing when it does not, which is exactly the
            // inert row #269 wanted.
            onTap: row.onTap(
              open == null ? null : () => open(context, household.id),
            ),
            title: Text(household.name),
            // The badge sits UNDER the name, not in `ListTile.trailing`.
            //
            // Trailing is a fixed slot measured against the tile width, and
            // "Not yet synced" at the 200% text scale this app guarantees
            // (`BgeTextScale.maxScaleFactor`) is wider than a phone row has to
            // spare — Flutter asserts *Trailing widget consumes the entire tile
            // width* and the row fails to lay out. It fires from 1.6× on a
            // 360dp window, so it is the ordinary large-text setting rather
            // than the extreme.
            //
            // Constraining the slot instead would have kept the position and
            // truncated the words, which is the one thing this badge cannot
            // afford to lose: it is the whole reason the state is not conveyed
            // by colour.
            subtitle: hasDescription || syncState != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasDescription) Text(description),
                      if (syncState != null) ...[
                        if (hasDescription) const BgeGap.xs(),
                        BgeSyncBadge(
                          state: syncState,
                          label: _syncLabel(l10n, syncState),
                        ),
                      ],
                    ],
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// The words for [state] on a household row's badge (#47).
String _syncLabel(HouseholdLocalizations l10n, BgeSyncState state) =>
    switch (state) {
      BgeSyncState.waiting => l10n.householdListNotSynced,
      BgeSyncState.stuck => l10n.householdListCouldNotSync,
    };
