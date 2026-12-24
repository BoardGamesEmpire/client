import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/expansions/expansion_checklist.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_cubit.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_state.dart';
import 'package:game_catalog/src/families/family_checklists_cubit.dart';
import 'package:game_catalog/src/widgets/catalog_fold_section.dart';
import 'package:game_catalog/src/widgets/import_checklist_rows.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the [FamilyChecklistSections] remember of themselves. A host that
/// takes the sections down and puts them back, as an import refused for too
/// many games does, keeps one, so they come back as they were.
class FamilySectionFolds {
  /// Whether the Expansions section is folded. It starts open.
  bool expansionsFolded = false;

  /// The families unfolded, by their ids. Each starts folded.
  final Set<String> unfolded = {};

  /// Whether the expansions read has ended once, so the families may list
  /// their games.
  bool expansionsEnded = false;
}

/// A search result's quick look's foldable sections (#1047): **Expansions**,
/// open at first, over its [ExpansionChecklist], then one for each family the
/// game is in, folded at first, over the games it lists.
///
/// Not a scrollable: a column, for the scroll view that hosts it. Its owner
/// calls both cubits' `load`, and tells the families which games the
/// expansions read listed ([FamilyChecklistsCubit.hideExpansions]).
///
/// ## The headings
///
/// Each heading is a [CatalogFoldSection]'s button, over a line counting the
/// rows listed, and those ticked once there are any, so a folded section still
/// says what it holds. The heading keeps the room that line can come to, so a
/// tick moves no row. A family not read to its end counts "more than" what it
/// lists, and one listing nothing while more may follow counts nothing.
///
/// ## While things are read
///
/// A family's rows wait until the expansions read has ended, so none is listed
/// only to be taken away as an expansion. Where that read failed or was
/// refused, the families list everything.
///
/// While the families are read, a line says so where they will be. A game in
/// no family draws nothing. Where they couldn't be read, an error says so,
/// with a Try again that stays while it reads.
///
/// A family's next page is read by Show more ([BgeLoadMoreFooter]).
///
/// ## Focus
///
/// A focused control that leaves hands its focus on (STYLE_GUIDE §5): a row
/// that turns out to be an expansion to its family's heading, Show more at a
/// family's end to the first row it added, the families' Try again to the
/// first family's heading, and a section the server refuses to the nearest
/// heading left. The expansions' Try again is the [ExpansionChecklist]'s to
/// hand on.
class FamilyChecklistSections extends StatefulWidget {
  const FamilyChecklistSections({
    required this.expansions,
    required this.families,
    required this.sourceNames,
    required this.subject,
    this.folds,
    super.key,
  });

  final ExpansionChecklistCubit expansions;
  final FamilyChecklistsCubit families;

  /// DataGateway names by id, for the expansions' headings and notes.
  final Map<String, String> sourceNames;

  /// The game whose expansions and families these are, for a screen reader:
  /// see [ExpansionChecklist.subject].
  final String subject;

  /// What is folded, kept by the host. Null keeps it here.
  final FamilySectionFolds? folds;

  /// The Expansions section, heading and all.
  static const Key expansionsKey = Key('family_sections.expansions');

  /// The families' Try again, after they couldn't be read.
  static const Key retryKey = Key('family_sections.retry');

  /// A family's section, heading and all.
  static Key sectionKey(String familyExternalId) =>
      ValueKey('family-section-$familyExternalId');

  static Key selectAllKey(String familyExternalId) =>
      ValueKey('family-select-all-$familyExternalId');

  static Key rowKey(String familyExternalId, String externalId) =>
      ValueKey('family-row-$familyExternalId-$externalId');

  static Key showMoreKey(String familyExternalId) =>
      ValueKey('family-show-more-$familyExternalId');

  @override
  State<FamilyChecklistSections> createState() =>
      _FamilyChecklistSectionsState();
}

/// The focus nodes of one family's section.
class _FamilyNodes {
  final FocusNode heading = FocusNode(debugLabel: 'family heading');

  /// Above the section, to tell whether focus is inside it.
  final FocusNode section = _wrapper('family section');

  /// Above Show more, to tell whether it has focus.
  final FocusNode showMore = _wrapper('family show more');

  static FocusNode _wrapper(String label) => FocusNode(
    debugLabel: label,
    canRequestFocus: false,
    skipTraversal: true,
  );

  void dispose() {
    heading.dispose();
    section.dispose();
    showMore.dispose();
  }
}

class _FamilyChecklistSectionsState extends State<FamilyChecklistSections> {
  late final FamilySectionFolds _folds = widget.folds ?? FamilySectionFolds();

  final FocusNode _expansionsHeading = FocusNode(
    debugLabel: 'expansions heading',
  );
  final FocusNode _expansionsSection = _FamilyNodes._wrapper(
    'expansions section',
  );
  final FocusNode _failure = _FamilyNodes._wrapper('families failure');
  final Map<String, _FamilyNodes> _nodes = {};

  /// The row Show more's last page hands focus to, and its node.
  (String, String)? _landing;
  final FocusNode _landingNode = FocusNode(debugLabel: 'family landing row');

  /// The families as last heard of.
  late FamilyChecklistsState _heard;

  /// Why the families couldn't be read, last time they answered, so a read
  /// since is a retry. Null where they could.
  late FamilyChecklistsFailed? _failed;

  /// Waits to bring a focused control back into view: see [_keepInView].
  Timer? _reveal;

  @override
  void initState() {
    super.initState();
    // Now, not when first read: by then the state has changed, and what it
    // changed from is lost.
    _heard = widget.families.state;
    _failed = _failureIn(_heard);
  }

  @override
  void dispose() {
    _reveal?.cancel();
    _expansionsHeading.dispose();
    _expansionsSection.dispose();
    _failure.dispose();
    _landingNode.dispose();
    for (final nodes in _nodes.values) {
      nodes.dispose();
    }
    super.dispose();
  }

  static FamilyChecklistsFailed? _failureIn(FamilyChecklistsState state) =>
      state is FamilyChecklistsFailed ? state : null;

  _FamilyNodes _nodesOf(String familyExternalId) =>
      _nodes.putIfAbsent(familyExternalId, _FamilyNodes.new);

  /// The heading of the first family listed, or null.
  FocusNode? get _firstFamilyHeading => switch (widget.families.state) {
    FamilyChecklistsReady(families: [final first, ...]) => _nodesOf(
      first.externalId,
    ).heading,
    _ => null,
  };

  /// The Expansions heading, where the section is drawn.
  FocusNode? get _expansionsHeadingIfAny =>
      widget.expansions.state is ExpansionChecklistRefused
      ? null
      : _expansionsHeading;

  /// Gives [to]'s node focus once the frame that takes the focused control
  /// away is built, or, where it answers none, leaves focus on the route's
  /// scope.
  void _handOn(FocusNode? Function() to) {
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () {
        final target = to();
        if (target == null) {
          FocusScope.of(context, createDependency: false).requestScopeFocus();
        }
        return target;
      },
    );
  }

  /// Hears the expansions before they are drawn, while focus is still where
  /// it was.
  void _onExpansions(BuildContext context, ExpansionChecklistState state) {
    if (state is! ExpansionChecklistLoading) _folds.expansionsEnded = true;
    // The section goes.
    if (state is ExpansionChecklistRefused && _expansionsSection.hasFocus) {
      _handOn(() => _firstFamilyHeading);
    }
  }

  /// Hears the families before they are drawn, while focus is still where it
  /// was.
  void _onFamilies(BuildContext context, FamilyChecklistsState state) {
    final before = _heard;
    _heard = state;
    if (state is FamilyChecklistsLoading) return;
    _failed = _failureIn(state);

    if (before is! FamilyChecklistsReady) {
      // Try again goes, unless it failed again.
      if (_failure.hasFocus && state is! FamilyChecklistsFailed) {
        _handOn(() => _firstFamilyHeading ?? _expansionsHeadingIfAny);
      }
      return;
    }
    if (state is FamilyChecklistsReady) {
      for (final family in state.families) {
        final old = before.families
            .where((old) => old.externalId == family.externalId)
            .firstOrNull;
        if (old != null) _followFocus(old, family);
      }
      return;
    }
    // Every family goes.
    if (_nodes.values.any((nodes) => nodes.section.hasFocus)) {
      _handOn(() => _expansionsHeadingIfAny);
    }
  }

  /// Keeps focus on the section of the family that was [old] and is [family]
  /// now, where it is there.
  void _followFocus(FamilyChecklist old, FamilyChecklist family) {
    final nodes = _nodesOf(family.externalId);
    if (!nodes.section.hasFocus) return;

    if (nodes.showMore.hasFocus && old.paging == FamilyPaging.loading) {
      if (family.paging == FamilyPaging.complete) {
        final listed = {for (final hit in old.games) hit.externalId};
        final first = family.games
            .where(
              (hit) =>
                  widget.families.isTickable(hit) &&
                  !listed.contains(hit.externalId),
            )
            .firstOrNull;
        _landing = first == null ? null : (family.externalId, first.externalId);
        setState(() {});
        _handOn(
          () => _landing == null || _landingNode.context == null
              ? nodes.heading
              : _landingNode,
        );
      }
      // The rows arrive above the button, and may push what has focus off the
      // screen.
      _keepInView(nodes.section);
      return;
    }
    // Show more is going already, and the last page has handed its focus on:
    // another family's answer in the same frame must not send it elsewhere.
    if (nodes.showMore.hasFocus && old.paging == FamilyPaging.complete) return;
    // A row that goes, or a Select all left with nothing to tick.
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () {
        final focused = FocusManager.instance.primaryFocus;
        final kept =
            focused != null &&
            focused.canRequestFocus &&
            nodes.section.descendants.contains(focused);
        return kept ? null : nodes.heading;
      },
    );
  }

  /// Brings the control under [group], which keeps focus, back into view, for
  /// a user who can see focus. Once the section has grown to hold the rows
  /// that arrived above it: until then the view can't scroll as far.
  void _keepInView(FocusNode group) {
    _reveal?.cancel();
    _reveal = Timer(
      BgeMotion.durationOf(context, BgeTokens.of(context).motionShort),
      () => WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (!mounted ||
              !group.hasFocus ||
              FocusManager.instance.highlightMode !=
                  FocusHighlightMode.traditional) {
            return;
          }
          FocusManager.instance.primaryFocus?.context
              ?.findRenderObject()
              ?.showOnScreen();
        })
        ..ensureVisualUpdate(),
    );
  }

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      BlocListener<ExpansionChecklistCubit, ExpansionChecklistState>(
        bloc: widget.expansions,
        listener: _onExpansions,
      ),
      BlocListener<FamilyChecklistsCubit, FamilyChecklistsState>(
        bloc: widget.families,
        listener: _onFamilies,
      ),
    ],
    child: BlocBuilder<ExpansionChecklistCubit, ExpansionChecklistState>(
      bloc: widget.expansions,
      builder: (context, expansions) =>
          BlocBuilder<FamilyChecklistsCubit, FamilyChecklistsState>(
            bloc: widget.families,
            builder: (context, families) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (expansions is! ExpansionChecklistRefused)
                  _expansions(context, expansions),
                ..._families(context, families, expansions),
              ],
            ),
          ),
    ),
  );

  Widget _expansions(
    BuildContext context,
    ExpansionChecklistState state,
  ) {
    final l10n = GameCatalogLocalizations.of(context);
    final summary = _expansionsSummary(l10n, state);
    return KeyedSubtree(
      key: FamilyChecklistSections.expansionsKey,
      child: Focus(
        focusNode: _expansionsSection,
        includeSemantics: false,
        child: CatalogFoldSection(
          headingFocusNode: _expansionsHeading,
          title: l10n.catalogExpansionsHeading,
          subtitle: summary.text,
          subtitleRoom: summary.room,
          folded: _folds.expansionsFolded,
          onFoldedChanged: (folded) =>
              setState(() => _folds.expansionsFolded = folded),
          child: BlocProvider<ExpansionChecklistCubit>.value(
            value: widget.expansions,
            child: ExpansionChecklist(
              sourceNames: widget.sourceNames,
              showHeading: false,
              subject: widget.subject,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _families(
    BuildContext context,
    FamilyChecklistsState state,
    ExpansionChecklistState expansions,
  ) {
    final l10n = GameCatalogLocalizations.of(context);
    // A retry keeps the error and its button, and so the button's focus.
    final retrying = state is FamilyChecklistsLoading;
    final failure = _failureIn(state) ?? (retrying ? _failed : null);
    if (failure != null) {
      return [
        Focus(
          focusNode: _failure,
          includeSemantics: false,
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: BgeTokens.of(context).spaceMd,
            ),
            child: BgeErrorState(
              icon: Icons.cloud_off_outlined,
              title: l10n.catalogFamiliesFailedTitle,
              body: failure.unanswered
                  ? l10n.catalogExpansionsUnansweredBody
                  : l10n.catalogExpansionsFailedBody,
              retryLabel: l10n.catalogRetry,
              retryProgressLabel: l10n.catalogRetrying,
              retryKey: FamilyChecklistSections.retryKey,
              retrying: retrying,
              // Low in the sections: taking focus would scroll to it, and
              // Tab would skip the expansions.
              autofocus: false,
              onRetry: () => unawaited(widget.families.load()),
            ),
          ),
        ),
      ];
    }
    return switch (state) {
      FamilyChecklistsLoading() => [
        _LoadingLine(l10n.catalogFamiliesLoading),
      ],
      FamilyChecklistsReady() => [
        for (final family in state.families)
          _family(
            context,
            family,
            state.ticked,
            listed:
                _folds.expansionsEnded ||
                expansions is! ExpansionChecklistLoading,
          ),
      ],
      FamilyChecklistsRefused() || FamilyChecklistsFailed() => const [],
    };
  }

  /// One family's section. [listed] once its games may be.
  Widget _family(
    BuildContext context,
    FamilyChecklist family,
    Set<String> ticked, {
    required bool listed,
  }) {
    final l10n = GameCatalogLocalizations.of(context);
    final id = family.externalId;
    final nodes = _nodesOf(id);
    final name = family.name ?? l10n.catalogFamilyUnnamed;
    // What a screen reader tells a series and a universe of one name by.
    final title = switch ((family.name, family.kind)) {
      (null, _) || (_, GameFamilyKind.unknown) => name,
      (_, GameFamilyKind.series) => l10n.catalogFamilySeries(name),
      (_, GameFamilyKind.universe) => l10n.catalogFamilyUniverse(name),
    };
    final summary = _familySummary(l10n, family, ticked);
    return KeyedSubtree(
      key: FamilyChecklistSections.sectionKey(id),
      child: Focus(
        focusNode: nodes.section,
        includeSemantics: false,
        child: CatalogFoldSection(
          headingFocusNode: nodes.heading,
          title: title,
          subtitle: summary.text,
          subtitleRoom: summary.room,
          folded: !_folds.unfolded.contains(id),
          onFoldedChanged: (folded) => setState(() {
            folded ? _folds.unfolded.remove(id) : _folds.unfolded.add(id);
          }),
          child: listed
              ? _games(context, family, ticked, title)
              : _LoadingLine(l10n.catalogFamiliesLoading),
        ),
      ),
    );
  }

  /// What is under a family's heading: its games, and Show more while more
  /// may follow.
  Widget _games(
    BuildContext context,
    FamilyChecklist family,
    Set<String> ticked,
    String title,
  ) {
    final l10n = GameCatalogLocalizations.of(context);
    final id = family.externalId;
    final failed = family.paging == FamilyPaging.failed;
    return Padding(
      padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceMd),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (family.games.isNotEmpty)
            ImportChecklistRows(
              key: ValueKey('rows-$id'),
              idPrefix: 'family.$id',
              selectAllKey: FamilyChecklistSections.selectAllKey(id),
              rowKey: (externalId) =>
                  FamilyChecklistSections.rowKey(id, externalId),
              hits: family.games,
              ticked: ticked,
              isTickable: widget.families.isTickable,
              onToggle: widget.families.toggle,
              onSetAll: (ticked) => widget.families.setAll(id, ticked: ticked),
              selectAllLabel: l10n.catalogExpansionsSelectAll,
              selectAllSpoken: l10n.catalogFamilySelectAllOf(title),
              rowFocusNode: (externalId) =>
                  _landing == (id, externalId) ? _landingNode : null,
            ),
          if (family.paging != FamilyPaging.complete)
            Focus(
              key: ValueKey('more-$id'),
              focusNode: _nodesOf(id).showMore,
              includeSemantics: false,
              child: BgeLoadMoreFooter(
                label: failed ? l10n.catalogRetry : l10n.catalogFamilyShowMore,
                loadingLabel: l10n.catalogBrowseMoreLoading,
                loading: family.paging == FamilyPaging.loading,
                onPressed: () => unawaited(widget.families.showMore(id)),
                failure: failed ? l10n.catalogFamilyPageFailed : null,
                buttonKey: FamilyChecklistSections.showMoreKey(id),
              ),
            ),
        ],
      ),
    );
  }

  /// A family's count of the rows listed, and of those ticked once there are
  /// any, with the longest it can come to as they are ticked.
  static _Summary _familySummary(
    GameCatalogLocalizations l10n,
    FamilyChecklist family,
    Set<String> ticked,
  ) {
    final count = family.games.length;
    final complete = family.paging == FamilyPaging.complete;
    // "More than 0" would claim a game there may not be.
    if (count == 0 && !complete) return _Summary.none;
    return _Summary.of(
      l10n,
      complete
          ? l10n.catalogChecklistCount(count)
          : l10n.catalogChecklistCountMore(count),
      listed: count,
      ticked: family.games
          .where((hit) => ticked.contains(hit.externalId))
          .length,
    );
  }

  static _Summary _expansionsSummary(
    GameCatalogLocalizations l10n,
    ExpansionChecklistState state,
  ) {
    if (state is! ExpansionChecklistReady) return _Summary.none;
    final results = state.results;
    final count = results.byDataGateway.values.fold<int>(
      0,
      (count, hits) => count + hits.length,
    );
    // None found and a source didn't say: the checklist shows that as a
    // failure to read, not as no expansions.
    final unanswered =
        results.failedDataGateways.isNotEmpty ||
        results.rateLimitedDataGateways.isNotEmpty ||
        results.unavailableDataGateways.isNotEmpty;
    if (count == 0 && unanswered) return _Summary.none;
    return _Summary.of(
      l10n,
      l10n.catalogChecklistExpansionCount(count),
      listed: count,
      ticked: state.ticked.values.fold<int>(
        0,
        (count, ids) => count + ids.length,
      ),
    );
  }
}

/// The line under a section's heading, and the room it keeps: see
/// [CatalogFoldSection.subtitleRoom].
class _Summary {
  const _Summary._(this.text, this.room);

  factory _Summary.of(
    GameCatalogLocalizations l10n,
    String count, {
    required int listed,
    required int ticked,
  }) => _Summary._(
    ticked == 0 ? count : l10n.catalogChecklistTicked(count, ticked),
    listed == 0 ? null : l10n.catalogChecklistTicked(count, listed),
  );

  static const _Summary none = _Summary._(null, null);

  final String? text;
  final String? room;
}

/// A line saying something is being read, where it will be, said once as it
/// appears.
class _LoadingLine extends StatelessWidget {
  const _LoadingLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    return Padding(
      padding: EdgeInsets.all(tokens.spaceMd),
      child: Semantics(
        container: true,
        liveRegion: true,
        label: text,
        child: ExcludeSemantics(
          child: Row(
            children: [
              const BgeSpinner(tint: BgeSpinnerTint.theme),
              const BgeGap.sm(axis: Axis.horizontal),
              Expanded(child: Text(text)),
            ],
          ),
        ),
      ),
    );
  }
}
