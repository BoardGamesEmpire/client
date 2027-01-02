import 'package:models/domain.dart';

/// A home layout change a [HomeLayoutRepository] queued, and the id of its
/// queue entry.
typedef QueuedHomeLayout = ({
  String entryId,
  SaveHomeLayoutOperation operation,
});

/// The signed-in user's home layout on this device, and what the server was
/// last known to hold of it (#1369, #1371).
///
/// Per user: a shared device's users each keep their own, and a user who never
/// customized has none, so Home follows the server's default.
///
/// ## Written here first, then queued
///
/// [save] changes the device copy and queues the change in one transaction, so
/// it works offline and shows at once. A change holds the whole layout, so the
/// newest is the only one worth sending: each save takes the place of every
/// older one not on its way to the server, and of one that is as soon as it
/// fails ([settleOvertaken]).
///
/// ## Which layout stands
///
/// The device copy does while it holds a change not sent yet. Otherwise the
/// server's does, and replaces it: from a read ([recordRead]), or from the
/// refusal of a change that another device's came before ([settleChanged]),
/// which the user loses. Each time, [HomeLayouts.adoption] goes up.
///
/// ## The version to send
///
/// The server takes a change only from a device that names the version it
/// holds. [beginSend] gives the one it last gave this device. When an answer is
/// lost, the server may hold a layout this device sent and not know that this
/// device knows, so each layout sent is remembered until a later answer, and
/// [settleChanged] tells one of those from another device's.
///
/// Every read and write is of the signed-in user's rows only.
abstract class HomeLayoutRepository {
  /// What this device knows, then again each time it changes. A run of quick
  /// changes may arrive as the last one only.
  Stream<HomeLayouts> watch();

  /// Makes [layout] the user's, here and, once sent, on the server. Null, or a
  /// layout with no entries, goes back to the default.
  ///
  /// [adoption] is the [HomeLayouts.adoption] of what the change was made to.
  /// Returns null, with nothing written, when a layout from elsewhere has
  /// taken its place since: the change was made to sections no longer there.
  ///
  /// Fails with [ArgumentError], naming the entry, for a layout
  /// `encodeHomeLayout` refuses, and then keeps what was saved.
  Future<QueuedHomeLayout?> save(HomeLayout? layout, {required int adoption});

  /// Where this device's word on the user's own layout stands, for
  /// [recordRead]. Read it before the request goes out.
  Future<int> readMark();

  /// Stores what a read of the server found. [mark] is what [readMark] gave
  /// before the request.
  ///
  /// The default is always stored. The user's own layout is not when a change
  /// is still to be sent, when the server withheld it, or when anything was
  /// saved or settled here since [mark]: the read may have started before
  /// that reached the server.
  ///
  /// A layout saved on this device before home layouts were synced is queued
  /// when the server has none, and returned for the caller to send. When the
  /// server has one, that one wins, and the one here counts as dropped.
  Future<QueuedHomeLayout?> recordRead(
    HomeLayoutRead read, {
    required int mark,
  });

  /// Notes that [op] is about to be sent, and gives the version to send it
  /// with: null when the server has no layout, as far as this device knows.
  Future<int?> beginSend(SaveHomeLayoutOperation op);

  /// Settles the change [entryId] with the layout the server now holds, or
  /// null for none.
  ///
  /// Completes it, and every older one still outstanding, which it makes moot.
  /// The device copy is left alone, since a newer change may be waiting.
  ///
  /// Does nothing for a change already completed, as when its claim ran out
  /// and another tab's save took its place, or for one that is gone.
  Future<void> settleSaved(String entryId, VersionedHomeLayout? stored);

  /// Settles the change [entryId], refused because the server holds
  /// [current], another layout than it was made from, or null for none.
  ///
  /// True, when [mayResend] and [current] is one this device sent and never
  /// heard back about: send the change again, over [current]. Nothing is
  /// settled yet.
  ///
  /// False otherwise: [current] came from another device and is now the device
  /// copy. The change is completed unsent, and so is one waiting behind it,
  /// which was made on top of it. Also false, with nothing changed, for a
  /// change already completed or gone.
  Future<bool> settleChanged(
    String entryId,
    VersionedHomeLayout? current, {
    required bool mayResend,
  });

  /// Settles the change [entryId], whose send failed, when a newer one waits
  /// behind it: that one holds the whole layout, so this one is neither tried
  /// again nor the user's to decide about.
  ///
  /// True when it did, and the failure is then not to be recorded. False, with
  /// nothing changed, when it is the newest, or is completed already or gone.
  ///
  /// The server may hold its layout all the same, when what was lost is the
  /// answer. So it is still one this device sent ([settleChanged]).
  Future<bool> settleOvertaken(String entryId);

  /// Deletes the stuck change [entryId], for the user giving up on it, and
  /// puts the device copy back as it was without it: what an older change
  /// still outstanding asks for, or else what the server last held. With a
  /// newer change outstanding, the device copy is that one's and stays.
  ///
  /// Does nothing and returns false for an entry that isn't stuck, checked in
  /// the statement that deletes it, so one another tab retried meanwhile is
  /// left alone, and for an unknown id. Throws [ArgumentError] for an op
  /// another repository discards.
  Future<bool> discardQueuedOp(String entryId);

  // ── The device copy alone ────────────────────────────────────────────

  /// The signed-in user's saved layout, then the latest one each time it
  /// changes; null while they have none. A run of quick writes may arrive as
  /// its last layout only, so a change undone at once may never be seen.
  Stream<HomeLayout?> watchOwn();

  /// Replaces the saved layout. A layout with no entries is the same as
  /// [clear]: an empty saved layout can't be told from a garbled one, so it
  /// isn't kept.
  ///
  /// Fails with [ArgumentError], naming the entry, when an entry's id is
  /// blank or used by an earlier entry, or its `settings` isn't the text
  /// `jsonEncode` gives for a value other than null, and then keeps what was
  /// saved. So the layout [watchOwn] gives back equals the one written.
  Future<void> write(HomeLayout layout);

  /// Deletes it, so the user follows the default again.
  Future<void> clear();
}
