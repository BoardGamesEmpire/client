import 'dart:async';

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/home/home_layout_resolution.dart';
import 'package:app_shell/src/home/home_section_access.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A button on one of [HomeCustomizeScreen]'s rows.
enum HomeCustomizeButton { moveUp, moveDown, hide, add, remove, settings }

/// Where the user chooses and arranges Home's sections (#1369).
///
/// Three groups, each left out while empty: the sections Home shows, in its
/// order, each with Move up, Move down and Hide; the ones the user hid, each
/// with Add; and saved ones this app can't draw, each with Remove. "Use the
/// default" deletes the user's layout.
///
/// A shown or hidden section with something to set also has Settings (#1480),
/// which opens a form ([openSettings]). The form only answers; this screen
/// saves the answer, over the entry as it stands by then, not as it stood
/// when the form opened, since another writer may have changed it meanwhile.
///
/// Nothing is offered until [repository] has said what is stored, so nothing
/// is written over a layout the screen hasn't read, and nothing is written
/// until the user acts, so opening and leaving keeps a user on the default.
/// A read that fails offers nothing either, only Try again, which reads the
/// layout anew.
///
/// Every change is written at once, one after another through a queue. While
/// any is on its way, the rows show what the user did and the store's own
/// word waits. Each write is the whole layout, so the last one decides: if
/// it fails, the rows go back as stored once the queue drains, and the
/// screen says so. What each action did is said in a live region
/// in the header, and focus stays on the control the user pressed, or moves
/// to the one that took its place.
class HomeCustomizeScreen extends StatefulWidget {
  const HomeCustomizeScreen({
    required this.repository,
    required this.known,
    required this.access,
    required this.labelOf,
    required this.hasSettings,
    required this.openSettings,
    super.key,
  });

  /// The signed-in user's layout.
  final HomeLayoutRepository repository;

  /// Every section id the app can build, in the default order.
  final List<String> known;

  /// The sections this session may draw, each one of [known].
  final HomeSectionAccess access;

  /// The section's name, or null for one this app doesn't know.
  final String? Function(BuildContext context, HomeLayoutEntry entry) labelOf;

  /// Whether an entry has settings to edit. Not asked for one [access]
  /// doesn't draw, which offers none.
  final bool Function(HomeLayoutEntry entry) hasSettings;

  /// Opens an entry's settings over the screen. Gives the ones to save, or
  /// null when it was dismissed.
  final Future<HomeShelfSettings?> Function(
    BuildContext context,
    HomeLayoutEntry entry,
  )
  openSettings;

  /// Key on the row for the section [id].
  static Key rowKey(String id) => ValueKey('home_customize.row.$id');

  /// Key on [button] of the row for the section [id].
  static Key buttonKey(String id, HomeCustomizeButton button) =>
      ValueKey('home_customize.$id.${button.name}');

  /// Key on the "Use the default" button.
  static const Key useDefaultKey = Key('home_customize.use_default');

  /// Key on the status line's text.
  static const Key statusKey = Key('home_customize.status');

  /// Key on Try again, offered when the layout couldn't be read.
  static const Key retryKey = Key('home_customize.retry');

  @override
  State<HomeCustomizeScreen> createState() => _HomeCustomizeScreenState();
}

typedef _ButtonId = (String id, HomeCustomizeButton button);

class _HomeCustomizeScreenState extends State<HomeCustomizeScreen> {
  static final BgeLogger _log = BgeLogger('bge.shell.home');

  StreamSubscription<HomeLayout?>? _subscription;

  /// Whether the store has said what it holds since [_subscribe].
  bool _loaded = false;

  /// Whether the store's read failed, so the screen offers only Try again.
  bool _readFailed = false;

  /// What the store last said.
  HomeLayout? _lastStored;

  /// The layout the rows stand for: what the store said, or what the user
  /// made of it since. Sections coming and going are laid over it.
  HomeLayout? _basis;

  /// The rows, as the user last left them.
  List<HomeLayoutEntry> _entries = const [];

  /// Whether the user has a layout of their own, as [_entries] stands.
  bool _customized = false;

  /// The tail of the write queue.
  Future<void> _pending = Future<void>.value();

  /// Writes queued and not yet finished.
  int _inFlight = 0;

  /// Whether the latest write in the current batch failed.
  bool _failed = false;

  /// What the write on its way stores, null for none.
  HomeLayout? _writing;

  /// Whether the store has said [_writing] since that write started, which
  /// marks it landed.
  bool _echoed = false;

  /// Whether the store said something else after [_echoed]: another
  /// writer's layout, newer than this screen's.
  bool _newerWord = false;

  /// Bumped on each new repository, so that the last one's writes and words
  /// change nothing here.
  int _generation = 0;

  /// Whether a section's settings are open over the screen.
  bool _settingsOpen = false;

  String _status = '';
  int _statusToken = 0;

  final Map<_ButtonId, FocusNode> _nodes = {};
  final FocusNode _useDefaultNode = FocusNode(
    debugLabel: 'HomeCustomizeScreen.useDefault',
  );

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(HomeCustomizeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.repository, oldWidget.repository)) {
      // Another user's store: nothing of the last one's stays, and nothing
      // is offered until this one has said what it holds.
      unawaited(_subscription?.cancel());
      _generation++;
      _pending = Future<void>.value();
      _inFlight = 0;
      _failed = false;
      _loaded = false;
      _readFailed = false;
      _lastStored = null;
      _basis = null;
      _entries = const [];
      _customized = false;
      _statusToken++;
      _status = '';
      _subscribe();
    } else if (_loaded &&
        (!listEquals(widget.known, oldWidget.known) ||
            widget.access != oldWidget.access)) {
      // Laid over what the rows stand for, not what the store last said,
      // which a change still on its way, or just landed, has outrun.
      _show(_basis);
      _afterRowsChange(_focusedButton());
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    for (final node in _nodes.values) {
      node.dispose();
    }
    _useDefaultNode.dispose();
    super.dispose();
  }

  void _subscribe() {
    final generation = _generation;
    _subscription = widget.repository.watch().listen(
      (layout) {
        if (!mounted || generation != _generation) return;
        _lastStored = layout;
        if (_inFlight > 0) {
          if (layout == _writing) {
            _echoed = true;
            _newerWord = false;
          } else if (_echoed) {
            _newerWord = true;
          }
          // While a change is on its way, the rows keep what the user did,
          // once there are rows: after Try again, writes from before the
          // failed read may still be on their way.
          if (_loaded) return;
        }
        final focused = _focusedButton();
        setState(() {
          _loaded = true;
          _show(layout);
        });
        _afterRowsChange(focused);
      },
      onError: (Object error, StackTrace stackTrace) {
        // Never rethrown, which would open the crash report. Nor are the
        // rows offered as the default: a change made from them would be
        // written over a saved layout nobody read. Try again's autofocus
        // takes focus from a row that leaves with the rest.
        _log.warn(
          "Couldn't read the home layout; offering Try again",
          error: error,
          stackTrace: stackTrace,
        );
        if (!mounted || generation != _generation) return;
        unawaited(_subscription?.cancel());
        _subscription = null;
        setState(() => _readFailed = true);
      },
    );
  }

  /// Reads the layout anew after a read that failed.
  void _retry() {
    unawaited(_subscription?.cancel());
    setState(() {
      _readFailed = false;
      _loaded = false;
      _lastStored = null;
      _statusToken++;
      _status = '';
    });
    _subscribe();
  }

  /// Sets the rows from [layout].
  void _show(HomeLayout? layout) {
    _basis = layout;
    _entries = homeEditorEntries(
      saved: layout,
      known: widget.known,
      access: widget.access,
    );
    _customized = layout != null;
  }

  /// Puts the rows back as the store last said, keeping focus off nothing.
  void _showStored() {
    final focused = _focusedButton();
    setState(() => _show(_lastStored));
    _afterRowsChange(focused);
  }

  // ── Saving ──────────────────────────────────────────────────────────────

  void _save(List<HomeLayoutEntry> entries) {
    final layout = HomeLayout(entries);
    // An empty layout is stored as none.
    _enqueue(
      entries.isEmpty ? null : layout,
      (repository) => repository.write(layout),
    );
  }

  /// Queues [operation], which leaves [stores] in the store.
  void _enqueue(
    HomeLayout? stores,
    Future<void> Function(HomeLayoutRepository) operation,
  ) {
    final repository = widget.repository;
    final generation = _generation;
    _inFlight++;
    _pending = _pending.then((_) async {
      if (generation == _generation) {
        _writing = stores;
        _echoed = false;
        _newerWord = false;
      }
      try {
        await operation(repository);
        // Each write is the whole layout, so the last one decides what is
        // stored: one that lands makes good a failure before it.
        if (generation == _generation) _failed = false;
      } on Object catch (error, stackTrace) {
        _log.warn(
          "Couldn't save a home layout change",
          error: error,
          stackTrace: stackTrace,
        );
        if (generation == _generation) _failed = true;
      }
      if (!mounted || generation != _generation) return;
      _inFlight--;
      if (_inFlight == 0) _drained();
    });
  }

  /// The queue has emptied. On success the rows already show what was
  /// written, and the store's word of it confirms them when it comes; it
  /// can come after the write has finished, so taking the rows from the
  /// last word now would flicker back to an older layout. The exception is
  /// a word heard after the store said the last write: another writer's,
  /// newer than it, which no later word may repeat. On a failure, the rows
  /// go back to what the store last said.
  void _drained() {
    if (_failed) {
      _failed = false;
      _showStored();
      _say(ShellLocalizations.of(context).homeCustomizeNotSaved);
    } else if (_newerWord && _lastStored != _writing) {
      _showStored();
    }
  }

  // ── Actions ─────────────────────────────────────────────────────────────

  void _move(HomeLayoutEntry entry, HomeEntryMove move) {
    final l10n = ShellLocalizations.of(context);
    final id = entry.id;
    final name = _name(context, entry);
    final button = move == HomeEntryMove.up
        ? HomeCustomizeButton.moveUp
        : HomeCustomizeButton.moveDown;
    final moved = moveHomeEntry(
      _entries,
      id,
      move,
      access: widget.access,
    );
    if (identical(moved, _entries)) {
      _say(
        move == HomeEntryMove.up
            ? l10n.homeCustomizeAlreadyFirst(name)
            : l10n.homeCustomizeAlreadyLast(name),
      );
      _focusAfterFrame(() => _node(id, button));
      return;
    }
    final shown = [
      for (final entry in moved)
        if (_isShown(entry)) entry.id,
    ];
    _change(moved);
    _say(l10n.homeCustomizeMoved(name, shown.indexOf(id) + 1, shown.length));
    _focusAfterFrame(() => _node(id, button));
  }

  void _setHidden(HomeLayoutEntry entry, {required bool hidden}) {
    final l10n = ShellLocalizations.of(context);
    final id = entry.id;
    final name = _name(context, entry);
    _change(setHomeEntryHidden(_entries, id, hidden: hidden));
    _say(
      hidden ? l10n.homeCustomizeHidden(name) : l10n.homeCustomizeAdded(name),
    );
    _focusAfterFrame(
      () => _node(
        id,
        hidden ? HomeCustomizeButton.add : HomeCustomizeButton.hide,
      ),
    );
  }

  void _remove(HomeLayoutEntry entry) {
    final id = entry.id;
    final name = _name(context, entry);
    final unavailable = [
      for (final other in _entries)
        if (!widget.access.draws(other)) other.id,
    ];
    final at = unavailable.indexOf(id);
    final String? next;
    if (at + 1 < unavailable.length) {
      next = unavailable[at + 1];
    } else if (at > 0) {
      next = unavailable[at - 1];
    } else {
      next = null;
    }
    _change(removeHomeEntry(_entries, id));
    _say(ShellLocalizations.of(context).homeCustomizeRemoved(name));
    _focusAfterFrame(
      () => next == null
          ? _useDefaultNode
          : _node(next, HomeCustomizeButton.remove),
    );
  }

  Future<void> _editSettings(HomeLayoutEntry opened) async {
    // A second press before the first one's form is up.
    if (_settingsOpen) return;
    final generation = _generation;
    // Emptied, or a screen reader hears the last action's word again as the
    // screen comes back from under the form.
    setState(() {
      _statusToken++;
      _status = '';
    });
    final HomeShelfSettings? chosen;
    _settingsOpen = true;
    try {
      chosen = await widget.openSettings(context, opened);
    } finally {
      _settingsOpen = false;
    }
    if (!mounted || generation != _generation || _readFailed) return;

    final button = (opened.id, HomeCustomizeButton.settings);
    if (!_offered().contains(button)) {
      // The section went while its form was open.
      if (chosen != null) {
        _say(ShellLocalizations.of(context).homeCustomizeNotSaved);
      }
      _afterRowsChange(button);
      return;
    }
    _focusAfterFrame(() => _node(opened.id, HomeCustomizeButton.settings));
    if (chosen == null) return;
    final entry = _entries.firstWhere((entry) => entry.id == opened.id);
    if (chosen != HomeShelfSettings.parse(entry.settings)) {
      _change(
        setHomeEntrySettings(
          _entries,
          entry.id,
          chosen.writeOver(entry.settings),
        ),
      );
    }
    _say(
      ShellLocalizations.of(
        context,
      ).homeCustomizeSettingsSaved(_name(context, entry), chosen.count),
    );
  }

  void _useDefault() {
    final l10n = ShellLocalizations.of(context);
    _focusAfterFrame(() => _useDefaultNode);
    if (!_customized) {
      _say(l10n.homeCustomizeAlreadyDefault);
      return;
    }
    setState(() => _show(null));
    _pruneAfterFrame();
    _enqueue(null, (repository) => repository.clear());
    _say(l10n.homeCustomizeUsingDefault);
  }

  /// Shows [entries] at once, and queues their write.
  void _change(List<HomeLayoutEntry> entries) {
    setState(() {
      _entries = entries;
      // An empty layout is stored as none.
      _basis = entries.isEmpty ? null : HomeLayout(entries);
      _customized = _basis != null;
    });
    _pruneAfterFrame();
    _save(entries);
  }

  // ── Status and focus ────────────────────────────────────────────────────

  /// Says [message] in the status line. A live region speaks only when its
  /// text changes, so the line is emptied for a frame first, and the same
  /// message twice is said twice.
  void _say(String message) {
    final token = ++_statusToken;
    setState(() => _status = '');
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _statusToken) return;
      setState(() => _status = message);
    }, debugLabel: 'HomeCustomizeScreen.say');
  }

  FocusNode _node(String id, HomeCustomizeButton button) => _nodes.putIfAbsent(
    (id, button),
    () => FocusNode(debugLabel: 'HomeCustomizeScreen $id ${button.name}'),
  );

  /// Moves focus to [target] once the frame has built its row.
  void _focusAfterFrame(FocusNode Function() target) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _readFailed) return;
      final node = target()..requestFocus();
      final context = node.context;
      if (context != null && context.mounted) {
        Scrollable.ensureVisible(context);
      }
    }, debugLabel: 'HomeCustomizeScreen.focus');
  }

  /// The row button that has focus, if any.
  _ButtonId? _focusedButton() {
    for (final MapEntry(:key, :value) in _nodes.entries) {
      if (value.hasPrimaryFocus) return key;
    }
    return null;
  }

  /// The row buttons the rows as they stand build.
  Set<_ButtonId> _offered() => {
    for (final entry in _entries)
      if (!widget.access.draws(entry))
        (entry.id, HomeCustomizeButton.remove)
      else ...[
        if (entry.hidden)
          (entry.id, HomeCustomizeButton.add)
        else ...[
          (entry.id, HomeCustomizeButton.moveUp),
          (entry.id, HomeCustomizeButton.moveDown),
          (entry.id, HomeCustomizeButton.hide),
        ],
        if (widget.hasSettings(entry)) (entry.id, HomeCustomizeButton.settings),
      ],
  };

  /// After the rows changed by something other than the user's own action,
  /// keeps focus off nothing: a button of [focused]'s that left hands focus
  /// to another of the same row, or to "Use the default".
  void _afterRowsChange(_ButtonId? focused) {
    if (focused != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _readFailed) return;
        final offered = _offered();
        if (offered.contains(focused)) return;
        final (id, _) = focused;
        final instead = [
          HomeCustomizeButton.hide,
          HomeCustomizeButton.add,
          HomeCustomizeButton.remove,
          HomeCustomizeButton.moveDown,
          HomeCustomizeButton.moveUp,
        ].map((button) => (id, button)).where(offered.contains).firstOrNull;
        (instead == null ? _useDefaultNode : _node(instead.$1, instead.$2))
            .requestFocus();
      }, debugLabel: 'HomeCustomizeScreen.refocus');
    }
    _pruneAfterFrame();
  }

  /// Disposes the focus nodes of rows that have gone, after the frame, once
  /// focus has moved off them.
  void _pruneAfterFrame() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ids = {for (final entry in _entries) entry.id};
      _nodes.removeWhere((key, node) {
        if (ids.contains(key.$1)) return false;
        node.dispose();
        return true;
      });
    }, debugLabel: 'HomeCustomizeScreen.prune');
  }

  bool _isShown(HomeLayoutEntry entry) =>
      !entry.hidden && widget.access.draws(entry);

  String _name(BuildContext context, HomeLayoutEntry entry) =>
      widget.labelOf(context, entry) ??
      ShellLocalizations.of(context).homeCustomizeUnknownSection(entry.id);

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    if (_readFailed) {
      return BgePage.slivers(
        title: Text(l10n.homeCustomizeTitle),
        width: BgePageWidth.pane,
        slivers: [
          BgeStateSliver(
            child: BgeErrorState(
              icon: Icons.error_outline,
              title: l10n.homeCustomizeReadFailedTitle,
              body: l10n.homeCustomizeReadFailedBody,
              retryLabel: l10n.homeCustomizeRetry,
              retryKey: HomeCustomizeScreen.retryKey,
              onRetry: _retry,
            ),
          ),
        ],
      );
    }
    if (!_loaded) {
      return BgePage.slivers(
        title: Text(l10n.homeCustomizeTitle),
        width: BgePageWidth.pane,
        slivers: [
          BgeStateSliver(
            child: BgeLoadingState(label: l10n.homeCustomizeLoading),
          ),
        ],
      );
    }

    final shown = <HomeLayoutEntry>[];
    final hidden = <HomeLayoutEntry>[];
    final unavailable = <HomeLayoutEntry>[];
    for (final entry in _entries) {
      if (!widget.access.draws(entry)) {
        unavailable.add(entry);
      } else if (entry.hidden) {
        hidden.add(entry);
      } else {
        shown.add(entry);
      }
    }

    Widget row(
      HomeLayoutEntry entry,
      List<_RowButton> Function(HomeLayoutEntry entry, String name) buttons,
    ) {
      final name = _name(context, entry);
      return _Row(name: name, buttons: buttons(entry, name));
    }

    var offset = 0;
    List<Widget> group(
      String heading,
      List<HomeLayoutEntry> entries,
      List<_RowButton> Function(HomeLayoutEntry entry, String name) buttons,
    ) {
      if (entries.isEmpty) return const [];
      final start = offset;
      offset += entries.length;
      return [
        SliverToBoxAdapter(child: _GroupHeading(heading)),
        BgeShortSliverList(
          firstIndex: start,
          rows: [
            for (final entry in entries)
              (HomeCustomizeScreen.rowKey(entry.id), row(entry, buttons)),
          ],
        ),
      ];
    }

    _RowButton settingsButton(HomeLayoutEntry entry, String name) => _RowButton(
      key: HomeCustomizeScreen.buttonKey(
        entry.id,
        HomeCustomizeButton.settings,
      ),
      focusNode: _node(entry.id, HomeCustomizeButton.settings),
      icon: Icons.tune,
      label: l10n.homeCustomizeSettings(name),
      onPressed: () => unawaited(_editSettings(entry)),
    );

    return BgePage.slivers(
      title: Text(l10n.homeCustomizeTitle),
      width: BgePageWidth.pane,
      semanticChildCount: _entries.length,
      header: _Header(
        customized: _customized,
        status: _status,
        useDefaultNode: _useDefaultNode,
        onUseDefault: _useDefault,
      ),
      slivers: [
        ...group(
          l10n.homeCustomizeShownHeading,
          shown,
          (entry, name) => [
            _RowButton(
              key: HomeCustomizeScreen.buttonKey(
                entry.id,
                HomeCustomizeButton.moveUp,
              ),
              focusNode: _node(entry.id, HomeCustomizeButton.moveUp),
              icon: Icons.arrow_upward,
              label: l10n.homeCustomizeMoveUp(name),
              onPressed: () => _move(entry, HomeEntryMove.up),
            ),
            _RowButton(
              key: HomeCustomizeScreen.buttonKey(
                entry.id,
                HomeCustomizeButton.moveDown,
              ),
              focusNode: _node(entry.id, HomeCustomizeButton.moveDown),
              icon: Icons.arrow_downward,
              label: l10n.homeCustomizeMoveDown(name),
              onPressed: () => _move(entry, HomeEntryMove.down),
            ),
            _RowButton(
              key: HomeCustomizeScreen.buttonKey(
                entry.id,
                HomeCustomizeButton.hide,
              ),
              focusNode: _node(entry.id, HomeCustomizeButton.hide),
              icon: Icons.visibility_off_outlined,
              label: l10n.homeCustomizeHide(name),
              onPressed: () => _setHidden(entry, hidden: true),
            ),
            if (widget.hasSettings(entry)) settingsButton(entry, name),
          ],
        ),
        ...group(
          l10n.homeCustomizeHiddenHeading,
          hidden,
          (entry, name) => [
            _RowButton(
              key: HomeCustomizeScreen.buttonKey(
                entry.id,
                HomeCustomizeButton.add,
              ),
              focusNode: _node(entry.id, HomeCustomizeButton.add),
              icon: Icons.add,
              label: l10n.homeCustomizeAdd(name),
              onPressed: () => _setHidden(entry, hidden: false),
            ),
            if (widget.hasSettings(entry)) settingsButton(entry, name),
          ],
        ),
        ...group(
          l10n.homeCustomizeUnavailableHeading,
          unavailable,
          (entry, name) => [
            _RowButton(
              key: HomeCustomizeScreen.buttonKey(
                entry.id,
                HomeCustomizeButton.remove,
              ),
              focusNode: _node(entry.id, HomeCustomizeButton.remove),
              icon: Icons.delete_outline,
              label: l10n.homeCustomizeRemove(name),
              onPressed: () => _remove(entry),
            ),
          ],
        ),
      ],
    );
  }
}

/// Whether the user has a layout, "Use the default", and the status line.
///
/// "Use the default" is always here once the layout is read, so focus has
/// somewhere to go whatever else leaves.
class _Header extends StatelessWidget {
  const _Header({
    required this.customized,
    required this.status,
    required this.useDefaultNode,
    required this.onUseDefault,
  });

  final bool customized;
  final String status;
  final FocusNode useDefaultNode;
  final VoidCallback onUseDefault;

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          customized
              ? l10n.homeCustomizeCustomized
              : l10n.homeCustomizeUsingDefault,
          style: theme.textTheme.bodyMedium,
        ),
        const BgeGap.sm(),
        OutlinedButton(
          key: HomeCustomizeScreen.useDefaultKey,
          focusNode: useDefaultNode,
          onPressed: onUseDefault,
          child: Text(l10n.homeCustomizeUseDefault),
        ),
        const BgeGap.sm(),
        // A live region, not an announcement (#191): what each action did.
        // Its line is kept while empty, so the rows don't move as it comes
        // and goes.
        Semantics(
          liveRegion: true,
          container: true,
          child: Text(
            status,
            key: HomeCustomizeScreen.statusKey,
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(top: tokens.spaceLg, bottom: tokens.spaceXs),
      child: BgeHeading(
        text,
        headingLevel: 2,
        style: Theme.of(context).textTheme.titleSmall,
      ),
    );
  }
}

/// A section's name above its buttons. Stacked, not side by side: at 320dp
/// and 200% text a name beside its buttons breaks a word to a line.
class _Row extends StatelessWidget {
  const _Row({required this.name, required this.buttons});

  final String name;
  final List<_RowButton> buttons;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(name, style: Theme.of(context).textTheme.titleMedium),
          Wrap(spacing: tokens.spaceXs, children: buttons),
        ],
      ),
    );
  }
}

/// One of a row's buttons, named with its section. Always enabled, even at
/// an edge, where it says so: a disabled button can't hold focus.
class _RowButton extends StatelessWidget {
  const _RowButton({
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  // Named by the icon's label, with the tooltip kept out of the semantics
  // tree, so a screen reader reads the name once.
  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: IconButton(
      focusNode: focusNode,
      onPressed: onPressed,
      icon: Icon(icon, semanticLabel: label),
    ),
  );
}
