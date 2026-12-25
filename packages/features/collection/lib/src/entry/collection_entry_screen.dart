import 'dart:async';

import 'package:analytics/analytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_collection/l10n/game_collection_localizations.dart';
import 'package:game_collection/src/copies/copies_section.dart';
import 'package:game_collection/src/copies/copy_form_sheet.dart';
import 'package:game_collection/src/entry/collection_entry_bloc.dart';
import 'package:game_collection/src/entry/collection_entry_event.dart';
import 'package:game_collection/src/entry/collection_entry_state.dart';
import 'package:game_collection/src/entry/collection_reach_copy.dart';
import 'package:game_collection/src/entry/edit_collection_entry_sheet.dart';
import 'package:game_collection/src/entry/remove_from_collection_dialog.dart';
import 'package:game_collection/src/entry/shown_entry_builder.dart';
import 'package:game_collection/src/history/copy_corrections.dart';
import 'package:game_collection/src/history/history_outcome_banner.dart';
import 'package:game_collection/src/history/past_copies_section.dart';
import 'package:game_collection/src/history/past_copy.dart';
import 'package:game_collection/src/medium_label.dart';
import 'package:game_collection/src/sync/collection_sync.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One entry of the collection (#46): the game, the entry's fields, its copies
/// (#1134), and the app bar's Edit and Remove.
///
/// ## The page is thin
///
/// The content is [CollectionEntryDetail], and this screen is a `BgePage`
/// around it, plus the bloc it reads, the app bar's actions and what is said
/// of their outcomes. #680's two-pane form can host the detail beside the
/// list without this page, as it hosts the list's sliver without the list's.
///
/// The app bar has no title. The content's heading, the game's title, names
/// the screen; a section name beside Edit and Remove was cut to its first
/// letter at 320dp and 2x text.
///
/// ## Edit and Remove
///
/// Each is named by its visible label, which every screen reader reads:
/// VoiceOver doesn't take a tooltip as a name. Both are there while the entry
/// is live, and stay in place while a save or a removal is under way
/// (STYLE_GUIDE §5, "Disable, don't hide"), as #1191 has it. The one whose
/// own press started it does nothing, keeps the keyboard focus a user left on
/// it, and says so in its label, "Saving…" or "Removing…", as it starts. The
/// other is disabled, and a `BgeFocusPark` keeps the focus it had in its
/// place until it is available again. So the only edit sheet that can be open
/// when a save ends is the one that submitted it.
///
/// ## What it says
///
/// Every outcome of an edit or a removal is said here, since the edit sheet
/// can be dismissed while its save is under way. A failed removal is said in a
/// banner at the page's foot (#1191). The rest are said in a SnackBar on the
/// messenger above the route:
///
/// - A save says whether the server has it, it waits to sync, or the server
///   refused it. A save that changed nothing says nothing.
/// - A failed save is the open sheet's to show. One that fails after its
///   sheet was dismissed is said here, so it is never silent.
/// - A removal that lands while this screen is the top route closes it, and
///   is said over the page beneath. While a removal is under way, Edit,
///   Remove, the title's link, the copies and "Add a copy" do nothing, so
///   nothing of this screen's own opens over it. One that lands while
///   another route covers it is said over that route, and the screen stays,
///   showing the entry gone, with nothing held. A failed removal is said in
///   the banner, and the screen stays. Where Remove had the focus as it
///   failed, the focus goes to the banner's Dismiss, and a Dismiss pressed
///   with the focus on it hands it back to Remove. The banner goes with the
///   entry, as it goes elsewhere, and doesn't come back with it.
///
/// The screen holds its bloc, not a `BlocProvider`. One left while a save or
/// a removal is under way keeps the bloc until it settles, says the outcome
/// over the page the user went to (a failure too), and then closes it, as
/// #45's dismissed add does, through `closeWhenSettled`. A copy added from here
/// is its sheet's own to say ([showAddCopySheet], #1134), and neither holds
/// Edit and Remove nor is held by them, save that a removal under way holds
/// "Add a copy". One that settles
/// while the route is still on its way out is said the same way, and
/// nothing else is done. No outcome is said once [session] has ended,
/// whether the screen is gone or still leaving: it is no news to whoever
/// signs in next (#694). The bloc closes either way. A removal that settles
/// after the user left closes nothing.
///
/// Remove asks first, why the game left and when too
/// ([showRemoveFromCollectionDialog], #1134), and says how many copies go where
/// there are several. A date the user left at today goes unsaid to the
/// repository, which dates the removal itself and lets the server correct it.
/// So it is recorded on the day it is queued, which past midnight is not the
/// one the dialog showed. A date left where the dialog started it later than
/// today, at a copy acquired further east, is sent as it was shown: today would
/// end before that copy was acquired, and the dialog refuses it.
///
/// A game the server has yet to confirm goes copy by copy, each by a removal of
/// its own, and its page says and does the same ([CollectionEntryBloc]). The
/// date of those is not corrected. A game another device has too is back once
/// they have synced, with that device's copy.
///
/// ## Under a copy's page
///
/// A copy's page opens over this one, and so can the game's. Nothing drawn here
/// goes while one does ([ShownEntryBuilder]), so an entry that goes with its
/// last copy, removed from that copy's page, is never seen or heard to go: both
/// pages close together. What else changes meanwhile is drawn at once.
///
/// ## Removed elsewhere
///
/// An entry removed on another device, which arrives with a hydrate, shows
/// the gone state with nothing to edit or remove. The screen doesn't leave on
/// its own: it says that the entry went, and not where it was removed, which
/// it can't tell (#1221). An entry the cache doesn't hold yet
/// is loading while [hydration] says the hydrate could still bring it (see
/// [CollectionEntryBloc]).
///
/// ## Past copies (#1134)
///
/// Under the copies, where [corrections] is given, "Past copies" lists those
/// the user removed or took back, read from the server as the page opens
/// ([PastCopiesSection]). The gone state lists them too, once the server's
/// read has the entry removed, so a copy that went with the game says so, and
/// a restore or an undo from its page can bring the game back.
///
/// ## Rating history (#1134)
///
/// Under the rating, where [onOpenRatingHistory] is given, "Rating history"
/// opens the history of the user's rating of the game.
class CollectionEntryScreen extends StatefulWidget {
  const CollectionEntryScreen({
    required this.repository,
    required this.sender,
    required this.session,
    required this.analytics,
    required this.entryId,
    this.hydration,
    this.onOpenGame,
    this.onOpenCopy,
    this.corrections,
    this.onOpenPastCopy,
    this.onOpenRatingHistory,
    this.onIdMoved,
    this.watchFriendsSeeCollection,
    super.key,
  });

  /// Key on the app bar's Edit.
  static const Key editKey = Key('collection_entry.edit');

  /// Key on the app bar's Remove.
  static const Key removeKey = Key('collection_entry.remove');

  /// Key on the game's title where it is the link to the game's page (#1207).
  static const Key titleLinkKey = Key('collection_entry.title_link');

  /// Key on the content's "Rating history".
  static const Key ratingHistoryKey = Key('collection_entry.rating_history');

  /// Key on the banner at the page's foot that says a removal failed, and on
  /// its Dismiss (#1191).
  static const Key outcomeKey = Key('collection_entry.outcome');
  static const Key outcomeDismissKey = Key('collection_entry.outcome.dismiss');

  /// Key on the line that says who can see the entry, which opens the edit
  /// sheet (#264).
  static const Key reachKey = Key('collection_entry.reach');

  /// Key on the gone state.
  static const Key goneKey = Key('collection_entry.gone');

  /// Key on the couldn't-load state.
  static const Key errorKey = Key('collection_entry.error');

  /// Key on the couldn't-load state's retry.
  static const Key retryKey = Key('collection_entry.retry');

  /// Key on the spinner shown until the entry is read.
  static const Key loadingKey = Key('collection_entry.loading');

  /// The user-session collection repository.
  ///
  /// It and [sender] must be the active session's: the caller resolves them
  /// per route build. One held across a session change is disposed, and
  /// throws.
  final GameCollectionRepository repository;

  /// Sends an edit or a removal at once, as every write that queues one does.
  final SyncOperationSender sender;

  /// The user session this screen was opened in, from the same container as
  /// [repository] and [sender]. An outcome that settles after the screen is
  /// gone is said only while it is live (#694).
  final SessionLease session;

  /// Records what the user did, for the session [session] is the lease of
  /// (#976).
  final AnalyticsRecorder analytics;

  /// The entry shown.
  ///
  /// The bloc watches the one it was made for, so the caller builds the
  /// screen afresh for another entry, whose location go_router shows on the
  /// same page. The id the server gave this one is not another entry.
  final String entryId;

  /// The collection hydrate's status, or null where the composition runs
  /// none. Read once, when the screen is first built.
  final Stream<Hydration>? hydration;

  /// See [CollectionEntryDetail.onOpenGame].
  final void Function(BuildContext context, String gameId)? onOpenGame;

  /// See [CollectionEntryDetail.onOpenCopy].
  final void Function(BuildContext context, String copyId)? onOpenCopy;

  /// See [CollectionEntryDetail.corrections].
  final CopyCorrections? corrections;

  /// See [CollectionEntryDetail.onOpenPastCopy].
  final void Function(BuildContext context, PastCopy copy)? onOpenPastCopy;

  /// See [CollectionEntryDetail.onOpenRatingHistory].
  final void Function(BuildContext context, String entryId)?
  onOpenRatingHistory;

  /// Told, with this screen's context, that the entry moved from the id the
  /// screen was on to the one the server gave it, and that the screen
  /// followed it (#1077). Its location still names the old one. A later build
  /// with the new [entryId] changes nothing the screen shows.
  final void Function(BuildContext context)? onIdMoved;

  /// See [showEditCollectionEntrySheet].
  final Stream<bool> Function()? watchFriendsSeeCollection;

  @override
  State<CollectionEntryScreen> createState() => _CollectionEntryScreenState();
}

class _CollectionEntryScreenState extends State<CollectionEntryScreen> {
  /// Held here rather than by a `BlocProvider`, which would close it with
  /// the route: a save or a removal still under way then would never say how
  /// it ended. See [dispose].
  late final CollectionEntryBloc _bloc;

  /// The lease [widget] had when the bloc was made, beside the repository it
  /// came from: [dispose] can't trust a later build's.
  late final SessionLease _session;

  /// The messenger above the route, which says a bar only while [_session] is
  /// live, and this screen's strings, captured while the screen is mounted: an
  /// outcome that settles after it is gone is said with them, and [dispose]
  /// can't look them up.
  late final SessionMessenger _messenger = SessionMessenger(
    sessionIsLive: () => _session.isLive,
    sessionEnded: () => _session.ended,
  );
  late GameCollectionLocalizations _l10n;

  /// Whether this screen's edit sheet is open: from its opening until it
  /// starts to close, when the sheet's future completes. A save that fails
  /// meanwhile is the sheet's to show.
  bool _sheetOpen = false;

  /// Whether "Add a copy" has been pressed, until its sheet closes: a second
  /// press before it is up opens no other.
  bool _adding = false;

  /// Remove's focus node, which the failed removal's Dismiss hands the focus
  /// back to.
  final FocusNode _removeFocus = FocusNode(
    debugLabel: 'Collection entry remove',
  );

  /// Edit's, which takes it there while Remove can't: Remove is disabled only
  /// while a save runs, and Edit is then inert, which keeps it focusable.
  final FocusNode _editFocus = FocusNode(debugLabel: 'Collection entry edit');

  /// The failed removal's Dismiss, which takes the focus where Remove had it.
  final FocusNode _dismissFocus = FocusNode(
    debugLabel: 'Collection entry outcome dismiss',
  );

  /// What the banner at the page's foot says of a failed removal, until it is
  /// dismissed or replaced, and how many it has said, so that each is news.
  String? _removalFailure;
  int _removalFailures = 0;

  /// The past copy last opened from the gone view's "Past copies", until the
  /// screen is the top one again: where it is brought back on its page, the
  /// entry revives, and the live view built in the gone view's place while
  /// that page covers this one takes it, to hand its row the focus (#1134).
  String? _openedFromGone;

  /// The past copy opened from the gone view, taken once.
  String? _takeOpenedFromGone() {
    final copyId = _openedFromGone;
    _openedFromGone = null;
    return copyId;
  }

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _bloc = CollectionEntryBloc(
      repository: widget.repository,
      sender: widget.sender,
      analytics: widget.analytics,
      entryId: widget.entryId,
      hydration: widget.hydration,
      onIdMoved: () {
        if (mounted) widget.onIdMoved?.call(context);
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger.attach(context);
    _l10n = GameCollectionLocalizations.of(context);
    // Back on top: a live view built while that copy's page covered this one
    // has taken it already.
    if (ModalRoute.isCurrentOf(context) ?? true) _openedFromGone = null;
  }

  @override
  void dispose() {
    // Left with a save or a removal under way: it settles, is said while the
    // session lives, and the bloc closes then. Otherwise there is nothing
    // left to say.
    unawaited(
      closeWhenSettled<CollectionEntryState>(
        current: _bloc.state,
        states: _bloc.stream,
        underWay: (state) => _underWay(state.action),
        outcomeOf: _outcomeOf,
        say: _messenger.say,
        close: _bloc.close,
      ),
    );
    _removeFocus.dispose();
    _editFocus.dispose();
    _dismissFocus.dispose();
    super.dispose();
  }

  static bool _underWay(CollectionEntryAction action) =>
      action == CollectionEntryAction.saving ||
      action == CollectionEntryAction.removing;

  String? _outcomeOf(CollectionEntryState state) {
    final l10n = _l10n;
    // Read only for a removal's outcome: Remove is offered only once there
    // is an item, and the bloc keeps it through the removal.
    String title() => state.item!.title;

    return switch (state.action) {
      // A save that changed nothing made no call, and says nothing.
      CollectionEntryAction.saved when !state.changed => null,
      CollectionEntryAction.saved => switch (state.sync) {
        CollectionSync.queued => l10n.collectionEntrySavedQueued,
        CollectionSync.refused => l10n.collectionEntryRefused,
        // A save that changed something sent it, so it has a sync; it is in
        // the entry either way.
        CollectionSync.synced || null => l10n.collectionEntrySaved,
      },
      CollectionEntryAction.saveFailed => l10n.editCollectionFailedTitle,
      CollectionEntryAction.removed => switch (state.sync) {
        CollectionSync.queued => l10n.collectionEntryRemovedQueued(title()),
        CollectionSync.refused => l10n.collectionEntryRefused,
        // Null when it was already removed, which is what was asked.
        CollectionSync.synced || null => l10n.collectionEntryRemoved(title()),
      },
      CollectionEntryAction.removeFailed => l10n.collectionEntryRemoveFailed(
        title(),
      ),
      CollectionEntryAction.idle ||
      CollectionEntryAction.saving ||
      CollectionEntryAction.removing => null,
    };
  }

  Future<void> _edit() async {
    // Edit and the reach line both open it: a second press before the
    // sheet's barrier is up would stack another (#264).
    if (_sheetOpen) return;
    _sheetOpen = true;
    try {
      await showEditCollectionEntrySheet(
        context,
        bloc: _bloc,
        watchFriendsSeeCollection: widget.watchFriendsSeeCollection,
      );
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _addCopy() async {
    final item = _bloc.state.item;
    if (_adding || item == null) return;
    _adding = true;
    try {
      await showAddCopySheet(
        context,
        repository: widget.repository,
        sender: widget.sender,
        session: widget.session,
        entryId: _bloc.entryId,
        title: item.title,
        medium: item.entry.medium,
        // It would open over a page about to close.
        canOpen: () => !_removalBegun(_bloc.state.action),
      );
    } finally {
      _adding = false;
    }
  }

  Future<void> _remove() async {
    // Read before the dialog opens: the screen can go while it is up, and
    // take its context with it.
    final bloc = _bloc;
    if (bloc.state.item == null) return;
    final choice = await showRemoveFromCollectionDialog<CollectionEntryState>(
      context,
      bloc: bloc,
      subjectOf: (state) => RemovalSubject.game(
        // The bloc keeps its item once it has one.
        title: state.item!.title,
        copies: state.item!.entry.quantity,
        acquired: [
          for (final row in state.copies ?? const <CollectionEntryCopy>[])
            row.copy.acquiredOn,
        ],
      ),
      today: widget.repository.today(),
      latestToday: widget.repository.latestToday,
    );
    if (choice == null || !mounted) return;
    bloc.add(
      CollectionEntryRemoveConfirmed(
        reason: choice.reason,
        // Today, where nobody chose it, is the repository's to say.
        removedOn: choice.removedOnAssumed ? null : choice.removedOn,
      ),
    );
  }

  /// Shows [message] in the banner at the page's foot, and, where Remove has
  /// the focus as it lands, hands it to the banner's Dismiss after the frame
  /// that builds it (#1191).
  ///
  /// Nothing once the session has ended, as with the bar: the page can still
  /// be current then, until the shell's routing away takes it off, and its
  /// banner would be announced as the next session's pages come up.
  void _showRemovalFailure(String message) {
    if (!_session.isLive) return;
    if (_removeFocus.hasFocus) {
      handFocusOnAfterFrame(
        context,
        untouched: _removeFocus,
        to: () => _removalFailure == null ? null : _dismissFocus,
      );
    }
    setState(() {
      _removalFailure = message;
      _removalFailures++;
    });
  }

  /// Puts the banner away. Pressed with the focus on it, its Dismiss hands the
  /// focus back to Remove after the frame that takes the banner away, or to
  /// Edit while a save holds Remove disabled; with the focus elsewhere, as a
  /// touch or a screen reader's tap leaves it, the focus stays where it is.
  void _dismissRemovalFailure() {
    if (_dismissFocus.hasPrimaryFocus) {
      handFocusOnAfterFrame(
        context,
        untouched: _dismissFocus,
        // A new failure can land before the frame, and the banner then
        // stays, with the Dismiss and its focus.
        to: () => _removalFailure != null
            ? null
            : [
                _removeFocus,
                _editFocus,
              ].where(nodeTakesFocus).firstOrNull,
      );
    }
    setState(() => _removalFailure = null);
  }

  void _onAction(BuildContext context, CollectionEntryState state) {
    // Popped or removed, and mounted only for its exit: the user has left,
    // so what settles now is said as it would be once the screen had gone,
    // and nothing else is done (#464). By [dispose] it has settled, so
    // `closeWhenSettled` says nothing more.
    if (ModalRoute.isActiveOf(context) == false) {
      _messenger.say(_outcomeOf(state));
      return;
    }
    switch (state.action) {
      case CollectionEntryAction.idle ||
          CollectionEntryAction.saving ||
          CollectionEntryAction.removing:
        return;
      case CollectionEntryAction.saveFailed when _sheetOpen:
        // The open sheet shows it, and clears it when it next opens.
        return;
      case CollectionEntryAction.removed:
        // Only from the top. A pop takes whichever route is on top, so a
        // covered screen would pop another.
        if (ModalRoute.isCurrentOf(context) ?? true) {
          Navigator.of(context).pop();
          _messenger.say(_outcomeOf(state));
          return;
        }
        _messenger.say(_outcomeOf(state));
        // Covered: it stays, so nothing may stay held. The bloc shows the
        // entry gone once its row is.
        _bloc.add(const CollectionEntryActionCleared());
      case CollectionEntryAction.removeFailed:
        // The screen stays, so it says it itself (#1191). Covered, it is
        // said over the page on top too, as it was before the banner: the
        // user hears of it now, and finds it here when they come back. The
        // banner is a live entry's, so where the entry failed to load as the
        // removal ran, the bar says it alone.
        final ready = state.view == CollectionEntryView.ready;
        if (!ready || !(ModalRoute.isCurrentOf(context) ?? true)) {
          _messenger.say(_outcomeOf(state));
        }
        if (ready) _showRemovalFailure(_outcomeOf(state)!);
        _bloc.add(const CollectionEntryActionCleared());
      case CollectionEntryAction.saved || CollectionEntryAction.saveFailed:
        _messenger.say(_outcomeOf(state));
        // Each outcome is said once. Cleared, the next one is a change the
        // listener sees, even when it equals this one.
        _bloc.add(const CollectionEntryActionCleared());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);

    return BlocProvider<CollectionEntryBloc>.value(
      value: _bloc,
      child: MultiBlocListener(
        listeners: [
          BlocListener<CollectionEntryBloc, CollectionEntryState>(
            listenWhen: (previous, current) =>
                previous.action != current.action,
            listener: _onAction,
          ),
          // A failure answers the entry as it was, so it goes with it: an
          // entry that comes back is no failure's (#1191).
          BlocListener<CollectionEntryBloc, CollectionEntryState>(
            listenWhen: (previous, current) =>
                previous.view != current.view &&
                current.view != CollectionEntryView.ready,
            listener: (_, _) {
              if (_removalFailure != null) {
                setState(() => _removalFailure = null);
              }
            },
          ),
        ],
        child: ShownEntryBuilder(
          buildWhen: (previous, current) =>
              previous.view != current.view ||
              previous.action != current.action,
          builder: (context, state) {
            final action = state.action;
            final ready = state.view == CollectionEntryView.ready;
            final saving = action == CollectionEntryAction.saving;
            final removing = _removalBegun(action);
            final failure = _removalFailure;

            return BgePage(
              // An empty title rather than none, which would drop the app
              // bar and its back button with it. The game's title, the
              // content's heading, names the screen.
              title: const SizedBox.shrink(),
              actions: [
                if (ready)
                  _ActionsBesideBack(
                    // The one whose label grows gives way: Edit's while it
                    // says "Saving…", Remove's otherwise.
                    yielding: saving ? 0 : 1,
                    children: [
                      // Inert while its own save runs, disabled while the
                      // removal does (#1191).
                      _PageAction(
                        buttonKey: CollectionEntryScreen.editKey,
                        focusNode: _editFocus,
                        label: saving
                            ? l10n.editCollectionInProgress
                            : l10n.collectionEntryEdit,
                        inert: saving,
                        onPressed: removing ? null : () => unawaited(_edit()),
                      ),
                      // Inert while its own removal runs, disabled while a
                      // save does.
                      _PageAction(
                        buttonKey: CollectionEntryScreen.removeKey,
                        focusNode: _removeFocus,
                        label: removing
                            ? l10n.collectionEntryRemoving
                            : l10n.collectionEntryRemove,
                        inert: removing,
                        onPressed: saving ? null : () => unawaited(_remove()),
                      ),
                    ],
                  ),
              ],
              // A message is centred; the entry starts at the top.
              centerVertically: !ready,
              // On every build of a live entry, empty while there is nothing
              // to say, so the page keeps one tree (#1191).
              footer: !ready
                  ? null
                  : failure == null
                  ? const SizedBox.shrink()
                  : HistoryOutcomeBanner(
                      key: CollectionEntryScreen.outcomeKey,
                      number: _removalFailures,
                      failed: true,
                      message: failure,
                      dismissKey: CollectionEntryScreen.outcomeDismissKey,
                      dismissLabel: l10n.collectionEntryOutcomeDismiss,
                      dismissFocus: _dismissFocus,
                      onDismiss: _dismissRemovalFailure,
                    ),
              child: CollectionEntryDetail(
                onOpenGame: widget.onOpenGame,
                onOpenCopy: widget.onOpenCopy,
                onAddCopy: (_) => unawaited(_addCopy()),
                corrections: widget.corrections,
                onOpenPastCopy: widget.onOpenPastCopy,
                onOpenRatingHistory: widget.onOpenRatingHistory,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Whether the entry's removal is under way, or has landed with the page about
/// to close.
bool _removalBegun(CollectionEntryAction action) =>
    action == CollectionEntryAction.removing ||
    action == CollectionEntryAction.removed;

/// One collection entry's content, without its page (#46).
///
/// Reads a [CollectionEntryBloc] from context. [CollectionEntryScreen]
/// provides one inside a page; #680's two-pane form provides its own, puts
/// this in its own scroll view, and offers Edit and Remove its own way.
///
/// ## Each view
///
/// Loading is a spinner, named for a screen reader. Gone (the entry went
/// while it was open) is a message, which a screen reader hears as it
/// appears; it names the game that went. Error is the screen's failure,
/// `BgeErrorState`, whose retry watches the entry again. A live entry is its
/// summary, its fields and, last, as there can be many, its copies
/// ([CopiesSection], #1134).
///
/// ## Every field says something
///
/// Rating, plays, last played and comment each have a value for
/// unset ("No rating", "No plays recorded", "Not played yet", "No comment"),
/// so a field left empty reads as empty rather than missing. Favorite and
/// would-play-again are said only when true, as the list's row shows the
/// favorite's heart only then. Plays and the last played date are shown, not
/// edited: the edit sheet doesn't send them (#258).
///
/// A line whose text alone doesn't say what it is (the platform, physical or
/// digital, and the comment) is read with what it is: "Platform: Board game",
/// "Your comment: …". The rating is read in words, as the list reads it.
///
/// Nothing is cut short. Every field wraps, at 320dp with 2x text too.
///
/// ## What opens a page
///
/// The game's title opens the game's page, where there is one to open, and is
/// a plain heading where there isn't (#1207).
///
/// The title, "Rating history", a copy's row, a past copy's and "Add a copy"
/// do nothing while a removal is under way, so nothing opens over the screen
/// the removal is about to close. The title, "Rating history" and "Add a copy"
/// are disabled meanwhile, as Edit is, and a `BgeFocusPark` keeps the focus
/// each had in its place (#1191). The title and "Rating history" open one page
/// a frame, and none while another route covers the screen, as a copy's row
/// does (#1189).
///
/// ## Rating history (#1134)
///
/// With [onOpenRatingHistory], "Rating history" sits under the rating. A game
/// the server doesn't have yet has no history there: the button stays,
/// disabled, and says why under it and as its hint (#1191).
///
/// ## Past copies (#1134)
///
/// With [corrections], the last section, under the copies, is "Past copies"
/// ([PastCopiesSection]). The gone view shows it too, once the server's read
/// has the entry removed. A past copy opened from there and brought back on
/// its page revives the entry, and the live view takes the gone view's place
/// while that page covers it: back on top, the focus goes to the copy's own
/// row, else to "Add a copy". [CollectionEntryScreen] keeps which copy that
/// was, as the detail is built anew with the view.
class CollectionEntryDetail extends StatelessWidget {
  const CollectionEntryDetail({
    this.onOpenGame,
    this.onOpenCopy,
    this.onAddCopy,
    this.corrections,
    this.onOpenPastCopy,
    this.onOpenRatingHistory,
    super.key,
  });

  /// Opens the game's own page, or null where there is none to open. Called
  /// with this context and the entry's game id. The game's title is the link
  /// to it only when this is set (#1207).
  final void Function(BuildContext context, String gameId)? onOpenGame;

  /// See [CopiesSection.onOpenCopy].
  final void Function(BuildContext context, String copyId)? onOpenCopy;

  /// See [CopiesSection.onAddCopy].
  final void Function(BuildContext context)? onAddCopy;

  /// The entry's past copies on the server, or null where there are none to
  /// read, and the section isn't shown.
  final CopyCorrections? corrections;

  /// See [PastCopiesSection.onOpen].
  final void Function(BuildContext context, PastCopy copy)? onOpenPastCopy;

  /// Opens the history of the entry's rating, called with this context and
  /// the entry's id as it is now. Null where there is none to open, and no
  /// "Rating history" is offered.
  final void Function(BuildContext context, String entryId)?
  onOpenRatingHistory;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final corrections = this.corrections;
    final onOpenPastCopy = this.onOpenPastCopy;
    // Null where the detail sits in a page of another's.
    final screen = context
        .findAncestorStateOfType<_CollectionEntryScreenState>();

    return ShownEntryBuilder(
      buildWhen: (previous, current) =>
          previous.view != current.view ||
          previous.item != current.item ||
          previous.copies != current.copies,
      builder: (context, state) => switch (state.view) {
        CollectionEntryView.loading => Center(
          child: BgeLoadingState(
            key: CollectionEntryScreen.loadingKey,
            label: l10n.collectionEntryLoading,
          ),
        ),
        CollectionEntryView.gone => _Gone(
          title: state.item?.title,
          past: corrections == null
              ? null
              : PastCopiesSection(
                  corrections: corrections,
                  entryId: context.read<CollectionEntryBloc>().entryId,
                  item: state.item,
                  localOnly: state.item?.entry.isLocalOnly ?? false,
                  removedEntry: true,
                  onOpen: onOpenPastCopy == null
                      ? null
                      : (context, copy) {
                          screen?._openedFromGone = copy.copy.id;
                          onOpenPastCopy(context, copy);
                        },
                ),
        ),
        CollectionEntryView.error => BgeErrorState(
          key: CollectionEntryScreen.errorKey,
          retryKey: CollectionEntryScreen.retryKey,
          icon: Icons.error_outline,
          title: l10n.collectionEntryError,
          body: l10n.collectionEntryErrorBody,
          retryLabel: l10n.collectionEntryRetry,
          onRetry: () => context.read<CollectionEntryBloc>().add(
            const CollectionEntryRetried(),
          ),
        ),
        // A ready view always has its row.
        CollectionEntryView.ready => _Entry(
          item: state.item!,
          copies: state.copies,
          onOpenGame: onOpenGame,
          onOpenCopy: onOpenCopy,
          onAddCopy: onAddCopy,
          corrections: corrections,
          onOpenPastCopy: onOpenPastCopy,
          onOpenRatingHistory: onOpenRatingHistory,
          onEdit: screen == null ? null : () => unawaited(screen._edit()),
          takeRevived: screen?._takeOpenedFromGone,
        ),
      },
    );
  }
}

/// The entry went while it was open. Names the game, when it was ever read,
/// above why, and lists its past copies under that, where it can.
class _Gone extends StatelessWidget {
  const _Gone({this.title, this.past});

  final String? title;

  /// "Past copies", which shows once the server's read has the entry removed.
  final Widget? past;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);
    final title = this.title;

    return Column(
      key: CollectionEntryScreen.goneKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null) ...[
          BgeHeading(
            title,
            headingLevel: 1,
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const BgeGap.md(),
        ],
        // Heard as it appears. Nothing says where it was removed: the app
        // can't tell, and it may have been here (#1221).
        BgeEmptyState(title: l10n.collectionEntryGoneTitle),
        ?past,
      ],
    );
  }
}

/// A live entry: the game's thumbnail, its title, which is the way to its
/// page, its subtitle and platform, the entry's fields, and its copies.
///
/// It holds the way from "Past copies" into the copies' focus, so a past copy
/// brought back hands its row's focus to the copy's own row (#1134). So does
/// one brought back from the gone view, which this took the place of while
/// the copy's page covered the screen ([takeRevived]).
class _Entry extends StatefulWidget {
  const _Entry({
    required this.item,
    required this.copies,
    this.onOpenGame,
    this.onOpenCopy,
    this.onAddCopy,
    this.corrections,
    this.onOpenPastCopy,
    this.onOpenRatingHistory,
    this.onEdit,
    this.takeRevived,
  });

  /// Twice the list row's, so the detail shows more of the cover than the
  /// row it was opened from.
  static const double _thumbnailExtent = BgeThumbnail.listExtent * 2;

  final GameCollectionListItem item;
  final List<CollectionEntryCopy>? copies;
  final void Function(BuildContext context, String gameId)? onOpenGame;
  final void Function(BuildContext context, String copyId)? onOpenCopy;
  final void Function(BuildContext context)? onAddCopy;
  final CopyCorrections? corrections;
  final void Function(BuildContext context, PastCopy copy)? onOpenPastCopy;
  final void Function(BuildContext context, String entryId)?
  onOpenRatingHistory;

  /// Opens the edit sheet from the line that says who can see the entry
  /// (#264), or null where the page that hosts the detail has no such sheet to
  /// open, and the line is only text.
  final VoidCallback? onEdit;

  /// Takes the past copy the gone view opened, if any, once.
  final String? Function()? takeRevived;

  /// [builder] with whether a removal is under way. A page opened over the
  /// screen then would keep it from closing when the removal lands.
  static Widget _heldByRemoval(
    Widget Function(BuildContext context, {required bool held}) builder,
  ) => BlocSelector<CollectionEntryBloc, CollectionEntryState, bool>(
    selector: (state) => _removalBegun(state.action),
    builder: (context, held) => builder(context, held: held),
  );

  /// [builder] with what holds a control that edits the entry, as it holds
  /// the app bar's Edit: a save, the edit's own, or a removal, which isn't
  /// (STYLE_GUIDE §5).
  static Widget _heldAsEdit(
    Widget Function(
      BuildContext context, {
      required bool saving,
      required bool removing,
    })
    builder,
  ) =>
      BlocSelector<
        CollectionEntryBloc,
        CollectionEntryState,
        ({bool saving, bool removing})
      >(
        selector: (state) => (
          saving: state.action == CollectionEntryAction.saving,
          removing: _removalBegun(state.action),
        ),
        builder: (context, held) =>
            builder(context, saving: held.saving, removing: held.removing),
      );

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  final CopiesSectionFocus _copiesFocus = CopiesSectionFocus();

  bool _started = false;

  /// The past copy the gone view opened, where this took the gone view's
  /// place while that copy's page covered the screen: the copy came back
  /// there, and its row takes the focus once the screen is the top one again.
  String? _revived;

  /// Whether the title or "Rating history" opened a page this frame.
  /// The page is there a frame later, to a router's push, so a second press
  /// in the frame would push it twice (#1189).
  bool _opening = false;

  /// Runs [open] unless a page was opened this frame or one covers the
  /// screen.
  void _openOnce(VoidCallback open) {
    if (_opening || anyRouteOver(context)) return;
    _opening = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _opening = false)
      ..ensureVisualUpdate();
    open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (!_started) {
      _started = true;
      if (!current) _revived = widget.takeRevived?.call();
    }
    final revived = _revived;
    if (!current || revived == null) return;
    _revived = null;
    // The gone view's row that had the focus went while the page was covered,
    // so what the page holds now is no choice of the user's.
    handFocusOnAfterFrame(
      context,
      untouched: FocusScope.of(context, createDependency: false).focusedChild,
      // Held where a removal confirmed as the entry went is still under way.
      to: () => BgeFocusPark.orParked(_copiesFocus.rowOrAdd(revived)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final _Entry(
      :item,
      :copies,
      :onOpenGame,
      :onOpenCopy,
      :onAddCopy,
      :corrections,
      :onOpenPastCopy,
      :onOpenRatingHistory,
      :onEdit,
    ) = widget;
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final entry = item.entry;
    final subtitle = item.subtitle;
    final rating = entry.rating;
    final plays = entry.playCount ?? 0;
    final lastPlayed = entry.lastPlayed;
    // A blank one is no comment.
    final comment = switch (entry.comment) {
      final text? when text.trim().isNotEmpty => text,
      _ => null,
    };
    final medium = mediumLabel(l10n, entry.medium);
    final open = onOpenGame;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Above the title rather than beside it, so a long title has the
        // whole width to wrap in at large text.
        BgeThumbnail(
          url: item.thumbnail,
          extent: _Entry._thumbnailExtent,
          placeholderIcon: Icons.casino_outlined,
          whole: true,
        ),
        const BgeGap.md(),
        // The screen's name: the app bar has no title, so this is the page's
        // level 1 (#1101).
        if (open == null)
          BgeHeading(
            item.title,
            headingLevel: 1,
            style: theme.textTheme.headlineSmall,
          )
        else
          _Entry._heldByRemoval(
            (context, {required held}) => BgeTitleLink(
              title: item.title,
              style: theme.textTheme.headlineSmall,
              linkKey: CollectionEntryScreen.titleLinkKey,
              semanticsHint: l10n.collectionEntryTitleLinkHint,
              onOpen: held
                  ? null
                  : () => _openOnce(() => open(context, item.gameId)),
            ),
          ),
        if (subtitle != null && subtitle.isNotEmpty)
          Text(subtitle, style: theme.textTheme.titleMedium),
        const BgeGap.xs(),
        Text(
          item.platformName,
          semanticsLabel: l10n.collectionEntryPlatformSpoken(item.platformName),
          style: muted,
        ),
        const BgeGap.lg(),
        _Field(
          icon: switch (entry.medium) {
            GameMedium.physical => Icons.inventory_2_outlined,
            GameMedium.digital => Icons.cloud_outlined,
          },
          text: medium,
          spoken: l10n.collectionEntryMediumSpoken(medium),
        ),
        if (rating != null)
          _Field(
            icon: Icons.star,
            text: l10n.collectionListRating(rating),
            // "7/10" read aloud is "seven slash ten".
            spoken: l10n.collectionListRatingSpoken(rating),
          )
        else
          _Field(
            icon: Icons.star_outline,
            text: l10n.addToCollectionRatingNone,
            style: muted,
          ),
        if (onOpenRatingHistory case final openRatings?) ...[
          const BgeGap.xs(),
          _Entry._heldByRemoval(
            (context, {required held}) => _PageAction(
              buttonKey: CollectionEntryScreen.ratingHistoryKey,
              label: l10n.collectionEntryRatingHistory,
              outlined: true,
              hint: entry.isLocalOnly ? l10n.ratingHistoryNotSynced : null,
              // A game not on the server has no history there yet.
              onPressed: held || entry.isLocalOnly
                  ? null
                  : () => _openOnce(
                      () => openRatings(
                        context,
                        context.read<CollectionEntryBloc>().entryId,
                      ),
                    ),
            ),
          ),
          if (entry.isLocalOnly)
            // The button says it, as its hint.
            ExcludeSemantics(
              child: Text(
                l10n.ratingHistoryNotSynced,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          const BgeGap.xs(),
        ],
        if (entry.hasFavorited)
          _Field(icon: Icons.favorite, text: l10n.collectionListFavorite),
        if (entry.playAgain ?? false)
          _Field(icon: Icons.replay, text: l10n.collectionEntryPlayAgain),
        _Field(
          icon: Icons.casino_outlined,
          text: l10n.collectionEntryPlays(plays),
          style: plays == 0 ? muted : null,
        ),
        _Field(
          icon: Icons.event_outlined,
          // The server stamps it in UTC; the user played it on their own
          // day.
          text: lastPlayed == null
              ? l10n.collectionEntryLastPlayedNever
              : l10n.collectionListLastPlayed(lastPlayed.toLocal()),
          style: lastPlayed == null ? muted : null,
        ),
        _Field(
          icon: Icons.notes,
          text: comment ?? l10n.collectionEntryNoComment,
          spoken: comment == null
              ? null
              : l10n.collectionEntryCommentSpoken(comment),
          style: comment == null ? muted : null,
        ),
        // Last of the fields, as it is the one that is a control: it opens
        // the edit sheet, which the app bar's Edit does too (#264).
        _Entry._heldAsEdit(
          (context, {required saving, required removing}) => _ReachLine(
            reach: entry.reach,
            saving: saving,
            removing: removing,
            onOpen: onEdit,
          ),
        ),
        const BgeGap.lg(),
        // Last: the rows can be many, and what followed them would read as
        // part of the last one.
        _Entry._heldByRemoval(
          (context, {required held}) => CopiesSection(
            entry: entry,
            copies: copies,
            held: held,
            onOpenCopy: onOpenCopy,
            onAddCopy: onAddCopy,
            focus: _copiesFocus,
          ),
        ),
        if (corrections case final corrections?) ...[
          const BgeGap.lg(),
          _Entry._heldByRemoval(
            (context, {required held}) => PastCopiesSection(
              corrections: corrections,
              entryId: context.read<CollectionEntryBloc>().entryId,
              item: item,
              localOnly: entry.isLocalOnly,
              held: held,
              ownedHere: {
                for (final row in copies ?? const <CollectionEntryCopy>[])
                  if (!row.kept) row.copy.id,
              },
              onOpen: onOpenPastCopy,
              focusOwned: _copiesFocus.rowOrAdd,
            ),
          ),
        ],
      ],
    );
  }
}

/// One of the entry's fields: a decorative icon beside text that wraps.
class _Field extends StatelessWidget {
  const _Field({
    required this.icon,
    required this.text,
    this.spoken,
    this.style,
    super.key,
  });

  final IconData icon;
  final String text;

  /// What a screen reader says in place of [text], when they differ.
  final String? spoken;

  /// The text's style, when not the body's.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: BgeTokens.of(context).spaceXs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Unlabelled, so silent: the text says what the field is.
          Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          const BgeGap.sm(axis: Axis.horizontal),
          Expanded(
            child: Text(
              text,
              semanticsLabel: spoken,
              style: style ?? theme.textTheme.bodyLarge,
            ),
          ),
        ],
      ),
    );
  }
}

/// The line that says who can see the entry (#264): "Who can see it:
/// Friends". With [onOpen] it is a button that opens the edit sheet, where
/// the reach is changed; without, it is only text.
///
/// The line is one node, a button named by the whole line with a hint that
/// says what it does. Its icons and text are decorative: the edit mark at the
/// end is what shows that the line can be pressed (#1354).
///
/// It is held as the app bar's Edit is (STYLE_GUIDE §5), and drawn as a
/// disabled row is either way:
///
/// - While [saving], the edit it opened the sheet for is on its way. It does
///   nothing and reads as disabled, but keeps the focus it has, and takes it
///   back from the sheet.
/// - While [removing], the removal holds it, so it is disabled. A
///   `BgeFocusPark` keeps its place.
class _ReachLine extends StatelessWidget {
  const _ReachLine({
    required this.reach,
    required this.saving,
    required this.removing,
    required this.onOpen,
  });

  final Reach reach;
  final bool saving;
  final bool removing;
  final VoidCallback? onOpen;

  static void _ignore() {}

  @override
  Widget build(BuildContext context) {
    final l10n = GameCollectionLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final text = l10n.collectionEntryReach(
      collectionReachCopy(l10n, reach)?.label ??
          l10n.collectionEntryReachUnknown,
    );
    final open = onOpen;
    if (open == null) {
      return _Field(
        key: CollectionEntryScreen.reachKey,
        icon: Icons.visibility_outlined,
        text: text,
      );
    }
    final held = saving || removing;
    final disabledColor = theme.disabledColor;
    final clear = disabledColor.withValues(alpha: 0);
    final iconColor = held ? disabledColor : theme.colorScheme.onSurfaceVariant;

    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: !held,
        label: text,
        hint: l10n.collectionEntryReachHint,
        child: BgeFocusPark(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            includeSemantics: false,
            // A key held as the save ends would open the sheet again.
            onKeyEvent: BgeInertButton.takeActivationRepeat,
            child: BgeRowFocusRing(
              key: CollectionEntryScreen.reachKey,
              focusOnTap: true,
              builder: (context, row) => InkWell(
                focusNode: row.focusNode,
                onFocusChange: row.onFocusChange,
                focusColor: row.focusColor,
                borderRadius: BgeOutlinedRow.borderRadiusOf(context),
                onTap: row.onTap(
                  removing
                      ? null
                      : saving
                      ? _ignore
                      : open,
                ),
                // Inert, it has a tap that does nothing, which is not offered.
                excludeFromSemantics: held,
                // And no answer to a press or a hover. The focus ring and tint
                // stay, since they are how a keyboard user sees where they are.
                hoverColor: held ? clear : null,
                splashColor: held ? clear : null,
                mouseCursor: held ? SystemMouseCursors.basic : null,
                enableFeedback: !held,
                child: ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: tokens.minTapTarget),
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: tokens.spaceXs),
                      child: Row(
                        children: [
                          Icon(Icons.visibility_outlined, color: iconColor),
                          const BgeGap.sm(axis: Axis.horizontal),
                          Expanded(
                            child: Text(
                              text,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: held ? disabledColor : null,
                              ),
                            ),
                          ),
                          const BgeGap.sm(axis: Axis.horizontal),
                          Icon(Icons.edit_outlined, color: iconColor),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A button of the page's that a save or a removal can make unavailable, as
/// STYLE_GUIDE §5 has it (#1191). One [BgeInertButton] in every state, so it
/// keeps its element, its focus node and its semantics node:
///
/// - While [inert], the write its own press started runs: it does nothing,
///   [label] says what it is doing, and it keeps the focus it has. A live
///   region beside it says [label] as that starts, since the button's own
///   node is none (#854). A button no press of its own makes inert, [inert]
///   null, has no such region, nor the stack that would hold it.
/// - While [onPressed] is null, something else makes it unavailable: it is
///   disabled, drawn as a disabled button is, and the `BgeFocusPark` round it
///   keeps the focus it had in its place until it is available again (#741).
///
/// [hint] is said in every state, where there is one.
class _PageAction extends StatelessWidget {
  const _PageAction({
    required this.buttonKey,
    required this.label,
    required this.onPressed,
    this.inert,
    this.outlined = false,
    this.focusNode,
    this.hint,
  });

  /// The key on the button itself.
  final Key buttonKey;

  final String label;

  /// Null while disabled.
  final VoidCallback? onPressed;

  /// Whether its own press's write runs, or null where its press starts none,
  /// as where it opens a page.
  final bool? inert;

  /// An outlined button in the content, whose label wraps, rather than a
  /// text one in the app bar, whose label is one line.
  final bool outlined;

  /// The button's focus node, where the page moves focus to it, or null.
  final FocusNode? focusNode;

  final String? hint;

  @override
  Widget build(BuildContext context) {
    final label = this.label;
    final inert = this.inert ?? false;
    // The content's outlined button wraps, as the content does. The app bar's
    // are one line, ellipsized where the bar runs out of room; the node reads
    // the whole label.
    final text = outlined
        ? Text(label)
        : Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
          );

    final button = MergeSemantics(
      child: Semantics(
        // Disabled, the merged node says so itself, for the text-contrast
        // check (#1123). The hint is its own too.
        enabled: onPressed == null ? false : null,
        hint: hint,
        child: BgeFocusPark(
          child: BgeInertButton(
            inert: inert,
            label: label,
            focusNode: focusNode,
            onPressed: onPressed,
            builder: (context, focusNode, onPressed) {
              final style = inert
                  ? BgeInertButton.heldStyle(
                      context,
                      muted: false,
                      outlined: outlined,
                    )
                  : null;
              return outlined
                  ? OutlinedButton(
                      key: buttonKey,
                      focusNode: focusNode,
                      style: style,
                      onPressed: onPressed,
                      child: text,
                    )
                  : TextButton(
                      key: buttonKey,
                      focusNode: focusNode,
                      style: style,
                      onPressed: onPressed,
                      child: text,
                    );
            },
          ),
        ),
      ),
    );
    if (this.inert == null) return button;

    return Stack(
      children: [
        button,
        // There only while inert, so each start is a node new to a screen
        // reader, and read. Positioned, so it takes no room.
        Positioned(
          left: 0,
          top: 0,
          child: LiveErrorRegion(message: inert ? label : null),
        ),
      ],
    );
  }
}

/// The app bar's actions, kept to the room beside its back button.
///
/// The bar lays its actions out across its whole width, so a row of them
/// wider than the room beside the back button runs under it, and one wider
/// than the bar overflows. At 320dp and 2x text, "Removing…" beside Edit
/// can be. So the row is held to that room, and the child at [yielding]
/// gives way: its label is ellipsized rather than the row overflowing, as
/// `BgeSubmitButton`'s progress label is. Its node keeps the whole label.
/// The others keep their own width. Every child stays in place whichever
/// gives way, so none loses its state or its focus.
class _ActionsBesideBack extends StatelessWidget {
  const _ActionsBesideBack({required this.yielding, required this.children});

  /// The index of the child that gives way.
  final int yielding;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // The bar's leading slot is a toolbar's height wide (`AppBar`'s default
    // `leadingWidth`), inside the horizontal safe area.
    final room =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal -
        kToolbarHeight;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: room),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, child) in children.indexed)
            // A flex of 0 lays the child out at its own width.
            Flexible(flex: index == yielding ? 1 : 0, child: child),
        ],
      ),
    );
  }
}
