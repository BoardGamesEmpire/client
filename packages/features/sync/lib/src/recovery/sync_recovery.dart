import 'dart:async';

import 'package:characters/characters.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

import 'package:sync_queue/src/recovery/stuck_sync_op.dart';
import 'package:sync_queue/src/recovery/stuck_sync_reason.dart';

/// Lists the session's stuck ops, and retries or discards one by hand
/// (#190).
///
/// A stuck op is one the server refused or that ran out of retries. Nothing
/// sends it on its own. A later op that lands completes the stuck ones it
/// makes moot: a collection sharing change, those of its household, an
/// exclusion or a restore, those of its game (#493), and a home layout change,
/// any other (#1371). Any other stuck op leaves the queue only through here.
///
/// - **Retry** puts the op back as new and sends it through the session's
///   drain, on every platform. The drain holds a collection op behind an
///   earlier op for its entry, and sends what an add's acknowledgement
///   releases, which a send of the one op could not.
/// - **Discard** deletes the op and undoes what it did locally, through the
///   repository that owns its rows, then starts a refresh of that cache. A
///   collection row that recorded the server's copy is back to it, with any
///   ops left replayed over it, before the refresh starts (#548). A
///   collection sharing change refreshes the households, whose member rows
///   hold collection sharing, and an exclusion or a restore refreshes that
///   household's excluded games (#493): a reason a discard took back is shown
///   until the server's comes. A home layout change puts back the layout the
///   server last gave, and reads it again (#1371).
///
/// Built per screen from the session's container, so it never outlives the
/// repositories it reads.
class SyncRecovery {
  /// `drain` runs a pass that reads the queue after the call. The refreshes
  /// each run a hydrate of their cache, `refreshExcludedGames` of one
  /// household's. Each is optional because a composition may not have it,
  /// and then that step is skipped. So are `sharing` (#493) and
  /// `homeLayouts` (#1371), without which the ops each discards can't be
  /// ([discard]).
  SyncRecovery({
    required this._queue,
    required this._collection,
    required this._households,
    required this._events,
    required this._drain,
    this._sharing,
    this._homeLayouts,
    this._refreshCollection,
    this._refreshHouseholds,
    this._refreshEvents,
    this._refreshExcludedGames,
    this._refreshHomeLayout,
    BgeLogger? logger,
  }) : _log = logger ?? BgeLogger('bge.sync.recovery');

  final SyncQueueRepository _queue;
  final GameCollectionRepository _collection;
  final HouseholdRepository _households;
  final EventRepository _events;
  final Future<void> Function() _drain;
  final Future<void> Function()? _refreshCollection;
  final Future<void> Function()? _refreshHouseholds;
  final Future<void> Function()? _refreshEvents;
  final CollectionSharingRepository? _sharing;
  final Future<void> Function(String householdId)? _refreshExcludedGames;
  final HomeLayoutRepository? _homeLayouts;
  final Future<void> Function()? _refreshHomeLayout;
  final BgeLogger _log;

  /// Every stuck op, in queue order, on subscribe and whenever the stuck set
  /// changes. Closes when the session's queue does.
  ///
  /// The queue emits on every write to it, a drain's claims and completions
  /// included, mostly with the same stuck set; only a changed one is
  /// described again, its titles read together.
  Stream<List<StuckSyncOp>> watch() => _queue
      .watchStuckEntries()
      .distinct(_sameEntries)
      .asyncMap((entries) => Future.wait(entries.map(_describe)));

  static bool _sameEntries(List<SyncQueueEntry> a, List<SyncQueueEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Puts [entryId] back in the queue and sends it, returning once the send
  /// is over. Returns false when the op is stuck again by then: the server
  /// refused it again, and it is parked once more.
  ///
  /// Sends nothing for an op that isn't stuck, such as one another tab
  /// already retried.
  Future<bool> retry(String entryId) async {
    if (!await _queue.retry(entryId)) return true;
    await _drain();
    final after = await _queue.getEntry(entryId);
    return !(after?.isStuck ?? false);
  }

  /// Deletes [entryId] and undoes what it did locally, then starts a
  /// refresh of the cache it touched, without waiting for it. A collection
  /// add or removal can take the later ops for its entry with it, and a copy
  /// add takes a removal of its copy
  /// ([GameCollectionRepository.discardQueuedOp]).
  ///
  /// Does nothing for an op that isn't stuck: one still being worked on is
  /// not the user's to drop from here. The repositories check that in the
  /// statement that deletes it, so a retry from another tab can't slip in
  /// between. Throws, changing nothing, when the undo would delete a later
  /// op for the same entry that is being sent, and for a collection sharing
  /// op or a home layout change without the repository that discards it.
  Future<void> discard(String entryId) async {
    final entry = await _queue.getEntry(entryId);
    if (entry == null) return;
    final SyncOperation op;
    try {
      op = entry.operation;
    } on Object {
      // A household or event create a newer build queued still names its
      // local household or event, and that repository deletes the two
      // together. A home layout change still holds the device's layout back
      // from the server's until its own repository discards it.
      if (CreateHouseholdOperation.localIdOf(entry.payload) != null) {
        if (await _households.discardQueuedOp(entryId)) {
          _refresh(_refreshHouseholds, 'households');
        }
      } else if (CreateEventOperation.localIdOf(entry.payload) != null) {
        if (await _events.discardQueuedOp(entryId)) {
          _refresh(_refreshEvents, 'events');
        }
      } else if (SaveHomeLayoutOperation.isPayload(entry.payload)) {
        await _discardHomeLayout(entryId);
      } else {
        await _queue.discardStuck(entryId);
      }
      return;
    }
    switch (op) {
      case CreateHouseholdOperation():
        if (await _households.discardQueuedOp(entryId)) {
          _refresh(_refreshHouseholds, 'households');
        }
      case CreateEventOperation():
        if (await _events.discardQueuedOp(entryId)) {
          _refresh(_refreshEvents, 'events');
        }
      case AddToCollectionOperation() ||
          UpdateCollectionOperation() ||
          RemoveFromCollectionOperation() ||
          AddCopyOperation() ||
          RemoveCopyOperation():
        if (await _collection.discardQueuedOp(entryId)) {
          _refresh(_refreshCollection, 'collection');
        }
      case SetCollectionSharingOperation():
        if (await _discardSharing(entryId, op)) {
          _refresh(_refreshHouseholds, 'households');
        }
      case ExcludeGameOperation(:final householdId) ||
          RestoreExcludedGameOperation(:final householdId):
        if (await _discardSharing(entryId, op)) {
          final refresh = _refreshExcludedGames;
          _refresh(
            refresh == null ? null : () => refresh(householdId),
            'excluded games',
          );
        }
      case SaveHomeLayoutOperation():
        await _discardHomeLayout(entryId);
    }
  }

  /// Discards [entryId], a home layout change, and starts a read of the
  /// server's layout if it did (#1371).
  Future<void> _discardHomeLayout(String entryId) async {
    final homeLayouts = _homeLayouts;
    if (homeLayouts == null) {
      throw StateError('No home layout repository to discard a change through');
    }
    if (await homeLayouts.discardQueuedOp(entryId)) {
      _refresh(_refreshHomeLayout, 'home layout');
    }
  }

  /// Discards [entryId], which holds [op], through the collection sharing
  /// repository (#493), and returns whether it did.
  Future<bool> _discardSharing(String entryId, SyncOperation op) {
    final sharing = _sharing;
    if (sharing == null) {
      throw StateError(
        'No collection sharing repository to discard a ${op.runtimeType} '
        'through',
      );
    }
    return sharing.discardQueuedOp(entryId);
  }

  void _refresh(Future<void> Function()? refresh, String cache) {
    if (refresh == null) return;
    unawaited(
      refresh().catchError((Object error, StackTrace stackTrace) {
        // Refreshers report through their own status; this is a backstop.
        _log.warn(
          'Refresh after a discard failed',
          error: error,
          stackTrace: stackTrace,
          context: {'cache': cache},
        );
      }),
    );
  }

  Future<StuckSyncOp> _describe(SyncQueueEntry entry) async {
    final SyncOperation op;
    try {
      op = entry.operation;
    } on Object {
      return StuckSyncOp(entryId: entry.id, kind: StuckSyncOpKind.unreadable);
    }
    final reason = _reasonOf(entry.refusal, op);
    return switch (op) {
      CreateHouseholdOperation(:final name) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.createHousehold,
        subject: name,
        reason: reason,
      ),
      CreateEventOperation(:final draft) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.createEvent,
        subject: draft.title,
        reason: reason,
      ),
      AddToCollectionOperation(:final localId) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.addToCollection,
        subject: await _titleOf(localId),
        reason: reason,
      ),
      UpdateCollectionOperation(:final collectionId) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.updateCollection,
        subject: await _titleOf(collectionId),
        reason: reason,
      ),
      RemoveFromCollectionOperation(:final collectionId) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.removeFromCollection,
        subject: await _titleOf(collectionId),
        reason: reason,
      ),
      AddCopyOperation(:final collectionId, :final draft) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.addCopy,
        subject: await _titleOf(collectionId),
        detail: _detailOf(draft),
        reason: reason,
      ),
      RemoveCopyOperation(:final collectionId) => StuckSyncOp(
        entryId: entry.id,
        kind: StuckSyncOpKind.removeCopy,
        subject: await _titleOf(collectionId),
        reason: reason,
      ),
      SetCollectionSharingOperation(
        :final householdId,
        :final collectionSharing,
      ) =>
        StuckSyncOp(
          entryId: entry.id,
          kind: StuckSyncOpKind.setCollectionSharing,
          household: await _householdNameOf(householdId),
          collectionSharing: collectionSharing,
          reason: reason,
        ),
      // The reason is the member's own note, and goes nowhere from here.
      ExcludeGameOperation(
        :final householdId,
        :final collectionEntryId,
        :final sendsReason,
      ) =>
        StuckSyncOp(
          entryId: entry.id,
          kind: StuckSyncOpKind.excludeGame,
          subject: await _titleOf(collectionEntryId),
          household: await _householdNameOf(householdId),
          changesReason: sendsReason,
          reason: reason,
        ),
      RestoreExcludedGameOperation(
        :final householdId,
        :final collectionEntryId,
      ) =>
        StuckSyncOp(
          entryId: entry.id,
          kind: StuckSyncOpKind.restoreExcludedGame,
          subject: await _titleOf(collectionEntryId),
          household: await _householdNameOf(householdId),
          reason: reason,
        ),
      SaveHomeLayoutOperation(:final layout) => StuckSyncOp(
        entryId: entry.id,
        kind: layout == null
            ? StuckSyncOpKind.useDefaultHomeLayout
            : StuckSyncOpKind.saveHomeLayout,
        reason: reason,
      ),
    };
  }

  /// What [refusal] of [op] comes to: the first of a limit, a named invitee,
  /// an event create's 403 or 404 and any other refusal. Null with none on
  /// record.
  static StuckSyncReason? _reasonOf(SyncRefusal? refusal, SyncOperation op) {
    if (refusal == null) return null;
    if (refusal.quota case final quota?) return StuckByLimit(quota);
    final draft = op is CreateEventOperation ? op.draft : null;
    if (refusal.inviteeId case final id?) {
      return StuckByInvitee(draft?.inviteeNames[id]);
    }
    if (draft != null && (refusal.status == 403 || refusal.status == 404)) {
      return StuckEventRefused(
        invited: draft.inviteUserIds.isNotEmpty,
        inHousehold: draft.householdId != null,
      );
    }
    return const StuckRefused();
  }

  /// The household's name, or null if it can't be read: the op is still
  /// listed, just without it.
  Future<String?> _householdNameOf(String householdId) async {
    try {
      return (await _households.getHousehold(householdId))?.name;
    } on Object catch (error, stackTrace) {
      _log.warn(
        'Could not read the household name for a stuck op',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// As much of a note as is shown: what where a copy came from can be.
  static const int _detailLength = 200;

  /// Where the copy came from, else the first line of its note that says
  /// something, else null. Drafts that differ only by date, price or condition
  /// read alike.
  static String? _detailOf(CopyDraft draft) {
    final from = CopyDraft.trimmedOrNone(draft.acquiredFrom);
    if (from != null) return from;
    final line = (draft.note ?? '')
        .split('\n')
        .map(CopyDraft.trimmedOrNone)
        .nonNulls
        .firstOrNull;
    if (line == null) return null;
    // By grapheme cluster, so no character as the user sees it (a joined
    // emoji, a flag, an accented letter) is cut in two.
    final shown = line.characters;
    return shown.length <= _detailLength
        ? line
        : '${shown.take(_detailLength)}…';
  }

  /// The title, or null if it can't be read: the op is still listed, just
  /// without a name.
  Future<String?> _titleOf(String collectionId) async {
    try {
      return await _collection.titleOf(collectionId);
    } on Object catch (error, stackTrace) {
      _log.warn(
        'Could not read the title for a stuck op',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }
}
