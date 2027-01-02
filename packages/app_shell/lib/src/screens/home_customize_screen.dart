import 'dart:async';

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/home/first_home_layout_read.dart';
import 'package:app_shell/src/home/home_layout_editing.dart';
import 'package:app_shell/src/home/home_layout_resolution.dart';
import 'package:app_shell/src/home/home_section_access.dart';
import 'package:app_shell/src/home/home_section_ids.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:hydration/hydration.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A button on one of [HomeCustomizeScreen]'s rows.
enum HomeCustomizeButton { moveUp, moveDown, hide, add, remove, settings }

/// Whose home page [HomeCustomizeScreen] changes.
enum HomeCustomizeFor {
  /// The signed-in user's own. It is kept on the device, so it can be changed
  /// with no connection.
  self,

  /// The one the server gives everyone without one of their own, for an admin
  /// (#1371). Its changes go straight to the server, so they need a
  /// connection.
  everyone,
}

/// Where the user chooses and arranges Home's sections (#1369).
///
/// Three groups, each left out while empty: the sections Home shows, in its
/// order, each with Move up, Move down and Hide; the ones the user hid, each
/// with Add; and saved ones this app can't draw, each with Remove. A user
/// with no layout of their own starts from the server's default (#1371). "Use
/// the default" deletes the user's, and asks first when that would delete
/// shelves they added that the default doesn't hold.
///
/// "Add a shelf" opens a form ([addShelf]) and puts the new shelf at the end,
/// up to [HomeSectionIds.maxAddedShelves] of them (#1481). A shelf the user
/// added has Remove wherever it is listed. Two rows with one name are told
/// apart by a number, in their buttons' names too; Home shows none.
///
/// A shown or hidden section with something to set also has Settings (#1480),
/// which opens a form ([openSettings]). The form only answers; this screen
/// saves the answer, over the entry as it stands by then, not as it stood
/// when the form opened, since another writer may have changed it meanwhile.
///
/// A layout has room for [HomeLayout.maxEntries] sections (#1371). A built-in
/// one that is new to the app once it is full is still a row, and isn't
/// saved. A press that only that stops from doing anything says so, as does
/// adding a shelf.
///
/// Nothing is offered until [editing] has said what is stored, so nothing
/// is saved over a layout the screen hasn't read, and nothing is saved
/// until the user acts, so opening and leaving keeps a user on the default.
/// On a device that has never read the server, a layout that isn't there may
/// only not be known yet, so the page waits for the first read as Home does
/// ([FirstHomeLayoutRead]). A change made before it would take the place of a
/// default the user was never shown.
/// A read that fails offers nothing either, only Try again, which reads the
/// layout anew.
///
/// Every change is saved at once, one after another through a queue. While
/// any is on its way, the rows show what the user did and the store's own
/// word waits. Each save is the whole layout, so the last one decides: if
/// it fails, the rows go back as stored once the queue drains, and the
/// screen says so. What each action did is said in a live region
/// in the header, and focus stays on the control the user pressed, or moves
/// to the one that took its place.
///
/// A save names the layout its rows came from. Once one from elsewhere has
/// taken its place, the save is refused; or the store took it, and drops it
/// when the server refuses it. Either way the rows show the other layout, and
/// the screen says why. One that no change was lost to is shown without a
/// word.
///
/// An admin arranges the server's default here too ([audience], #1371). "The
/// user" is then whoever has the page open, the default is the app's own
/// order, and the words say so. With no connection its buttons are disabled,
/// and the page says why.
class HomeCustomizeScreen extends StatefulWidget {
  const HomeCustomizeScreen({
    required this.editing,
    required this.known,
    required this.access,
    required this.labelOf,
    required this.hasSettings,
    required this.openSettings,
    this.hydration,
    this.firstReadWait = FirstHomeLayoutRead.defaultWait,
    this.addShelf,
    this.newShelfId = HomeSectionIds.newShelfId,
    this.audience = HomeCustomizeFor.self,
    super.key,
  });

  /// The home page shown, and where changes to it go.
  final HomeLayoutEditing editing;

  /// Whose home page [editing] holds.
  final HomeCustomizeFor audience;

  /// Every section id the app can build, in the default order.
  final List<String> known;

  /// Gives how the read of the server that [editing] asks for is going, a
  /// stream of its own each time. Null where nothing reads it behind
  /// [editing], and then the page offers what [editing] first says.
  final Stream<Hydration> Function()? hydration;

  /// How long the page waits for the server's first answer on a device that
  /// has never read it.
  final Duration firstReadWait;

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

  /// Opens the form for a new shelf over the screen. Gives the settings to
  /// add one with, or null when it was dismissed. Null offers no shelf to add.
  final Future<HomeShelfSettings?> Function(BuildContext context)? addShelf;

  /// Makes the id of a shelf being added.
  final String Function() newShelfId;

  /// Key on the row for the section [id].
  static Key rowKey(String id) => ValueKey('home_customize.row.$id');

  /// Key on [button] of the row for the section [id].
  static Key buttonKey(String id, HomeCustomizeButton button) =>
      ValueKey('home_customize.$id.${button.name}');

  /// Key on the "Use the default" button.
  static const Key useDefaultKey = Key('home_customize.use_default');

  /// Key on the "Add a shelf" button.
  static const Key addShelfKey = Key('home_customize.add_shelf');

  /// Keys on the buttons of the question "Use the default" asks.
  static const Key confirmDefaultKey = Key('home_customize.default_confirm');
  static const Key cancelDefaultKey = Key('home_customize.default_cancel');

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

  StreamSubscription<HomeLayouts>? _subscription;
  StreamSubscription<void>? _failures;

  /// The wait for the server's first answer, for a device without one.
  late final FirstHomeLayoutRead _firstRead = FirstHomeLayoutRead(
    onGivenUp: _showWithoutAnswer,
  );

  /// Whether the rows are up, from the store's word since [_subscribe].
  bool _loaded = false;

  /// Whether the store's read failed, so the screen offers only Try again.
  bool _readFailed = false;

  /// What the store last said, since [_subscribe].
  HomeLayouts? _stored;

  /// The [HomeLayouts.adoption] of what the rows came from, which every save
  /// of them names.
  int _adoption = 0;

  /// The [HomeLayouts.dropped] there is nothing to say of: the first one
  /// heard, then each one said.
  int? _droppedSaid;

  /// The layout the rows stand for: the user's own or the default they
  /// follow, as the store said it or as they have changed it since. Sections
  /// coming and going are laid over it.
  HomeLayout? _basis;

  /// The rows, as the user last left them.
  List<HomeLayoutEntry> _entries = const [];

  /// Whether the user has a layout of their own, as [_entries] stands.
  bool _customized = false;

  /// The tail of the save queue.
  Future<void> _pending = Future<void>.value();

  /// Saves queued and not yet finished.
  int _inFlight = 0;

  /// Whether the latest save failed.
  bool _failed = false;

  /// The [_adoption] the latest save named, when it was refused. The store's
  /// word of the layout it was refused for may be still to come.
  int? _refusedAt;

  /// What the save on its way stores, null for none.
  HomeLayout? _writing;

  /// Whether the store has said [_writing] since that save started, which
  /// marks it landed: whatever it says from then on is as new, or newer.
  bool _echoed = false;

  /// Bumped on each new store, so that the last one's saves and words
  /// change nothing here.
  int _generation = 0;

  /// Whether a form or a question this screen opened is up over it.
  bool _popupOpen = false;

  /// Each row's name and its number among the rows of that name, from 1, as
  /// last worked out by [_numberRows].
  final Map<String, ({String name, int number})> _numbers = {};

  String _status = '';
  int _statusToken = 0;

  /// Where the user's last action sends focus, until the frame it asked for
  /// is built. What the store says before then doesn't move it.
  FocusNode Function()? _focusNext;

  final Map<_ButtonId, FocusNode> _nodes = {};
  final FocusNode _useDefaultNode = FocusNode(
    debugLabel: 'HomeCustomizeScreen.useDefault',
  );
  final FocusNode _addShelfNode = FocusNode(
    debugLabel: 'HomeCustomizeScreen.addShelf',
  );

  @override
  void initState() {
    super.initState();
    _subscribe();
    widget.editing.refresh();
    _awaitFirstRead();
  }

  @override
  void didUpdateWidget(HomeCustomizeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.editing != oldWidget.editing) {
      // Another user's store: nothing of the last one's stays, and nothing
      // is offered until this one has said what it holds.
      _unsubscribe();
      _generation++;
      _pending = Future<void>.value();
      _inFlight = 0;
      _failed = false;
      _refusedAt = null;
      _loaded = false;
      _readFailed = false;
      _stored = null;
      _adoption = 0;
      _droppedSaid = null;
      _basis = null;
      _entries = const [];
      _customized = false;
      _numbers.clear();
      _statusToken++;
      _status = '';
      _subscribe();
      widget.editing.refresh();
      _awaitFirstRead();
    } else if (_loaded &&
        (!listEquals(widget.known, oldWidget.known) ||
            widget.access != oldWidget.access)) {
      // Laid over what the rows stand for, not what the store last said,
      // which a change still on its way, or just landed, has outrun.
      _entries = _rowsOf(_basis);
      _afterRowsChange(_focusedButton());
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    _firstRead.end();
    for (final node in _nodes.values) {
      node.dispose();
    }
    _useDefaultNode.dispose();
    _addShelfNode.dispose();
    super.dispose();
  }

  void _subscribe() {
    final generation = _generation;
    _subscription = widget.editing.watch().listen(
      (layouts) {
        if (!mounted || generation != _generation) return;
        _stored = layouts;
        _droppedSaid ??= layouts.dropped;
        if (_inFlight > 0) {
          if (layouts.own == _writing) _echoed = true;
          // While a change is on its way, the rows keep what the user did,
          // once there are rows: after Try again, saves from before the
          // failed read may still be on their way.
          if (_loaded) return;
        }
        if (!_loaded && _firstRead.isAwaitedBy(layouts)) return;
        _showStored();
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
        _unsubscribe();
        _firstRead.end();
        setState(() => _readFailed = true);
      },
    );
    _failures = widget.editing.failures.listen((_) {
      if (!mounted || generation != _generation) return;
      _failed = true;
      if (_inFlight == 0) _drained();
    });
  }

  void _unsubscribe() {
    unawaited(_subscription?.cancel());
    unawaited(_failures?.cancel());
    _subscription = null;
    _failures = null;
  }

  /// Waits for the read just asked for. Asked for first, so that the failure
  /// of one before it doesn't end the wait.
  void _awaitFirstRead() =>
      _firstRead.start(widget.hydration, wait: widget.firstReadWait);

  /// No answer came: offers what the store has said, or will say first.
  void _showWithoutAnswer() {
    if (!_loaded && _stored != null) _showStored();
  }

  /// Reads the layout anew after a read that failed.
  void _retry() {
    _unsubscribe();
    setState(() {
      _readFailed = false;
      _loaded = false;
      _stored = null;
      _statusToken++;
      _status = '';
    });
    _subscribe();
    _awaitFirstRead();
  }

  /// Sets the rows from the user's [own] layout, or from the server's default
  /// when they have none.
  void _show(HomeLayout? own) {
    _basis = own ?? _stored?.serverDefault;
    _customized = own != null;
    _entries = _rowsOf(_basis);
  }

  /// The rows [layout] gives, or the app's own order without one.
  List<HomeLayoutEntry> _rowsOf(HomeLayout? layout) => homeEditorEntries(
    saved: layout,
    known: widget.known,
    access: widget.access,
  );

  /// Sets the rows as the store last said, keeping focus off nothing, and
  /// says so when a change of the user's was lost to that.
  void _showStored() {
    _firstRead.end();
    final stored = _stored!;
    final focused = _focusedButton();
    final loss = _lossTo(stored);
    setState(() {
      _loaded = true;
      _adoption = stored.adoption;
      _show(stored.own);
    });
    _afterRowsChange(focused);
    if (loss != null) _say(loss);
  }

  /// What to say of a change of the user's that [stored] is without, or null
  /// with none lost since the last one said.
  String? _lossTo(HomeLayouts stored) {
    final refusedAt = _refusedAt;
    if (stored.dropped > _droppedSaid! ||
        (refusedAt != null && refusedAt != stored.adoption)) {
      _droppedSaid = stored.dropped;
      _refusedAt = null;
      _failed = false;
      return _words.changedElsewhere;
    }
    if (_failed) {
      _failed = false;
      return ShellLocalizations.of(context).homeCustomizeNotSaved;
    }
    return null;
  }

  _Words get _words => _Words(ShellLocalizations.of(context), widget.audience);

  // ── Saving ──────────────────────────────────────────────────────────────

  /// Shows [own], null for the default, and queues its save.
  void _put(HomeLayout? own) {
    setState(() => _show(own));
    _pruneAfterFrame();
    final editing = widget.editing;
    final generation = _generation;
    final adoption = _adoption;
    _inFlight++;
    _pending = _pending.then((_) async {
      if (generation == _generation) {
        _writing = own;
        _echoed = false;
      }
      try {
        final saved = await editing.save(own, adoption: adoption);
        // Each save is the whole layout, so the last one decides what is
        // stored: one that lands makes good a failure before it.
        if (generation == _generation) {
          _failed = false;
          _refusedAt = saved ? null : adoption;
        }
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

  /// The queue has emptied. The rows already show what was saved, and the
  /// store's word of it confirms them when it comes. It can come after the
  /// save has finished, so taking the rows from the last word now would
  /// flicker back to an older layout.
  ///
  /// The exceptions are a save that failed, and a word that is newer than
  /// what the rows show, which no later one may repeat. That is a layout from
  /// elsewhere in the place of the one they came from, or anything else the
  /// store said after the last save: another writer's layout, or a default
  /// that changed as the user went back to it.
  ///
  /// A save refused for a layout the store hasn't said yet waits for it.
  void _drained() {
    final stored = _stored;
    // None since Try again: its first word brings the rows.
    if (stored == null) return;
    if (!_loaded && _firstRead.isAwaitedBy(stored)) return;
    if (_failed ||
        stored.adoption != (_refusedAt ?? _adoption) ||
        (_echoed && (stored.own != _writing || stored.effective != _basis))) {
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
      _focusButtonAfterFrame((id, button));
      return;
    }
    if (_change(moved)) {
      final shown = [
        for (final entry in _entries)
          if (_isShown(entry)) entry.id,
      ];
      _say(l10n.homeCustomizeMoved(name, shown.indexOf(id) + 1, shown.length));
    }
    _focusButtonAfterFrame((id, button));
  }

  void _setHidden(HomeLayoutEntry entry, {required bool hidden}) {
    final l10n = ShellLocalizations.of(context);
    final id = entry.id;
    final name = _name(context, entry);
    if (_change(setHomeEntryHidden(_entries, id, hidden: hidden))) {
      _say(
        hidden ? l10n.homeCustomizeHidden(name) : l10n.homeCustomizeAdded(name),
      );
    }
    // The one the row ends up with, which is the one pressed when nothing
    // changed.
    _focusButtonAfterFrame((
      id,
      hidden ? HomeCustomizeButton.add : HomeCustomizeButton.hide,
    ));
  }

  void _remove(HomeLayoutEntry entry) {
    final name = _name(context, entry);
    final group = [
      for (final other in _entries)
        if (_groupOf(other) == _groupOf(entry)) other,
    ];
    final at = group.indexWhere((other) => other.id == entry.id);
    final next =
        group.elementAtOrNull(at + 1) ?? (at > 0 ? group[at - 1] : null);
    _change(removeHomeEntry(_entries, entry.id));
    _say(ShellLocalizations.of(context).homeCustomizeRemoved(name));
    if (next != null) {
      _focusButtonAfterFrame((next.id, _landingButton(next)));
      return;
    }
    _focusAfterFrame(
      () => _groupOf(entry) == _RowGroup.unavailable || widget.addShelf == null
          ? _useDefaultNode
          : _addShelfNode,
    );
  }

  /// The button of [entry]'s row that takes focus as the row beside it is
  /// removed: one that a second press by mistake undoes or dismisses, and
  /// Remove only where the row has no other.
  HomeCustomizeButton _landingButton(HomeLayoutEntry entry) =>
      switch (_groupOf(entry)) {
        _RowGroup.unavailable => HomeCustomizeButton.remove,
        _ when widget.hasSettings(entry) => HomeCustomizeButton.settings,
        _RowGroup.shown => HomeCustomizeButton.hide,
        _RowGroup.hidden => HomeCustomizeButton.add,
      };

  /// Opens a form or a question over the screen with [open], one at a time.
  ///
  /// Gives its answer, or null when there is nothing to do with one: another
  /// is up already, or the screen left, went to another user's store or could
  /// no longer read this one while it was open.
  Future<({T? answer})?> _ask<T>(Future<T?> Function() open) async {
    // A second press before the first one's pop-up is up.
    if (_popupOpen) return null;
    final generation = _generation;
    // Emptied, or a screen reader hears the last action's word again as the
    // screen comes back from under the pop-up.
    setState(() {
      _statusToken++;
      _status = '';
    });
    final T? answer;
    _popupOpen = true;
    try {
      answer = await open();
    } finally {
      _popupOpen = false;
    }
    if (!mounted || generation != _generation || _readFailed) return null;
    return (answer: answer);
  }

  Future<void> _editSettings(HomeLayoutEntry opened) async {
    final asked = await _ask(() => widget.openSettings(context, opened));
    if (asked == null || !mounted) return;
    final chosen = asked.answer;

    final l10n = ShellLocalizations.of(context);
    final button = (opened.id, HomeCustomizeButton.settings);
    if (!_offered().contains(button)) {
      // The section went while its form was open.
      if (chosen != null) _say(l10n.homeCustomizeNotSaved);
      _afterRowsChange(button);
      return;
    }
    _focusButtonAfterFrame(button);
    if (chosen == null) return;
    final entry = _entries.firstWhere((entry) => entry.id == opened.id);
    final updated = entry.copyWith(settings: chosen.writeOver(entry.settings));
    if (!widget.access.draws(updated)) {
      // What it now shows went while the form was open.
      _say(l10n.homeCustomizeNotSaved);
      return;
    }
    if (chosen != HomeShelfSettings.parse(entry.settings) &&
        !_change(
          setHomeEntrySettings(_entries, entry.id, updated.settings!),
        )) {
      return;
    }
    // Read from the rows as they now are, so a new title is said.
    final name = _name(context, updated);
    _say(
      HomeSectionIds.isAddedShelf(entry.id)
          ? l10n.homeCustomizeShelfUpdated(name)
          : l10n.homeCustomizeSettingsSaved(name, chosen.count),
    );
  }

  /// Why there is no adding another shelf now, or null when there is: the
  /// user has as many as they can add, or the layout has no room.
  String? _noMoreShelves(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    if (homeAddedShelfCount(_entries) >= HomeSectionIds.maxAddedShelves) {
      return l10n.homeCustomizeShelfLimit(HomeSectionIds.maxAddedShelves);
    }
    return homeHasRoom(_entries, basis: _basis, known: widget.known)
        ? null
        : _words.full;
  }

  Future<void> _addShelf() async {
    final open = widget.addShelf;
    if (open == null) return;
    var refusal = _noMoreShelves(context);
    if (refusal == null) {
      final asked = await _ask(() => open(context));
      if (asked == null || !mounted) return;
      final chosen = asked.answer;
      if (chosen == null) {
        _focusAfterFrame(_addShelfOrDefault);
        return;
      }
      final shelf = HomeLayoutEntry(
        widget.newShelfId(),
        settings: chosen.writeOver(null),
      );
      if (!widget.access.draws(shelf)) {
        // What it shows went while the form was open.
        _say(ShellLocalizations.of(context).homeCustomizeNotSaved);
        _focusAfterFrame(_addShelfOrDefault);
        return;
      }
      // Asked again: another writer may have added one meanwhile.
      refusal = _noMoreShelves(context);
      if (refusal == null) {
        _change(addHomeShelf(_entries, shelf));
        _say(
          ShellLocalizations.of(
            context,
          ).homeCustomizeShelfAdded(_name(context, shelf)),
        );
        _focusButtonAfterFrame((shelf.id, _landingButton(shelf)));
        return;
      }
    }
    _say(refusal);
    _focusAfterFrame(_addShelfOrDefault);
  }

  FocusNode _addShelfOrDefault() =>
      widget.addShelf == null ? _useDefaultNode : _addShelfNode;

  Future<void> _useDefault() async {
    // How many shelves the user has agreed to lose. There is no undo, so they
    // are asked again when there are more by the time they answer, as when
    // another device's layout has come meanwhile.
    var agreed = 0;
    for (var lost = _shelvesLost; lost > agreed; lost = _shelvesLost) {
      final count = lost;
      final asked = await _ask(() => _confirmDefault(context, _words, count));
      if (asked == null || !mounted) return;
      if (asked.answer != true) {
        _focusAfterFrame(() => _useDefaultNode);
        return;
      }
      agreed = count;
    }
    _focusAfterFrame(() => _useDefaultNode);
    if (!_customized) {
      _say(_words.alreadyDefault);
      return;
    }
    _put(null);
    _say(_words.usingDefault);
  }

  int get _shelvesLost =>
      homeShelvesLost(_entries, serverDefault: _stored?.serverDefault);

  /// Shows [entries] and queues their save. False, having only said why, when
  /// the layout has no room for the change: with the sections left out of what
  /// is saved, the page would be as it was.
  bool _change(List<HomeLayoutEntry> entries) {
    final saved = homeEntriesToSave(
      entries,
      basis: _basis,
      known: widget.known,
    );
    // An empty layout is stored as none.
    final own = saved.isEmpty ? null : HomeLayout(saved);
    if (entries.length > HomeLayout.maxEntries &&
        listEquals(_asListed(_rowsOf(own)), _asListed(_entries))) {
      _say(_words.full);
      return false;
    }
    // The rows come from what is saved, not from [entries]: a section left out
    // would count as listed there, and the next change would save 101.
    _put(own);
    return true;
  }

  /// [entries] in the order the page lists them, a group after another. Where
  /// one of a group stands among those of another doesn't show.
  List<HomeLayoutEntry> _asListed(List<HomeLayoutEntry> entries) => [
    for (final group in _RowGroup.values)
      for (final entry in entries)
        if (_groupOf(entry) == group) entry,
  ];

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

  /// Moves focus to [target] once the frame is built, or to "Use the default"
  /// when that is gone by then.
  void _focusAfterFrame(FocusNode Function() target) {
    _focusNext = target;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      // A later action's goes instead.
      if (!identical(_focusNext, target)) return;
      _focusNext = null;
      if (!mounted || _readFailed) return;
      final wanted = target();
      final node = wanted.parent == null ? _useDefaultNode : wanted;
      BgeFocusPark.orParked(node)?.requestFocus();
      final context = node.context;
      if (context != null && context.mounted) {
        Scrollable.ensureVisible(context);
      }
    }, debugLabel: 'HomeCustomizeScreen.focus');
  }

  /// As [_focusAfterFrame], to a row's [button] or its stand-in.
  void _focusButtonAfterFrame(_ButtonId button) =>
      _focusAfterFrame(() => _standIn(button));

  /// [button]'s node, or when the rows don't have it any more, as when a save
  /// failed at once, another of the same row's, or else "Use the default".
  FocusNode _standIn(_ButtonId button) {
    final offered = _offered();
    final (id, _) = button;
    final here = [
      button,
      (id, HomeCustomizeButton.hide),
      (id, HomeCustomizeButton.add),
      (id, HomeCustomizeButton.settings),
      (id, HomeCustomizeButton.remove),
    ].where(offered.contains).firstOrNull;
    return here == null ? _useDefaultNode : _node(here.$1, here.$2);
  }

  /// The row button that has focus, or whose place it is kept in, if any.
  _ButtonId? _focusedButton() {
    for (final MapEntry(:key, :value) in _nodes.entries) {
      if (BgeFocusPark.hasFocusOf(value)) return key;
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
        if (HomeSectionIds.isAddedShelf(entry.id))
          (entry.id, HomeCustomizeButton.remove),
      ],
  };

  /// After the rows changed by something other than the user's own action,
  /// keeps focus off nothing: it goes from [focused] to its [_standIn], unless
  /// an action of the user's has still to move it.
  void _afterRowsChange(_ButtonId? focused) {
    if (focused != null && _focusNext == null) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _readFailed) return;
        // A row that changes group is built anew there. The focus kept in a
        // disabled button's place goes with the old one.
        final gone = FocusManager.instance.primaryFocus == null;
        if (!gone && _offered().contains(focused)) return;
        BgeFocusPark.orParked(_standIn(focused))?.requestFocus();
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

  _RowGroup _groupOf(HomeLayoutEntry entry) => !widget.access.draws(entry)
      ? _RowGroup.unavailable
      : entry.hidden
      ? _RowGroup.hidden
      : _RowGroup.shown;

  bool _isShown(HomeLayoutEntry entry) => _groupOf(entry) == _RowGroup.shown;

  /// What [entry]'s row is called now: its section's name, with a number when
  /// another row has that name already.
  String _name(BuildContext context, HomeLayoutEntry entry) {
    _numberRows(context);
    return _rowName(context, entry);
  }

  /// As [_name], with the rows numbered already.
  String _rowName(BuildContext context, HomeLayoutEntry entry) {
    final row = _numbers[entry.id];
    return row == null
        ? _sectionName(context, entry)
        : _numbered(context, row.name, row.number);
  }

  String _sectionName(BuildContext context, HomeLayoutEntry entry) =>
      widget.labelOf(context, entry) ??
      ShellLocalizations.of(context).homeCustomizeUnknownSection(entry.id);

  String _numbered(BuildContext context, String name, int number) => number == 1
      ? name
      : ShellLocalizations.of(context).homeCustomizeNumbered(name, number);

  /// Numbers the rows whose names are alike, in layout order.
  ///
  /// A row keeps its number while it is here under the same name, so moving
  /// or hiding one never swaps two names. A row that is new, or has a new
  /// name, takes the lowest number that makes it unlike every other row, one
  /// that is titled "Random games (2)" included.
  void _numberRows(BuildContext context) {
    final names = {
      for (final entry in _entries) entry.id: _sectionName(context, entry),
    };
    _numbers.removeWhere((id, row) => names[id] != row.name);
    final taken = {
      for (final row in _numbers.values)
        _numbered(context, row.name, row.number),
    };
    for (final MapEntry(key: id, value: name) in names.entries) {
      if (_numbers.containsKey(id)) continue;
      var number = 1;
      while (!taken.add(_numbered(context, name, number))) {
        number++;
      }
      _numbers[id] = (name: name, number: number);
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    final words = _words;
    if (_readFailed) {
      return BgePage.slivers(
        title: Text(words.title),
        width: BgePageWidth.pane,
        slivers: [
          BgeStateSliver(
            child: BgeErrorState(
              icon: Icons.error_outline,
              title: words.readFailed,
              body: l10n.homeCustomizeReadFailedBody,
              retryLabel: l10n.homeCustomizeRetry,
              retryKey: HomeCustomizeScreen.retryKey,
              onRetry: _retry,
            ),
          ),
        ],
      );
    }
    if (!_loaded) return HomeCustomizeLoadingPage(audience: widget.audience);

    // Once for all the rows, of which there can be a hundred.
    _numberRows(context);

    final shown = <HomeLayoutEntry>[];
    final hidden = <HomeLayoutEntry>[];
    final unavailable = <HomeLayoutEntry>[];
    for (final entry in _entries) {
      (switch (_groupOf(entry)) {
        _RowGroup.shown => shown,
        _RowGroup.hidden => hidden,
        _RowGroup.unavailable => unavailable,
      }).add(entry);
    }

    final needsServer = widget.audience == HomeCustomizeFor.everyone;

    Widget row(
      HomeLayoutEntry entry,
      List<_RowButton> Function(HomeLayoutEntry entry, String name) buttons,
    ) {
      final name = _rowName(context, entry);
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
      needsServer: needsServer,
      focusNode: _node(entry.id, HomeCustomizeButton.settings),
      icon: Icons.tune,
      label: l10n.homeCustomizeSettings(name),
      onPressed: () => unawaited(_editSettings(entry)),
    );

    _RowButton removeButton(HomeLayoutEntry entry, String name) => _RowButton(
      key: HomeCustomizeScreen.buttonKey(entry.id, HomeCustomizeButton.remove),
      needsServer: needsServer,
      focusNode: _node(entry.id, HomeCustomizeButton.remove),
      icon: Icons.delete_outline,
      label: l10n.homeCustomizeRemove(name),
      onPressed: () => _remove(entry),
    );

    /// What a row the session can draw ends with, shown or hidden.
    List<_RowButton> lastButtons(HomeLayoutEntry entry, String name) => [
      if (widget.hasSettings(entry)) settingsButton(entry, name),
      if (HomeSectionIds.isAddedShelf(entry.id)) removeButton(entry, name),
    ];

    return BgePage.slivers(
      title: Text(words.title),
      width: BgePageWidth.pane,
      semanticChildCount: _entries.length,
      header: _Header(
        words: words,
        needsServer: needsServer,
        customized: _customized,
        status: _status,
        useDefaultNode: _useDefaultNode,
        onUseDefault: () => unawaited(_useDefault()),
        addShelfNode: _addShelfNode,
        onAddShelf: widget.addShelf == null
            ? null
            : () => unawaited(_addShelf()),
      ),
      slivers: [
        ...group(
          words.shownHeading,
          shown,
          (entry, name) => [
            _RowButton(
              key: HomeCustomizeScreen.buttonKey(
                entry.id,
                HomeCustomizeButton.moveUp,
              ),
              needsServer: needsServer,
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
              needsServer: needsServer,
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
              needsServer: needsServer,
              focusNode: _node(entry.id, HomeCustomizeButton.hide),
              icon: Icons.visibility_off_outlined,
              label: l10n.homeCustomizeHide(name),
              onPressed: () => _setHidden(entry, hidden: true),
            ),
            ...lastButtons(entry, name),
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
              needsServer: needsServer,
              focusNode: _node(entry.id, HomeCustomizeButton.add),
              icon: Icons.add,
              label: l10n.homeCustomizeAdd(name),
              onPressed: () => _setHidden(entry, hidden: false),
            ),
            ...lastButtons(entry, name),
          ],
        ),
        ...group(
          l10n.homeCustomizeUnavailableHeading,
          unavailable,
          (entry, name) => [removeButton(entry, name)],
        ),
      ],
    );
  }
}

/// Which of the screen's groups a row is in, as they come down the page.
enum _RowGroup { shown, hidden, unavailable }

/// What the screen says of whose home page it is.
class _Words {
  const _Words(this._l10n, this._audience);

  final ShellLocalizations _l10n;
  final HomeCustomizeFor _audience;

  String _for({required String self, required String everyone}) =>
      switch (_audience) {
        HomeCustomizeFor.self => self,
        HomeCustomizeFor.everyone => everyone,
      };

  String get title =>
      _for(self: _l10n.homeCustomizeTitle, everyone: _l10n.homeDefaultTitle);

  /// Who sees the page, or null where that is the user.
  String? get intro => switch (_audience) {
    HomeCustomizeFor.self => null,
    HomeCustomizeFor.everyone => _l10n.homeDefaultIntro,
  };

  String get loading => _for(
    self: _l10n.homeCustomizeLoading,
    everyone: _l10n.homeDefaultLoading,
  );

  String get readFailed => _for(
    self: _l10n.homeCustomizeReadFailedTitle,
    everyone: _l10n.homeDefaultReadFailedTitle,
  );

  String get customized => _for(
    self: _l10n.homeCustomizeCustomized,
    everyone: _l10n.homeDefaultCustomized,
  );

  String get usingDefault => _for(
    self: _l10n.homeCustomizeUsingDefault,
    everyone: _l10n.homeDefaultUsingApps,
  );

  String get useDefault => _for(
    self: _l10n.homeCustomizeUseDefault,
    everyone: _l10n.homeDefaultUseApps,
  );

  String get alreadyDefault => _for(
    self: _l10n.homeCustomizeAlreadyDefault,
    everyone: _l10n.homeDefaultAlreadyApps,
  );

  String get confirmTitle => _for(
    self: _l10n.homeCustomizeDefaultConfirmTitle,
    everyone: _l10n.homeDefaultConfirmTitle,
  );

  String confirmBody(int shelves) => _for(
    self: _l10n.homeCustomizeDefaultConfirmBody(shelves),
    everyone: _l10n.homeDefaultConfirmBody(shelves),
  );

  String get shownHeading => _for(
    self: _l10n.homeCustomizeShownHeading,
    everyone: _l10n.homeDefaultShownHeading,
  );

  String get changedElsewhere => _for(
    self: _l10n.homeCustomizeChangedElsewhere,
    everyone: _l10n.homeDefaultChangedElsewhere,
  );

  String get full => _for(
    self: _l10n.homeCustomizeFull(HomeLayout.maxEntries),
    everyone: _l10n.homeDefaultFull(HomeLayout.maxEntries),
  );
}

/// [HomeCustomizeScreen] before there is a home page to show. Its own, and
/// that of a route still waiting for what the screen needs.
class HomeCustomizeLoadingPage extends StatelessWidget {
  const HomeCustomizeLoadingPage({required this.audience, super.key});

  /// Whose home page is being read.
  final HomeCustomizeFor audience;

  @override
  Widget build(BuildContext context) {
    final words = _Words(ShellLocalizations.of(context), audience);
    return BgePage.slivers(
      title: Text(words.title),
      width: BgePageWidth.pane,
      slivers: [
        BgeStateSliver(child: BgeLoadingState(label: words.loading)),
      ],
    );
  }
}

/// Asks whether to go back to the default, which deletes the [added] shelves
/// the user added. True only when they said so.
Future<bool?> _confirmDefault(BuildContext context, _Words words, int added) {
  final l10n = ShellLocalizations.of(context);
  final title = words.confirmTitle;
  return showBgeDialog<bool>(
    context,
    semanticLabel: title,
    builder: (context) {
      void close({required bool confirmed}) {
        // Still up while it closes: a second press would close the page
        // beneath.
        if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
        Navigator.of(context).pop(confirmed);
      }

      return BgeAlertDialog(
        title: title,
        content: Text(words.confirmBody(added)),
        actions: [
          TextButton(
            key: HomeCustomizeScreen.cancelDefaultKey,
            onPressed: () => close(confirmed: false),
            child: Text(l10n.homeCustomizeDefaultCancel),
          ),
          TextButton(
            key: HomeCustomizeScreen.confirmDefaultKey,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => close(confirmed: true),
            child: Text(words.useDefault),
          ),
        ],
      );
    },
  );
}

/// Whether the user has a layout, "Add a shelf" where one can be, "Use the
/// default", the status line, and while the page's buttons wait for a
/// connection, why.
///
/// "Use the default" is always here once the layout is read, so focus has
/// somewhere to go whatever else leaves.
class _Header extends StatelessWidget {
  const _Header({
    required this.words,
    required this.needsServer,
    required this.customized,
    required this.status,
    required this.useDefaultNode,
    required this.onUseDefault,
    required this.addShelfNode,
    required this.onAddShelf,
  });

  final _Words words;

  /// As for [_ServerGate].
  final bool needsServer;
  final bool customized;
  final String status;
  final FocusNode useDefaultNode;
  final VoidCallback onUseDefault;
  final FocusNode addShelfNode;

  /// Null where there is nothing a shelf could be added to show.
  final VoidCallback? onAddShelf;

  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final l10n = ShellLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (words.intro case final intro?) ...[
          Text(intro, style: theme.textTheme.bodyMedium),
          const BgeGap.sm(),
        ],
        Text(
          customized ? words.customized : words.usingDefault,
          style: theme.textTheme.bodyMedium,
        ),
        const BgeGap.sm(),
        Wrap(
          spacing: tokens.spaceSm,
          runSpacing: tokens.spaceXs,
          children: [
            if (onAddShelf != null)
              // Enabled at the limit too, where it says so.
              _ServerGate(
                needsServer: needsServer,
                builder: ({required open}) => OutlinedButton(
                  key: HomeCustomizeScreen.addShelfKey,
                  focusNode: addShelfNode,
                  onPressed: open ? onAddShelf : null,
                  child: Text(l10n.homeCustomizeAddShelf),
                ),
              ),
            _ServerGate(
              needsServer: needsServer,
              builder: ({required open}) => OutlinedButton(
                key: HomeCustomizeScreen.useDefaultKey,
                focusNode: useDefaultNode,
                onPressed: open ? onUseDefault : null,
                child: Text(words.useDefault),
              ),
            ),
          ],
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
        // Once for the page. Each button has it as its hint.
        if (needsServer && BgeConnectivityScope.offlineOf(context))
          const BgeOnlineOnlyNote(),
      ],
    );
  }
}

/// A button that is disabled while there is no connection and it
/// [needsServer], and says why. It keeps focus in its place meanwhile.
class _ServerGate extends StatelessWidget {
  const _ServerGate({required this.needsServer, required this.builder});

  /// Whether what the button does goes straight to the server.
  final bool needsServer;

  /// Builds the button, disabled unless it is `open`.
  final Widget Function({required bool open}) builder;

  @override
  Widget build(BuildContext context) => needsServer
      ? BgeOnlineOnly(
          showNote: false,
          child: builder(open: !BgeConnectivityScope.offlineOf(context)),
        )
      : builder(open: true);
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

/// One of a row's buttons, named with its section. Enabled even at an edge,
/// where it says so: a disabled button can't hold focus. Only a connection
/// that it waits for disables it.
class _RowButton extends StatelessWidget {
  const _RowButton({
    required this.needsServer,
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  /// As for [_ServerGate].
  final bool needsServer;
  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  // Named by the icon's label, with the tooltip kept out of the semantics
  // tree, so a screen reader reads the name once.
  @override
  Widget build(BuildContext context) => _ServerGate(
    needsServer: needsServer,
    builder: ({required open}) => Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: IconButton(
        focusNode: focusNode,
        onPressed: open ? onPressed : null,
        icon: Icon(icon, semanticLabel: label),
      ),
    ),
  );
}
