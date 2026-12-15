import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// What a page that needs one household and the viewer's role in it can say
/// right now (#572): wait, say the household is not there, or show it.
sealed class HouseholdViewerRead extends Equatable {
  const HouseholdViewerRead();
}

/// The cache holds no answer yet, and the hydrate may still give one: a
/// spinner, not "not found" and not "not allowed".
final class HouseholdViewerWaiting extends HouseholdViewerRead {
  const HouseholdViewerWaiting();

  @override
  List<Object?> get props => const [];
}

/// The household is not in the cache, and nothing is going to put it there.
final class HouseholdViewerAbsent extends HouseholdViewerRead {
  const HouseholdViewerAbsent({required this.refreshFailed});

  /// The last pass failed, so the absence is unverified: the page says it
  /// could not check, as the detail screen's not-found page does.
  final bool refreshFailed;

  @override
  List<Object?> get props => [refreshFailed];
}

/// The household as the cache holds it, and who is looking.
final class HouseholdViewerFound extends HouseholdViewerRead {
  const HouseholdViewerFound({required this.household, required this.role});

  final Household household;

  /// The viewer's role, or null once the cache has settled with no member
  /// row of theirs: a viewer the cache cannot place.
  final HouseholdRole? role;

  @override
  List<Object?> get props => [household, role];
}

/// Watches one household and the current user's role in it, from the cache,
/// for a page that must not say "not found" or "not allowed" before the
/// hydrate has had its say (#572).
///
/// Starts with [HouseholdViewerWaiting], and reads again, household and role
/// together, whenever the household's roster or the household list emits,
/// whenever [hydration] reports, and when [hydration] closes: on a deep link
/// the cache may be cold when the page opens, and the hydrate's rows are what
/// let it open. A role changed under the open page reaches it the same way.
/// A read that resolves after a newer one is dropped. One that was started
/// before the latest hydrate report is kept but not shown: it may have read
/// the cache before the pass wrote its rows, and judging it against the
/// report's settled state would say "not found" to a household that is about
/// to appear. The read the report itself started speaks for it.
///
/// The waiting rules are `HouseholdDetailBloc`'s, so the pages agree with the
/// detail screen. A household that is absent is waited for while the cache
/// might still fill, and is not found once it cannot. Before the household
/// has been found, that is while a pass runs or [hydration] has not spoken
/// yet, and not once a pass has landed rows: that pass has answered. After
/// it has been found, only a running pass counts, since a removal is a real
/// absence and waiting on the hydrate to speak would be waiting for it to
/// come back. An absent [hydration], or one that closes without speaking,
/// reads as settled, so a composition with no household client does not spin
/// forever. A household found with no role of the viewer's waits through the
/// same window: the roster lands on a stream of its own.
///
/// A read that fails leaves the last answer standing, and so does an error on
/// any watched stream (#572). One that fails before any has succeeded reads as
/// the household being absent, which a successful read, even one that was
/// started earlier and resolves later, corrects. A failed read is judged
/// against the latest hydrate report even so, so a pass that settles cannot
/// leave a spinner behind. Only a failed household read fails the read: a
/// failed role read keeps the last role, or with none, leaves the viewer
/// unplaced, which the page says itself, beside the household.
///
/// A last answer that predates the latest report is no answer for it, for the
/// reason above. So when the read the report started fails, a newer read
/// still out speaks instead, or the read is tried once more. Only a second
/// failure falls back on that answer, and once it has, a read started before
/// the report that succeeds later is shown: it is newer than that answer.
///
/// Cancelling the subscription cancels every stream it watches, and completes
/// once they have let go.
Stream<HouseholdViewerRead> watchHouseholdViewer({
  required HouseholdRepository repository,
  required String householdId,
  Stream<Hydration>? hydration,
}) {
  final watcher = _HouseholdViewerWatcher(
    repository: repository,
    householdId: householdId,
    hydrationStream: hydration,
  );
  return watcher.stream;
}

/// One read of the cache: the household, or null when the cache does not
/// hold it for this user, and the viewer's role in it.
typedef _Read = ({Household? household, HouseholdRole? role});

class _HouseholdViewerWatcher {
  _HouseholdViewerWatcher({
    required this.repository,
    required this.householdId,
    required this.hydrationStream,
  }) {
    _controller = StreamController<HouseholdViewerRead>(
      onListen: _start,
      onCancel: _stop,
    );
  }

  final HouseholdRepository repository;
  final String householdId;
  final Stream<Hydration>? hydrationStream;

  late final StreamController<HouseholdViewerRead> _controller;

  /// What the page is shown, without the repeats a re-read would add.
  Stream<HouseholdViewerRead> get stream => _controller.stream.distinct();

  final List<StreamSubscription<Object?>> _subscriptions = [];
  bool _stopped = false;

  /// Reads started, and the newest successful one applied. A read that
  /// resolves after a newer successful one has been applied is dropped. A
  /// failed read is not applied: it says nothing about the cache, so it must
  /// not cost an older read that is still out its answer.
  int _readsStarted = 0;
  int _readApplied = 0;

  /// The read the latest hydrate report started. A successful read started
  /// before it is stored but not shown (see [watchHouseholdViewer]), until
  /// the report has fallen back.
  int _reportRead = 0;

  /// The report read that a failure has already tried again, so a read that
  /// keeps failing is tried once, not forever.
  int _retriedReport = 0;

  /// The report read whose retry failed too, so the last answer was shown for
  /// it. A read started before it that succeeds after is newer than that
  /// answer, so it is shown rather than kept back for a report that has
  /// nothing more to say.
  int _fellBackOn = 0;

  /// Reads started and not yet resolved.
  final Set<int> _pending = {};

  /// The last successful read that was applied, which null says has not
  /// happened yet.
  _Read? _read;

  /// Whether the household was ever read as present: a removal after that is
  /// an answer, not a gap in the cache.
  bool _everFound = false;

  /// What the hydrate last reported, which is also what an absent hydrate
  /// means: idle, nothing confirmed, nothing failed.
  Hydration _hydration = const Hydration();
  bool _hydrationSeen = false;
  bool _hydrationDone = false;

  void _start() {
    _controller.add(const HouseholdViewerWaiting());

    _watch<List<HouseholdMember>>(
      () => repository.watchMembers(householdId),
      onData: (_) => _reread(),
    );
    _watch<List<Household>>(
      repository.watchHouseholds,
      onData: (_) => _reread(),
    );
    if (hydrationStream case final hydration?) {
      _watch<Hydration>(
        () => hydration,
        onData: (reading) {
          _hydrationSeen = true;
          _hydration = reading;
          _reportRead = _reread();
        },
        onDone: () {
          _hydrationDone = true;
          _reportRead = _reread();
        },
      );
    }
    _reread();
  }

  Future<void> _stop() async {
    _stopped = true;
    final cancellations = [
      for (final subscription in _subscriptions) subscription.cancel(),
    ];
    _subscriptions.clear();
    await Future.wait(cancellations);
  }

  /// Listens to [open], whose stream may fail to open at all as well as fail
  /// later: either leaves the last answer standing.
  void _watch<T>(
    Stream<T> Function() open, {
    required void Function(T) onData,
    void Function()? onDone,
  }) {
    try {
      _subscriptions.add(
        open().listen(
          onData,
          // The last answer stands.
          onError: (Object _) {},
          onDone: onDone,
        ),
      );
    } on Object {
      // The last answer stands.
    }
  }

  /// Starts a read, and returns its place in the order reads were started.
  int _reread() {
    final read = ++_readsStarted;
    _pending.add(read);
    unawaited(_readAndApply(read));
    return read;
  }

  Future<void> _readAndApply(int read) async {
    final (household, member) = await (
      _attempt(() => repository.getHousehold(householdId)),
      _attempt(() => repository.getCurrentUserMember(householdId)),
    ).wait;
    _pending.remove(read);
    if (_stopped) return;
    if (!household.ok) return _failed(read);
    // A role that could not be read is no news about the role: the last one
    // stands, or with none, the viewer is not placed.
    final result = (
      household: household.value,
      role: member.ok ? member.value?.role : _read?.role,
    );
    if (read < _readApplied) return;
    _readApplied = read;
    _read = result;
    if (result.household != null) _everFound = true;
    // Started before the latest hydrate report, it may predate the rows that
    // pass wrote: the read the report started will say, unless it has failed
    // twice and fallen back on an answer older than this one.
    if (read < _reportRead && _fellBackOn != _reportRead) return;
    _emit(result);
  }

  /// A failed read is no news about the cache: the last answer stands, or
  /// with none yet, the household is absent. Judged again, since the hydrate
  /// may have settled since it was last judged.
  ///
  /// Unless the last answer predates the latest hydrate report: then a newer
  /// read still out speaks for the report, or else the read is tried once
  /// more (see [watchHouseholdViewer]).
  void _failed(int read) {
    if (_readApplied < _reportRead) {
      if (_pending.any((other) => other > read)) return;
      if (_retriedReport != _reportRead) {
        _reportRead = _retriedReport = _reread();
        return;
      }
      _fellBackOn = _reportRead;
    }
    _emit(_read ?? (household: null, role: null));
  }

  /// A pass is running, and the stream that says so is still open.
  bool get _filling =>
      _hydration.state == HydrationState.running && !_hydrationDone;

  /// The cache could still gain rows: a pass is running, or a hydration
  /// stream exists and has not said what it is doing yet. Bounded at both
  /// ends: an absent stream is settled, and so is one that closes unheard.
  bool get _mightStillFill =>
      _filling ||
      (hydrationStream != null && !_hydrationSeen && !_hydrationDone);

  /// Runs [read], with whether it answered, since null is an answer.
  static Future<({bool ok, T? value})> _attempt<T>(
    Future<T?> Function() read,
  ) async {
    try {
      return (ok: true, value: await read());
    } on Object {
      return (ok: false, value: null);
    }
  }

  void _emit(_Read read) {
    final household = read.household;
    if (household != null) {
      if (read.role == null && _mightStillFill) {
        return _controller.add(const HouseholdViewerWaiting());
      }
      return _controller.add(
        HouseholdViewerFound(household: household, role: read.role),
      );
    }
    final couldStillArrive = _everFound
        ? _filling
        : _mightStillFill && !_hydration.everRefreshed;
    _controller.add(
      couldStillArrive
          ? const HouseholdViewerWaiting()
          : HouseholdViewerAbsent(refreshFailed: _hydration.lastPassFailed),
    );
  }
}
