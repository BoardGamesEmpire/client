import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/bloc/game_edit_bloc.dart';
import 'package:game_catalog/src/bloc/game_edit_event.dart';
import 'package:game_catalog/src/bloc/game_edit_state.dart';
import 'package:game_catalog/src/edit/game_edit_form.dart';
import 'package:game_catalog/src/edit/game_edit_leave_guard.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';
import 'package:game_catalog/src/widgets/catalog_slivers.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';

/// The page for editing a game's details (#1290), above the game's page.
///
/// A save is a direct write: it goes straight to the server, so Save is
/// disabled offline. The game is read from the server as the page opens,
/// never from the cache, so the form starts from what the server holds; a
/// read that fails offers Try again. Nothing is cached here: the game's
/// page reads the game again once a save lands.
///
/// ## Opening
///
/// - A game the user may not edit says so in the form's place: the check
///   that shows Edit on the game's page ([mayEditGame]), on what [access]
///   answers, with [userId] for a game they created. They can arrive from a
///   link, or after their access changed. It follows [access]: once the
///   answer allows it, the form opens in its place.
/// - While [access] has no answer yet, as on a link opened before the
///   session's first ask has come back, the page asks again and shows the
///   game loading, never a refusal. An ask that comes back with no answer
///   offers Try again, and an answer that lands meanwhile opens the form or
///   says no.
/// - A game the server doesn't have, or won't show this user, says so too.
///
/// The app bar's Back is the way out of any of these.
///
/// ## The outcomes
///
/// - A save that changed something calls [onSaved], says "Game updated" in
///   a SnackBar, which outlives the route, then leaves with `onLeave(true)`.
///   A save with nothing to send sent nothing, and leaves with
///   `onLeave(false)` without a word.
/// - A save that finds the game gone calls [onSaved] too, and leaves with
///   `onLeave(true)` without a word: the game's page, read again, says it is
///   gone.
/// - Any other failure keeps the user on the page, in a banner directly
///   above Save, until the next edit takes it down.
/// - A save or a game gone, answered while another page covers this one,
///   such as one the menu opened, is said then, and the page leaves once it
///   is on top again: leaving before would take that page instead.
///
/// ## Leaving with edits unsaved
///
/// There are two ways a route is taken away, and the page answers both
/// with the one question, "Discard your changes?". While it is open,
/// anything more that would take the route waits on its answer, and opens no
/// second one:
///
/// - **A pop**: the app bar's Back and the system's. The page refuses it
///   while the form holds edits, and asks: Discard leaves with
///   `onLeave(false)`, and Keep editing, a tap outside or Back closes the
///   question and stays.
/// - **The router taking the route without a pop**: the browser's Back and
///   Forward on the web, and a move to another location, such as a tab in
///   the navigation shell. A page can't refuse that itself, so whatever
///   holds its route asks [leaveGuard] first, and keeps the route when the
///   answer is no. Discard lets the route go where it was going.
///
/// While a save is on its way, either waits for its answer and asks
/// nothing: a pop is refused, and the router is told no, even with nothing
/// edited, as when Save fills the thumbnail from the image. The answer leaves
/// or stays. A save, Discard, a form as it opened (untouched, or with
/// every edit undone) and a [session] that has ended all let the route go
/// without a question, whichever way it then goes, so one leaving never
/// asks twice.
///
/// ## A save that outlives the page
///
/// The page makes and holds its bloc, rather than a `BlocProvider` that would
/// close it with the page, so a save the user is taken away from still ends
/// (#464). Left while one is on its way, the bloc
/// is kept until it settles, its outcome is said in a SnackBar over the
/// page the user went to (a failure by its banner's title, since the banner
/// went with the page), and then it closes, through `closeWhenSettled`. One
/// that settles while the route is still on its way out is said the same
/// way. That late outcome never calls [onLeave]: the user has already gone
/// somewhere. It still calls [onSaved] for a save that changed the game, so
/// the game's page hears of it. Nothing is said once [session] has ended
/// (#694).
///
/// Decoupled from DI like the other screens: the caller resolves the
/// per-server [remote] and the session's [access], hears of saves in
/// [onSaved], and leaves the page in [onLeave].
class GameEditScreen extends StatelessWidget {
  const GameEditScreen({
    required this.gameId,
    required this.remote,
    required this.session,
    required this.onLeave,
    required this.onSaved,
    this.access,
    this.userId,
    this.leaveGuard,
    super.key,
  });

  /// Key on Save.
  static const Key saveKey = Key('game_edit.save');

  /// Key on the banner of a save that failed, above Save.
  static const Key failureKey = Key('game_edit.failure');

  /// Key on the description's preview, in the field's place.
  static const Key previewKey = Key('game_edit.preview');

  /// Key on the note that a re-import replaces the edits, above Save.
  static const Key reimportNoteKey = Key('game_edit.reimport_note');

  /// Key on Write and Preview, above the description.
  static const Key descriptionModeKey = Key('game_edit.description_mode');

  /// Key on the description's length, under it.
  static const Key descriptionCountKey = Key('game_edit.description_count');

  /// Key on what shows while the game is read.
  static const Key loadingKey = Key('game_edit.loading');

  /// Key on what shows in the form's place for a game the user may not edit.
  static const Key notAllowedKey = Key('game_edit.not_allowed');

  /// Key on what shows in the form's place for a game the server doesn't
  /// have, or won't show this user.
  static const Key unavailableKey = Key('game_edit.unavailable');

  /// Key on what shows in the form's place when the game couldn't be read.
  static const Key loadFailedKey = Key('game_edit.load_failed');

  /// Key on what shows in the form's place when the session's access was
  /// asked again and still has no answer.
  static const Key accessUnknownKey = Key('game_edit.access_unknown');

  /// Keep editing, in the question Back asks with edits unsaved.
  static const Key keepEditingKey = Key('game_edit.keep_editing');

  /// Discard, in the question Back asks with edits unsaved.
  static const Key discardKey = Key('game_edit.discard');

  /// Key on the field bound to [control], one of `GameEditControls`.
  static Key fieldKey(String control) =>
      ValueKey<String>('game_edit.field.$control');

  /// The game to edit.
  final String gameId;

  /// The per-server games client the game is read and saved through.
  final GamesRemoteDataSource remote;

  /// What the signed-in user may do, which decides whether the form opens:
  /// see [mayEditGame]. Null opens no form.
  final CallerAccessRepository? access;

  /// Answers the signed-in user's id, for a game they created: see
  /// [mayEditGame]. Asked as the game arrives, and again as [access]
  /// changes, so a user named only after the page was built still counts.
  /// Null, or an answer of null, names no one.
  final String? Function()? userId;

  /// What the holder of this page's route asks before it takes the route
  /// away without a pop: see "Leaving with edits unsaved". Null where
  /// nothing takes a route that way.
  final GameEditLeaveGuard? leaveGuard;

  /// The user session this page was opened in, from the same container as
  /// [remote]. A save that settles after the page is gone is said only while
  /// it is live (#694).
  final SessionLease session;

  /// Called for each save that changed the game, or found it gone, as it
  /// lands: one that lands after the user has left included (#464). The one
  /// the page was first built with is the one called.
  final VoidCallback onSaved;

  /// Leaves the page after a save, with whether the game was saved, or after
  /// Discard, with false. Called once, and not for a save that lands once
  /// the user has left (#464), which [onSaved] still hears. A confirmation
  /// SnackBar is already showing after a save that changed something.
  ///
  /// It must take the route away whatever the page's guard says, as
  /// `Navigator.pop` and go_router's `pop` do: `maybePop` would be refused
  /// while the form holds edits. The one the page was first built with is
  /// the one called, beside [session].
  final ValueChanged<bool> onLeave;

  @override
  Widget build(BuildContext context) => _GameEditPage(
    // A new game is a new read, a new bloc and a new form: go_router keys a
    // page by its path pattern, so going from one game's edit to another's
    // rebuilds this in place.
    key: ValueKey<String>(gameId),
    screen: this,
  );
}

class _GameEditPage extends StatefulWidget {
  const _GameEditPage({required this.screen, super.key});

  final GameEditScreen screen;

  @override
  State<_GameEditPage> createState() => _GameEditPageState();
}

class _GameEditPageState extends State<_GameEditPage> {
  /// Held here rather than by a `BlocProvider`, which would close it with
  /// the page: a save still on its way then would never say how it ended.
  /// See [dispose].
  late final GameEditBloc _bloc;

  /// The lease the screen had when the bloc was made: [dispose] can't trust
  /// a later build's.
  late final SessionLease _session;

  /// The way out the screen had with [_session].
  late final ValueChanged<bool> _onLeave;

  /// The messenger above the route, which says a bar only while [_session]
  /// is live, and this page's strings, captured while it is mounted: a save
  /// that settles after it is gone is said with them.
  late final SessionMessenger _messenger = SessionMessenger(
    sessionIsLive: () => _session.isLive,
    sessionEnded: () => _session.ended,
  );
  late GameCatalogLocalizations _l10n;

  /// The game the form opened with, once it has. The form stays from then
  /// on, through a save and whatever comes of it, until the page goes.
  Game? _game;

  /// Whether the form's values differ from those it opened with, so that a
  /// pop asks first. Edits all undone are none.
  bool _edited = false;

  /// Whether the page has left through [GameEditScreen.onLeave], or holds
  /// a way out in [_heldLeave]. The route stays mounted through its exit,
  /// so nothing calls it again.
  bool _left = false;

  /// The `saved` of a way out held while another page covers this one,
  /// taken once it is on top again. Null when none is held.
  bool? _heldLeave;

  /// The question "Discard your changes?" while it is open, so that a
  /// second way out arriving meanwhile waits on the same answer and asks
  /// nothing more.
  Future<bool>? _leaveQuestion;

  /// Whether Discard was the answer to a question the router was waiting
  /// on: the router takes the route then, and a pop waiting on the same
  /// answer leaves it to.
  bool _takenByRouter = false;

  /// Whether Discard has been chosen. Whatever then takes the route is let
  /// through unasked.
  bool _discarded = false;

  /// Takes this page off [GameEditScreen.leaveGuard], once it is on one.
  void Function()? _detachGuard;

  @override
  void initState() {
    super.initState();
    final screen = widget.screen;
    _session = screen.session;
    _onLeave = screen.onLeave;
    // Read once here, and again only from Try again: never under the user's
    // edits, nor while a save is on its way.
    _bloc = GameEditBloc(
      gameId: screen.gameId,
      remote: screen.remote,
      access: screen.access,
      userId: screen.userId,
    )..add(const GameEditLoadRequested());
    _hearSaves(screen.onSaved);
    _detachGuard = screen.leaveGuard?.attach(_mayLeave);
  }

  /// Calls [onSaved] for each save that changed the game, or found it gone,
  /// for as long as the bloc lives: past the page, for a save that lands
  /// once the user has left (#464). The bloc's closing ends it.
  void _hearSaves(VoidCallback onSaved) {
    var previous = _bloc.state;
    _bloc.stream.listen((state) {
      final saved =
          state is GameEditSaved && state.changed ||
          previous is GameEditSaving && state is GameEditUnavailable;
      previous = state;
      if (saved) onSaved();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger.attach(context);
    _l10n = GameCatalogLocalizations.of(context);
    // Read here so the page hears when it is uncovered.
    if (ModalRoute.isCurrentOf(context) ?? true) _takeHeldLeave();
  }

  /// Leaves as [_heldLeave] says, after the frame: a pop can't run while
  /// the tree is building.
  void _takeHeldLeave() {
    final saved = _heldLeave;
    if (saved == null) return;
    _heldLeave = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.isCurrentOf(context) ?? true)) _onLeave(saved);
    });
  }

  @override
  void dispose() {
    _detachGuard?.call();
    // Left with a save on its way: it settles, is said while the session
    // lives, and the bloc closes then. Otherwise the page has already shown
    // whatever there was, and the bloc closes now.
    unawaited(
      closeWhenSettled<GameEditState>(
        current: _bloc.state,
        states: _bloc.stream,
        underWay: (state) => state is GameEditSaving,
        outcomeOf: _lateOutcome,
        say: _messenger.say,
        close: _bloc.close,
      ),
    );
    super.dispose();
  }

  /// What is said of a save that settled once the page went, or as it was
  /// going (#464): a save as the listener says it, and a failure by its
  /// banner's title, since the banner went with the page. A game gone since
  /// it was read is a save that failed: this page can't take the user to
  /// the game's page, which would say it is gone.
  String? _lateOutcome(GameEditState state) => switch (state) {
    GameEditSaved(changed: true) => _l10n.catalogEditSaved,
    GameEditFailed() || GameEditUnavailable() => _l10n.catalogEditFailedTitle,
    _ => null,
  };

  /// Answers a save that has just ended.
  void _onEnded(BuildContext context, GameEditState state) {
    if (_left) return;
    // Popped or removed, and mounted only for its exit: the user has left,
    // so the outcome is said as it would be once the page had gone, and
    // [GameEditScreen.onLeave] is not called (#464).
    if (ModalRoute.isActiveOf(context) == false) {
      _messenger.say(_lateOutcome(state));
      return;
    }
    // An outcome that leaves, while a page the menu opened covers this one:
    // leaving pops the top route, which is that page. The outcome is said
    // now, and the page leaves once it is on top again
    // ([didChangeDependencies]). A failure stays, covered or not.
    final leaves = state is GameEditSaved || state is GameEditUnavailable;
    if (leaves && ModalRoute.isCurrentOf(context) == false) {
      _left = true;
      _messenger.say(_lateOutcome(state));
      // A game gone leaves as saved: see [_onEnded]'s switch.
      _heldLeave = state is! GameEditSaved || state.changed;
      return;
    }
    switch (state) {
      case GameEditSaved(:final changed):
        // A SnackBar, since the next line takes this page away; the
        // messenger outlives the route.
        _leave(
          saved: changed,
          message: changed ? _l10n.catalogEditSaved : null,
        );
      case GameEditUnavailable():
        // The game's page, read again, says it is gone.
        _leave(saved: true);
      // A failure stays: the form draws it as a banner.
      case _:
        break;
    }
  }

  void _leave({required bool saved, String? message}) {
    _left = true;
    _messenger.say(message);
    _onLeave(saved);
  }

  void _onEdited(bool edited) {
    if (edited != _edited) setState(() => _edited = edited);
    _bloc.add(const GameEditEdited());
  }

  /// A pop the page refused, because the form holds edits.
  ///
  /// Read from the bloc, not the last build: `canPop` is only as new as the
  /// last frame.
  void _onPopRefused() {
    if (_left) return;
    // The save's answer leaves or stays, and a question open over it then
    // would be the route its leaving popped.
    if (_bloc.state is GameEditSaving) return;
    unawaited(_askThenLeave());
  }

  Future<void> _askThenLeave() async {
    final discard = await _askToLeave();
    if (!discard || !mounted || _left || _takenByRouter) return;
    // Taken by the router while the question was open, which a pop-up on
    // the root navigator outlives: the user has gone already, and leaving
    // again would take the page beneath.
    if (ModalRoute.isActiveOf(context) == false) return;
    _leave(saved: false);
  }

  /// What the route's holder is told when it asks to take the route away
  /// without a pop: see "Leaving with edits unsaved" on [GameEditScreen].
  ///
  /// Read from the bloc, not the last build, as [_onPopRefused] is.
  FutureOr<bool> _mayLeave() {
    // A session that has ended takes its pages with it, and asks nothing
    // (#928).
    if (!_session.isLive) return true;
    final state = _bloc.state;
    // On its way: held, as a pop is, even one with nothing edited, such as
    // the thumbnail filled from the image. The answer leaves or stays.
    if (!_left && state is GameEditSaving) return false;
    // Saved or Discarded already, or never edited: nothing to lose.
    if (_left || _discarded || !_edited || state is GameEditSaved) {
      return true;
    }
    return _askForRouter();
  }

  Future<bool> _askForRouter() async {
    final discard = await _askToLeave();
    if (discard) _takenByRouter = true;
    return discard;
  }

  /// Asks whether to discard the edits, and completes with whether the user
  /// chose to. One question at a time: asked again while it is open, it
  /// answers with the open one's answer.
  Future<bool> _askToLeave() => _leaveQuestion ??= _showLeaveQuestion();

  Future<bool> _showLeaveQuestion() async {
    try {
      final discard = await _LeaveDialog.show(context);
      if (discard) _discarded = true;
      return discard;
    } finally {
      _leaveQuestion = null;
    }
  }

  void _retry() => _bloc.add(const GameEditLoadRequested());

  @override
  Widget build(BuildContext context) => BlocProvider<GameEditBloc>.value(
    value: _bloc,
    child: BlocConsumer<GameEditBloc, GameEditState>(
      listenWhen: (previous, current) =>
          current is GameEditSaved ||
          (previous is GameEditSaving && current is! GameEditSaving),
      listener: _onEnded,
      builder: _build,
    ),
  );

  Widget _build(BuildContext context, GameEditState state) {
    final l10n = GameCatalogLocalizations.of(context);
    // The first game to edit is the form's for good: what comes after a
    // save (saved, or gone) carries none, and draws the form as it was
    // while the page leaves.
    final game = _game ??= switch (state) {
      GameEditEditing(:final game) ||
      GameEditSaving(:final game) ||
      GameEditFailed(:final game) => game,
      _ => null,
    };
    final title = Text(l10n.catalogEditTitle);

    if (game == null) {
      return BgePage(
        title: title,
        centerVertically: true,
        child: switch (state) {
          GameEditNotAllowed() => BgeEmptyState(
            key: GameEditScreen.notAllowedKey,
            title: l10n.catalogEditNotAllowedTitle,
            body: l10n.catalogEditNotAllowedBody,
          ),
          GameEditUnavailable() => BgeEmptyState(
            key: GameEditScreen.unavailableKey,
            title: l10n.catalogEditUnavailableTitle,
            body: l10n.catalogEditUnavailableBody,
          ),
          GameEditLoadFailed() => CatalogErrorState(
            key: GameEditScreen.loadFailedKey,
            title: l10n.catalogDetailFailedTitle,
            body: l10n.catalogDetailFailedBody,
            onRetry: _retry,
          ),
          // Whether the user may edit it is part of what is read: it couldn't
          // be, so it is said as a read that failed.
          GameEditAccessUnknown() => CatalogErrorState(
            key: GameEditScreen.accessUnknownKey,
            title: l10n.catalogDetailFailedTitle,
            body: l10n.catalogDetailFailedBody,
            onRetry: _retry,
          ),
          _ => Center(
            child: BgeLoadingState(
              key: GameEditScreen.loadingKey,
              label: l10n.catalogDetailLoading,
            ),
          ),
        },
      );
    }

    return PopScope<Object?>(
      // A save on its way holds the page, edited or not: see [_mayLeave].
      canPop:
          _left ||
          state is GameEditSaved ||
          (!_edited && state is! GameEditSaving),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onPopRefused();
      },
      child: BgePage(
        title: title,
        child: GameEditForm(
          game: game,
          state: state,
          onSubmit: (patch) => _bloc.add(GameEditSubmitted(patch)),
          onEdited: _onEdited,
        ),
      ),
    );
  }
}

/// Asks before the page is left with its edits unsaved. Keep editing, a tap
/// outside and Back all keep the page.
class _LeaveDialog extends StatelessWidget {
  const _LeaveDialog();

  /// Shows the question over [context]'s page, on the root navigator, and
  /// completes with whether the user chose to discard the edits.
  static Future<bool> show(BuildContext context) async {
    final discard = await showBgeDialog<bool>(
      context,
      semanticLabel: GameCatalogLocalizations.of(context).catalogEditLeaveTitle,
      builder: (_) => const _LeaveDialog(),
    );
    return discard ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);

    return AlertDialog(
      scrollable: true,
      semanticLabel: l10n.catalogEditLeaveTitle,
      title: Text(l10n.catalogEditLeaveTitle),
      content: Text(l10n.catalogEditLeaveBody),
      actions: [
        TextButton(
          key: GameEditScreen.keepEditingKey,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.catalogEditLeaveKeep),
        ),
        TextButton(
          key: GameEditScreen.discardKey,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.catalogEditLeaveDiscard),
        ),
      ],
    );
  }
}
