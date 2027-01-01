import 'dart:async';

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, SelectionStatus;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:network_interface/network_interface.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/bloc/server_logs_bloc.dart';
import 'package:server_logs/src/bloc/server_logs_event.dart';
import 'package:server_logs/src/bloc/server_logs_state.dart';
import 'package:server_logs/src/feed/server_log_entry.dart';
import 'package:server_logs/src/widgets/server_log_line.dart';
import 'package:server_logs/src/widgets/server_log_row.dart';
import 'package:server_logs/src/widgets/server_logs_filters.dart';
import 'package:server_logs/src/widgets/server_logs_footer.dart';
import 'package:server_logs/src/wire/server_log_level.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the server's processes log, as it happens (#1527).
///
/// Decoupled from DI: the caller resolves the session's [LiveTopics] and
/// [CallerAccessRepository]. It asks nobody whether this user may see the
/// logs: the server answers that, and a refusal is shown in their place.
///
/// ## A list that holds still
///
/// The newest record is at the top, so each one that comes would push the rest
/// down. The list holds still, and new records wait behind a button, while the
/// reader is in it:
///
/// - its first record is above the view, as after scrolling down;
/// - a record is open, unless the reader has opened them all;
/// - keyboard focus, a screen reader's, or selected text is in it.
///
/// With every record open, those that come are open too, so an open one says
/// nothing of where the reader is.
///
/// A reader can also pause it. The controls for both are in the page's footer,
/// in reach from anywhere in the list.
class ServerLogsScreen extends StatelessWidget {
  const ServerLogsScreen({
    required this.liveTopics,
    this.access,
    super.key,
  });

  static const Key loadingKey = Key('server_logs.loading');
  static const Key deniedKey = Key('server_logs.denied');
  static const Key failedKey = Key('server_logs.failed');
  static const Key emptyKey = Key('server_logs.empty');
  static const Key noMatchKey = Key('server_logs.no_match');
  static const Key noLevelsKey = Key('server_logs.no_levels');
  static const Key searchKey = Key('server_logs.search');
  static const Key announceKey = Key('server_logs.announce');
  static const Key copyShownKey = Key('server_logs.copy_shown');
  static const Key expandAllKey = Key('server_logs.expand_all');
  static const Key pauseKey = Key('server_logs.pause');
  static const Key showWaitingKey = Key('server_logs.show_waiting');
  static const Key reconnectKey = Key('server_logs.reconnect');

  static Key levelKey(ServerLogLevel level) =>
      Key('server_logs.level_${level.name}');
  static Key roleKey(String role) => Key('server_logs.role_$role');

  /// Held by the wrapper [BgeKeyedSliverList] puts around each line (#549).
  static Key entryKey(int id) => Key('server_logs.entry_$id');

  /// What the logs are followed through, or null while the session has none
  /// yet, which shows as loading.
  final LiveTopics? liveTopics;

  /// The session's access, asked again when the server refuses. Null for a
  /// composition without one.
  final CallerAccessRepository? access;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final topics = liveTopics;
    if (topics == null) {
      return BgePage.slivers(
        title: Text(l10n.serverLogsTitle),
        width: BgePageWidth.pane,
        slivers: [
          BgeStateSliver(
            child: BgeLoadingState(
              key: loadingKey,
              label: l10n.serverLogsLoading,
            ),
          ),
        ],
      );
    }

    // Keyed by what it follows through, so that another session's never go on
    // in this one's list.
    return BlocProvider<ServerLogsBloc>(
      key: ObjectKey(topics),
      create: (_) =>
          ServerLogsBloc(topics: topics, access: access)
            ..add(const ServerLogsOpened()),
      child: const _ServerLogsView(),
    );
  }
}

/// How long a screen reader may take from one record to the next.
const Duration _screenReaderStep = Duration(milliseconds: 500);

/// What stands where the list goes.
enum _Place { denied, noLevels, list, failed, connecting, noMatch, empty }

/// The first that holds. Records come before the connection: the server can
/// send some before it says that a level has joined.
_Place _placeOf(ServerLogsState state) {
  final connecting = state.connection == ServerLogsConnection.connecting;

  if (state.standing == ServerLogsStanding.denied) return _Place.denied;
  if (state.levels.isEmpty) return _Place.noLevels;
  if (state.entries.isNotEmpty) return _Place.list;
  if (state.standing == ServerLogsStanding.failed ||
      (state.retrying && connecting)) {
    return _Place.failed;
  }
  if (connecting) return _Place.connecting;
  return state.holdsAny ? _Place.noMatch : _Place.empty;
}

class _ServerLogsView extends StatefulWidget {
  const _ServerLogsView();

  @override
  State<_ServerLogsView> createState() => _ServerLogsViewState();
}

class _ServerLogsViewState extends State<_ServerLogsView> {
  /// On the page's heading, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'server logs heading',
    skipTraversal: true,
  );

  /// Each record's own node, by entry, for as long as it is listed.
  final BgeFocusNodeRegistry<int> _rows = BgeFocusNodeRegistry(
    debugLabel: 'server log',
  );

  /// Round whatever fills the list's place. It takes no focus itself.
  final FocusNode _list = FocusNode(
    debugLabel: 'server logs list',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// On an empty box where the list starts, to scroll to.
  final GlobalKey _listStart = GlobalKey();

  /// Whether records are open unless the reader closes one, those still to
  /// come included.
  bool _allOpen = false;

  /// The ones that the reader opened, or closed while [_allOpen].
  final Set<int> _toggled = {};

  bool _isOpen(int id) => _allOpen != _toggled.contains(id);

  // Why the list holds still, besides an open record. See the class doc of the
  // screen.
  final Set<int> _selected = {};
  int? _screenReaderOn;
  Timer? _screenReaderLeaving;
  bool _aboveView = false;
  bool _focused = false;

  /// What the bloc was last told.
  bool _reading = false;

  late final ServerLogsBloc _bloc;

  /// Tells the bloc whether someone is reading in the list, when that has
  /// changed. With no list on the page, no one is.
  void _syncReading() {
    if (!mounted || _bloc.isClosed) return;
    // Flutter takes focus from every control while another window or tab is in
    // front, and gives it back after. The reader's place is still theirs, and
    // a list that moved on could leave their record too far away to have it
    // back.
    final app = WidgetsBinding.instance.lifecycleState;
    if (app == null || app == AppLifecycleState.resumed) {
      _focused = _list.hasFocus;
    }
    final reading =
        _placeOf(_bloc.state) == _Place.list &&
        (_aboveView ||
            _focused ||
            (!_allOpen && _toggled.isNotEmpty) ||
            _selected.isNotEmpty ||
            _screenReaderOn != null);
    if (reading == _reading) return;
    _reading = reading;
    _bloc.add(ServerLogsReadingChanged(reading: reading));
  }

  void _onScreenReader(int id, {required bool on}) {
    if (on) {
      _screenReaderLeaving?.cancel();
      _screenReaderOn = id;
      _syncReading();
    } else if (_screenReaderOn == id) {
      // Stepping from one record to the next, it can say that it left the one
      // before it says that it came to the other. And a late word from one
      // record says nothing of another.
      _screenReaderLeaving?.cancel();
      _screenReaderLeaving = Timer(_screenReaderStep, () => _onGone(id));
    }
  }

  /// The entry with this [id] has nothing on the page any more, or a screen
  /// reader has left it. Not every screen reader says that it left what was
  /// scrolled away.
  void _onGone(int id) {
    if (_screenReaderOn != id) return;
    _screenReaderLeaving?.cancel();
    _screenReaderOn = null;
    _syncReading();
  }

  void _toggle(int id) {
    final closing = _isOpen(id);
    final focused = FocusManager.instance.primaryFocus;
    setState(
      () => _toggled.contains(id) ? _toggled.remove(id) : _toggled.add(id),
    );
    _syncReading();
    if (!closing) return;
    // A press by mouse can close a record while focus is on something in it.
    handFocusOnAfterFrame(
      context,
      untouched: focused,
      // Not on a touch screen, where text that was pressed has focus too, and
      // nothing would show that the row now holds the list still.
      to: () =>
          nodeTakesFocus(focused) ||
              FocusManager.instance.highlightMode == FocusHighlightMode.touch
          ? null
          : _rows[id],
    );
  }

  void _toggleAll() {
    final focused = FocusManager.instance.primaryFocus;
    setState(() {
      _allOpen = !_allOpen;
      _toggled.clear();
    });
    _syncReading();
    // A press by mouse can close the record that focus is in.
    handFocusOnAfterFrame(
      context,
      untouched: focused,
      to: () => nodeTakesFocus(focused) ? null : _heading,
    );
  }

  /// Runs before the frame that shows [state].
  void _onState(BuildContext context, ServerLogsState state) {
    final listed = {for (final entry in state.entries) entry.id};
    _toggled.retainAll(listed);
    _selected.retainAll(listed);
    if (!listed.contains(_screenReaderOn)) _screenReaderOn = null;
    _rows.keepOnly(() => {for (final entry in _bloc.state.entries) entry.id});
    _syncReading();

    // A denial takes every control, a filter can take a record, and the
    // banner goes as the connection comes back. Whatever had focus hands it to
    // the heading.
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused is FocusScopeNode) return;
    // Nor does it take any from a pop-up over the page.
    if (!FocusScope.of(this.context).hasFocus) return;
    handFocusOnAfterFrame(
      this.context,
      untouched: focused,
      to: () => nodeTakesFocus(focused) ? null : _heading,
    );
  }

  void _showWaiting() {
    // A screen reader is on the button now, and not every one says that it
    // has left the record.
    _screenReaderLeaving?.cancel();
    _screenReaderOn = null;
    _bloc.add(const ServerLogsWaitingShown());
    _syncReading();
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _scrollToNewest())
      ..ensureVisualUpdate();
  }

  /// Brings the newest record into view, if it isn't there.
  void _scrollToNewest() {
    final start = _listStart.currentContext;
    if (!mounted || start == null) return;
    final position = Scrollable.of(start).position;
    final box = start.findRenderObject()!;
    final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
    // The whole of the row: its top edge alone can be in view above the
    // footer, with nothing of it to read. A note has no node to find it by.
    var height = BgeTokens.of(context).minTapTarget;
    if (_bloc.state.entries.firstOrNull case final newest?) {
      _rows[newest.id]?.context?.visitAncestorElements((element) {
        if (element.widget is! ServerLogRow) return true;
        height = element.size?.height ?? height;
        return false;
      });
    }
    if (top >= position.pixels &&
        top + height <= position.pixels + position.viewportDimension) {
      return;
    }
    final duration = BgeMotion.durationOf(
      context,
      BgeTokens.of(context).motionMedium,
    );
    final target = top.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (duration == Duration.zero) {
      position.jumpTo(target);
    } else {
      position
          .animateTo(target, duration: duration, curve: Curves.easeInOut)
          .ignore();
    }
  }

  @override
  void initState() {
    super.initState();
    _bloc = context.read<ServerLogsBloc>();
    // Not the list's own `onFocusChange`, which isn't told of a focused control
    // that is taken off the page.
    FocusManager.instance.addListener(_syncReading);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_syncReading);
    _screenReaderLeaving?.cancel();
    _list.dispose();
    _heading.dispose();
    _rows.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);

    return BlocConsumer<ServerLogsBloc, ServerLogsState>(
      listener: _onState,
      builder: (context, state) {
        final place = _placeOf(state);
        final denied = place == _Place.denied;

        return BgePage.slivers(
          title: Focus(
            focusNode: _heading,
            child: Text(l10n.serverLogsTitle),
          ),
          width: BgePageWidth.pane,
          semanticChildCount: place == _Place.list
              ? state.entries.length
              : null,
          // Passed on every build, as the page would otherwise lose its place
          // and its focus as it came and went.
          footer: denied
              ? const SizedBox.shrink()
              : ServerLogsFooter(
                  state: state,
                  showsStopped: place == _Place.list,
                  onRetry: () => _bloc.add(const ServerLogsRetried()),
                  onPause: () => _bloc.add(const ServerLogsPauseToggled()),
                  onShowWaiting: _showWaiting,
                ),
          slivers: [
            SliverToBoxAdapter(
              child: denied
                  ? const SizedBox.shrink()
                  : ServerLogsFilters(
                      state: state,
                      onEvent: _bloc.add,
                      allOpen: _allOpen,
                      onAllOpen: _toggleAll,
                    ),
            ),
            SliverToBoxAdapter(child: SizedBox.shrink(key: _listStart)),
            _watched(_slot(place, state)),
          ],
        );
      },
    );
  }

  /// [child], watched for the reasons to hold the list that are the list's as
  /// a whole. It goes round whatever fills the list's place, so that a list
  /// that goes while it is scrolled doesn't count as read when it is back.
  Widget _watched(Widget child) => Focus(
    focusNode: _list,
    includeSemantics: false,
    child: SliverLayoutBuilder(
      builder: (context, constraints) {
        // Only the top edge leaving the view counts. On a small phone at large
        // text the filters fill the view, and the reader scrolls to get to the
        // list at all.
        final above = constraints.scrollOffset > precisionErrorTolerance;
        if (above != _aboveView) {
          _aboveView = above;
          // Not during layout: telling the bloc can rebuild the page.
          WidgetsBinding.instance.addPostFrameCallback((_) => _syncReading());
        }
        return child;
      },
    ),
  );

  Widget _slot(_Place place, ServerLogsState state) {
    final l10n = ServerLogsLocalizations.of(context);

    return switch (place) {
      _Place.list => BgeKeyedSliverList<ServerLogEntry>(
        items: state.entries,
        keyOf: (entry) => ServerLogsScreen.entryKey(entry.id),
        itemBuilder: (context, entry) => _GoneWatch(
          onGone: () => _onGone(entry.id),
          child: switch (entry) {
            ServerLogRecordEntry(:final id, :final record) => _SelectionWatch(
              onChanged: (selected) {
                selected ? _selected.add(id) : _selected.remove(id);
                _syncReading();
              },
              child: ServerLogRow(
                record: record,
                open: _isOpen(id),
                focusNode: _rows.of(id),
                onToggle: () => _toggle(id),
                onScreenReader: (on) => _onScreenReader(id, on: on),
              ),
            ),
            _ => ServerLogLine(
              entry: entry,
              onScreenReader: (on) => _onScreenReader(entry.id, on: on),
            ),
          },
        ),
      ),
      _Place.connecting => BgeStateSliver(
        child: BgeLoadingState(
          key: ServerLogsScreen.loadingKey,
          label: l10n.serverLogsLoading,
        ),
      ),
      _Place.failed => BgeStateSliver(
        child: BgeErrorState(
          key: ServerLogsScreen.failedKey,
          icon: Icons.cloud_off_outlined,
          title: l10n.serverLogsFailedTitle,
          body: l10n.serverLogsFailedBody,
          retryLabel: l10n.serverLogsRetry,
          retryProgressLabel: l10n.serverLogsRetrying,
          retrying: state.retrying,
          onRetry: () => _bloc.add(const ServerLogsRetried()),
        ),
      ),
      _Place.denied => BgeStateSliver(
        child: BgeEmptyState(
          key: ServerLogsScreen.deniedKey,
          icon: Icons.lock_outline,
          title: l10n.serverLogsDeniedTitle,
          body: l10n.serverLogsDeniedBody,
        ),
      ),
      _Place.noLevels => BgeStateSliver(
        child: BgeEmptyState(
          key: ServerLogsScreen.noLevelsKey,
          title: l10n.serverLogsNoLevels,
        ),
      ),
      _Place.noMatch => BgeStateSliver(
        child: BgeEmptyState(
          key: ServerLogsScreen.noMatchKey,
          title: l10n.serverLogsNoMatch,
        ),
      ),
      _Place.empty => BgeStateSliver(
        child: BgeEmptyState(
          key: ServerLogsScreen.emptyKey,
          title: l10n.serverLogsEmptyTitle,
          body: l10n.serverLogsEmptyBody,
        ),
      ),
    };
  }
}

/// Says when [child] has gone from the page, as a row does that is scrolled far
/// out of view.
class _GoneWatch extends StatefulWidget {
  const _GoneWatch({required this.onGone, required this.child});

  final VoidCallback onGone;
  final Widget child;

  @override
  State<_GoneWatch> createState() => _GoneWatchState();
}

class _GoneWatchState extends State<_GoneWatch> {
  @override
  void dispose() {
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Says when text in [child] is selected, and when it no longer is.
///
/// Round one row, not the list: Flutter's listener is for content that doesn't
/// move, and a list's rows are built and dropped as it scrolls. One with
/// selected text is kept, so it goes only as its record does, which the page
/// sees for itself. Outside a selection region, as on a phone, this hears
/// nothing.
class _SelectionWatch extends StatefulWidget {
  const _SelectionWatch({required this.onChanged, required this.child});

  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<_SelectionWatch> createState() => _SelectionWatchState();
}

class _SelectionWatchState extends State<_SelectionWatch> {
  final SelectionListenerNotifier _notifier = SelectionListenerNotifier();
  bool _selected = false;

  @override
  void initState() {
    super.initState();
    _notifier.addListener(_onSelection);
  }

  void _onSelection() {
    final selected =
        _notifier.registered &&
        _notifier.selection.status == SelectionStatus.uncollapsed;
    if (selected == _selected) return;
    _selected = selected;
    widget.onChanged(selected);
  }

  @override
  void dispose() {
    _notifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionListener(selectionNotifier: _notifier, child: widget.child);
}
