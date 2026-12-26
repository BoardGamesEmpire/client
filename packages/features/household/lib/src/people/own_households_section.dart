import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:household/src/widgets/household_row.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The "Households" section of your own profile (#1477): how many of your
/// households are set to Members only, the first few, and *See all* when
/// there are more.
///
/// Read from this device's cache, so it works offline. Its rows are the
/// household list's.
///
/// Rows show as they land during the first sync, with no number beside them.
/// Once a pass has failed with none landed this session, they are counted
/// under a line that says they may be out of date: nothing here remembers an
/// earlier session's pass, so an offline start reads the same as a first sync
/// that failed part way, and is far the likelier.
///
/// A read that failed says so, with its own retry, and is never mistaken for
/// empty. So is a first sync that failed over an empty cache, which has no
/// retry, as nothing here runs a pass.
///
/// ## Keeping keyboard focus
///
/// Focus goes to the section's heading, which is no Tab stop but is always
/// there, when Try again goes as the read starts.
///
/// A row's household can leave the section while the page its row opened is
/// up, as when it is left or deleted there ([BgeOpenedRowWatch]), or while the
/// row has focus here. Focus then goes to the row after it, else the nearest
/// before it, else the heading.
class OwnHouseholdsSection extends StatefulWidget {
  const OwnHouseholdsSection({
    required this.repository,
    required this.onOpen,
    required this.onSeeAll,
    this.hydration,
    super.key,
  });

  /// How many households the section shows.
  static const int previewCount = 5;

  /// Key on the heading.
  static const Key headingKey = Key('own_households.heading');

  /// Key on the line saying how many households are set to Members only.
  static const Key privateKey = Key('own_households.private');

  /// Key on the *See all* button.
  static const Key seeAllKey = Key('own_households.see_all');

  /// Key on the retry button of a failed read.
  static const Key retryKey = Key('own_households.retry');

  /// The debug label of the heading's focus node, where a retry leaves focus.
  static const String headingFocusLabel = 'OwnHouseholdsSection heading';

  /// Key on the row of the household [householdId].
  static Key rowKey(String householdId) =>
      ValueKey('own_households.row_$householdId');

  final HouseholdRepository repository;

  /// What the households' hydrate is doing, when this composition runs one.
  /// Null reads as settled rather than as loading forever. Listened to once
  /// for each [repository].
  final Stream<Hydration>? hydration;

  /// Opens one household.
  final void Function(BuildContext context, String householdId) onOpen;

  /// Opens the households screen.
  final VoidCallback onSeeAll;

  @override
  State<OwnHouseholdsSection> createState() => _OwnHouseholdsSectionState();
}

class _OwnHouseholdsSectionState extends State<OwnHouseholdsSection> {
  late _OwnHouseholdsCubit _cubit;

  /// On the section's heading, which takes focus only when sent there.
  final FocusNode _heading = FocusNode(
    debugLabel: OwnHouseholdsSection.headingFocusLabel,
    skipTraversal: true,
  );

  /// Round each row: it says whether focus is inside it, and takes none
  /// itself.
  final BgeFocusNodeRegistry<String> _rows = BgeFocusNodeRegistry(
    debugLabel: 'OwnHouseholdsSection row',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// On the household whose row opened the page above.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (id) {
      final shown = _shownIds(_cubit.state);
      if (shown == null) return BgeRowStanding.unknown;
      return shown.contains(id) ? BgeRowStanding.listed : BgeRowStanding.gone;
    },
    target: _firstShown,
  );

  /// The households whose rows the last build drew, in order.
  List<String> _listed = const [];

  @override
  void initState() {
    super.initState();
    _cubit = _read();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void didUpdateWidget(OwnHouseholdsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another server's households. A new stream of the same status, as each
    // build may hand in, is left alone.
    if (widget.repository == oldWidget.repository) return;
    unawaited(_cubit.close());
    _cubit = _read();
  }

  _OwnHouseholdsCubit _read() => _OwnHouseholdsCubit(
    repository: widget.repository,
    hydration: widget.hydration,
  );

  @override
  void dispose() {
    _watch.dispose();
    unawaited(_cubit.close());
    _heading.dispose();
    _rows.dispose();
    super.dispose();
  }

  void _retry() {
    _heading.requestFocus();
    _cubit.retry();
  }

  /// The households [state] shows a row for, or null where it can't say: they
  /// are being read, or the read failed.
  static List<String>? _shownIds(_OwnHouseholdsState state) {
    final households = state.households;
    if (households == null || (households.isEmpty && !state.known)) {
      return null;
    }
    return [
      for (final household in households.take(
        OwnHouseholdsSection.previewCount,
      ))
        household.id,
    ];
  }

  /// The first of [candidates] whose row is shown, else the heading.
  FocusNode _firstShown(List<String> candidates) {
    final shown = _shownIds(_cubit.state) ?? const [];
    for (final id in candidates) {
      if (!shown.contains(id)) continue;
      final row = _rows[id]?.traversalDescendants.firstOrNull;
      if (row != null) return row;
    }
    return _heading;
  }

  /// Hands focus on from a row that [state] takes away. Runs before the frame
  /// that does, while the row still has it.
  void _follow(BuildContext context, _OwnHouseholdsState state) {
    _watch.listChanged(before: _listed);
    final row = _rows.focused;
    if (row == null || (_shownIds(state)?.contains(row) ?? false)) return;
    final candidates = rowsAround(_listed, row);
    handFocusOnAfterFrame(
      context,
      untouched: FocusManager.instance.primaryFocus,
      to: () => _firstShown(candidates),
    );
  }

  /// Opens [householdId], and keeps watch on its row.
  void _open(BuildContext context, String householdId) {
    _watch.open(
      householdId,
      focused: _rows[householdId]?.hasFocus ?? false,
    );
    widget.onOpen(context, householdId);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = HouseholdLocalizations.of(context);
    final theme = Theme.of(context);

    return BlocConsumer<_OwnHouseholdsCubit, _OwnHouseholdsState>(
      bloc: _cubit,
      listener: _follow,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            focusNode: _heading,
            child: BgeHeading(
              l10n.ownHouseholdsHeading,
              key: OwnHouseholdsSection.headingKey,
              headingLevel: 2,
              style: theme.textTheme.titleLarge,
            ),
          ),
          const BgeGap.sm(),
          ..._content(l10n, theme, state),
        ],
      ),
    );
  }

  List<Widget> _content(
    HouseholdLocalizations l10n,
    ThemeData theme,
    _OwnHouseholdsState state,
  ) {
    _listed = _shownIds(state) ?? const [];
    Widget failed({Widget? action}) => BgeInlineBanner(
      tone: BgeBannerTone.error,
      message: l10n.ownHouseholdsLoadFailed,
      reveal: false,
      action: action,
    );

    if (state.readFailed) {
      return [
        failed(
          action: TextButton(
            key: OwnHouseholdsSection.retryKey,
            onPressed: _retry,
            child: Text(l10n.ownHouseholdsRetry),
          ),
        ),
      ];
    }

    final households = state.households;
    if (households == null || (households.isEmpty && !state.known)) {
      // A pass that failed over an empty cache is not a list that is empty,
      // nor one still on its way.
      return [
        if (households != null && state.passFailed)
          failed()
        else
          Center(child: BgeLoadingState(label: l10n.householdListLoading)),
      ];
    }
    if (households.isEmpty) {
      return [BgeEmptyState(title: l10n.ownHouseholdsEmpty)];
    }

    final private = households.where((h) => h.reach == Reach.private).length;
    return [
      if (state.passFailed) ...[
        BgeInlineBanner(
          tone: BgeBannerTone.warning,
          message: l10n.householdListRefreshFailed,
          reveal: false,
        ),
        const BgeGap.sm(),
      ],
      if (state.known && private > 0) ...[
        Text(
          l10n.ownHouseholdsPrivate(private, l10n.householdReachPrivate),
          key: OwnHouseholdsSection.privateKey,
          style: theme.textTheme.bodyMedium,
        ),
        const BgeGap.sm(),
      ],
      for (final household in households.take(
        OwnHouseholdsSection.previewCount,
      ))
        Focus(
          key: ValueKey(household.id),
          focusNode: _rows.of(household.id),
          includeSemantics: false,
          child: HouseholdRow(
            key: OwnHouseholdsSection.rowKey(household.id),
            household: household,
            onOpen: _open,
          ),
        ),
      if (households.length > OwnHouseholdsSection.previewCount) ...[
        const BgeGap.xs(),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: OwnHouseholdsSection.seeAllKey,
            onPressed: widget.onSeeAll,
            child: Text(l10n.ownHouseholdsSeeAll),
          ),
        ),
      ],
    ];
  }
}

final class _OwnHouseholdsState extends Equatable {
  const _OwnHouseholdsState({
    this.households,
    this.readFailed = false,
    this.known = false,
    this.passFailed = false,
  });

  /// The cached households, or null before the cache answers and after its
  /// read fails.
  final List<Household>? households;

  final bool readFailed;

  /// Whether [households] may be counted: they are all of them, or, with
  /// [passFailed], as many as this device has.
  final bool known;

  /// Whether the last hydrate pass to finish failed, with none that landed
  /// this session: [households] may be stale, or part of them.
  final bool passFailed;

  @override
  List<Object?> get props => [households, readFailed, known, passFailed];
}

/// Reads the households from the cache, with their hydrate beside them.
class _OwnHouseholdsCubit extends Cubit<_OwnHouseholdsState> {
  _OwnHouseholdsCubit({
    required this._repository,
    Stream<Hydration>? hydration,
  }) : _hydrates = hydration != null,
       _heard = hydration == null,
       super(const _OwnHouseholdsState()) {
    // Before the cache, so that its first reading is in hand before rows are.
    _hydrationUpdates = hydration?.listen(
      _onHydration,
      onError: (Object error, StackTrace stackTrace) => _logger.warn(
        'Household hydration status stream failed',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _listen();
  }

  final HouseholdRepository _repository;
  final BgeLogger _logger = BgeLogger('bge.household.own');

  /// Whether there is a hydrate to wait for, as against none.
  final bool _hydrates;

  /// Whether the hydrate has said anything yet.
  bool _heard;

  var _reads = CachedListReads<Household>();
  StreamSubscription<List<Household>>? _cache;
  StreamSubscription<Hydration>? _hydrationUpdates;

  void _listen() {
    _cache = _repository.watchHouseholds().listen(
      (households) {
        _reads.rowsArrived(households);
        _publish();
      },
      onError: (Object error, StackTrace stackTrace) {
        _logger.warn(
          'Households read failed',
          error: error,
          stackTrace: stackTrace,
        );
        _reads.failed();
        _publish();
      },
      onDone: () {
        if (_reads.streamEnded()) _publish();
      },
    );
  }

  /// Listens to the cache afresh, after a failed read.
  void retry() {
    if (isClosed) return;
    unawaited(_cache?.cancel());
    _reads = CachedListReads()..hydration = _reads.hydration;
    _listen();
    _publish();
  }

  void _onHydration(Hydration hydration) {
    _heard = true;
    _reads.hydration = hydration;
    _publish();
  }

  /// The rows may be counted: the first sync isn't running, and there are
  /// some, or a pass has confirmed there are none.
  ///
  /// Not only once a pass has landed, as your collection has it. That one
  /// remembers a pass from an earlier session, and this doesn't (#771), so the
  /// count would go from a full cache each time the app starts offline.
  bool get _known {
    final rows = _reads.rows;
    if (rows == null || !_heard) return false;
    final hydration = _reads.hydration;
    final firstSync =
        hydration.state == HydrationState.running &&
        !hydration.everConfirmed &&
        !hydration.lastPassFailed;
    if (firstSync) return false;
    return rows.isNotEmpty || !_hydrates || hydration.everConfirmed;
  }

  void _publish() {
    if (isClosed) return;
    final failed = _reads.readFailed;
    final hydration = _reads.hydration;
    emit(
      _OwnHouseholdsState(
        households: failed ? null : _reads.rows,
        readFailed: failed,
        known: !failed && _known,
        passFailed: hydration.lastPassFailed && !hydration.everConfirmed,
      ),
    );
  }

  @override
  Future<void> close() async {
    await Future.wait([?_cache?.cancel(), ?_hydrationUpdates?.cancel()]);
    return super.close();
  }
}
