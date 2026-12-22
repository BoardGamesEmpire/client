import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// What one [HouseholdHydrator.hydrate] pass achieved.
///
/// The distinction that matters is **completeness**, not success: only
/// [complete] licenses a purge of the households the server did not return
/// (#268). After either of the other two the cache still holds every
/// household it held before, which is safe to display and unsafe to
/// reconcile against.
enum HydrateOutcome {
  /// Page 1 was the whole list: one consistent read of every household the
  /// server would return for this user, so absence from it is meaningful.
  /// The pass purged against it.
  complete,

  /// Every household the server sent was cached, but not as a snapshot a
  /// purge can trust, so the set is **not** complete and nothing was
  /// purged. Either the list took more than one request, and a walk across
  /// pages is not one snapshot, or its only page sent fewer households than
  /// it counts, which proves nothing about the ones it left out.
  drained,

  /// The pass ended early on a failure. Whatever landed before it is kept.
  failed,
}

/// Pulls the user's households from the server into the local cache on
/// user-session activate (#267).
///
/// The household cache is otherwise populated only by local create, so a
/// reinstall or a second device shows an empty list while the server holds
/// the user's households. This is what makes the list real rather than
/// device-local.
///
/// ## It must never throw
///
/// This runs from user-session scope activation, which is the bootstrap
/// gate: a throw out of an installer aborts activation, and the shell
/// responds by logging, dispatching `AuthSessionStartFailed` and refusing to
/// advance (see `_AuthScope._handleAuthenticated`). An escaping error would
/// therefore turn *server unreachable* into *session ended*, on the exact
/// path this issue exists to fix — a reinstall on a bad connection.
///
/// So [hydrate] reports failure in its return value and swallows everything
/// else, including errors that are ordinarily worth surfacing loudly. It
/// expects a [HouseholdRemoteException], the [ArgumentError] the data source
/// raises for paging it can reject locally, and the [StateError] the
/// repository throws once its scope has been torn down mid-drain — but it
/// catches by [Object] rather than by that list, because missing one ends the
/// session.
///
/// ## The drain
///
/// Request [limit] rows and follow [PaginationMeta.hasMore] — never a short
/// page, which is not a terminator against a filtered query.
///
/// This is a **deliberate full drain, not scroll paging**. Households per
/// user are realistically single digits and the list renders reactively off
/// the local cache, so a paging UI would be unearned complexity. Stated
/// explicitly so it is not later "fixed" into paging.
///
/// At the default [limit] — the server's own page-size cap — the loop body
/// runs more than once only for a user with more households than that. The
/// list is membership-scoped for a user session (backend#417), so a large
/// `total` means exactly that and nothing else; there is no longer a
/// role-widened response to guess at and stop early for.
///
/// ## A create whose answer was lost (#599)
///
/// The server can hold a household this device still has a queued create
/// for, when the create's answer never arrived. Each row is written with the
/// key it was created with, and the repository settles the create it
/// matches: the local copy goes and the op closes, so the household is
/// listed once. This class only passes the key on.
///
/// ## What a pass removes (#268)
///
/// The cache is otherwise add-only, so without this a household the user
/// left, or was removed from, on another device stays on this one's list.
///
/// **Rosters, on every pass.** Each household is written with the roster
/// the list embeds, and the repository makes the cached roster match it
/// ([HouseholdRepository.cacheHouseholdWithRoster]). This does not depend
/// on the pass finishing: the server reads each row and its roster
/// together. A roster the repository will not trust to say who left is
/// merged in instead, and logged here.
///
/// **Households, only after a snapshot.** The server's own contract is that
/// only a first page with `hasMore: false` is one consistent read. A walk
/// across pages can carry a live household past a page boundary unseen, so
/// a multi-page drain caches every page and purges nothing
/// ([HydrateOutcome.drained]). A user above one page of households keeps
/// the stale window they always had.
///
/// **Pages read before a local change (#577, #1308).** Each page takes a
/// [HouseholdRepository.readTicket] as its request goes out and is written
/// with it, so the repository skips a household or member row that a newer
/// edit, role change, Leave or Delete got to first. A pass starts by applying
/// the removals whose cache write failed
/// ([HouseholdRepository.applyPendingRemovals]). The purge below stays
/// page 1 only.
///
/// The purge is limited to the memberships
/// [HouseholdRepository.purgeableMemberships] named **before page 1 was
/// requested**: a household created or rejoined while the request was in
/// flight can be missing from the response and still be the user's. A
/// first page whose envelope contradicts itself, or that sends fewer
/// households than it counts, purges nothing either.
class HouseholdHydrator {
  HouseholdHydrator({
    required HouseholdRepository repository,
    required this._remote,
    this.limit = HouseholdRemoteDataSource.maxPageSize,
    this.confirmSession,
    BgeLogger? logger,
  }) : _repo = repository,
       _logger = logger ?? BgeLogger('bge.household.hydrate');

  final HouseholdRepository _repo;
  final HouseholdRemoteDataSource _remote;
  final BgeLogger _logger;

  /// Rows per request. Defaults to the server's own page-size cap.
  final int limit;

  /// Whether the session is still the user this cache belongs to, asked
  /// after each page comes back and before it is written (#432). Null, as
  /// on native, is always yes.
  ///
  /// On web another tab can move the shared session cookie to another user
  /// while a drain is paging, and every page read after that holds the other
  /// user's households. The rows carry nothing that says whose list they
  /// are, so only the session can be asked.
  final Future<bool> Function()? confirmSession;

  /// Drains the household list into the cache, and reports whether the
  /// result is a complete set.
  ///
  /// Never throws — see the class doc.
  ///
  /// Not single-flight: a drain deletes as well as writes, so the caller,
  /// `HydratePass`, runs one at a time (#302, #268).
  Future<HydrateOutcome> hydrate() async {
    final Map<String, String> purgeable;
    try {
      // A Leave or a Delete whose cache write failed is deleted again before
      // any page is written (#1308).
      await _repo.applyPendingRemovals();
      purgeable = await _repo.purgeableMemberships();
    } on Object catch (error, stackTrace) {
      // A disposed repository, in practice; every write after it would fail
      // the same way. See the class doc.
      _logger.warn(
        'Household hydrate could not read the cache before starting',
        error: error,
        stackTrace: stackTrace,
      );
      return HydrateOutcome.failed;
    }

    // The ticket of the page being read, taken as its request goes out and
    // written with its answer (#577). Pages are sequential, so one variable
    // holds the page in flight.
    int? pageTicket;
    final end = await drainPages<HouseholdWithMembers>(
      fetch: (page) {
        pageTicket = _repo.readTicket();
        return _remote.fetchHouseholds(page: page, limit: limit);
      },
      take: (result, page) async {
        if (!await _confirmed(page)) return false;

        try {
          await _cache(result.items, pageTicket!);
        } on Object catch (error, stackTrace) {
          // Ordinarily worth rethrowing — a disposed repository is a real
          // fault — but not out of here. See the class doc.
          _logger.warn(
            'Household hydrate stopped on a failed cache write',
            error: error,
            stackTrace: stackTrace,
            context: {'page': page, 'limit': limit},
          );
          return false;
        }
        return true;
      },
    );

    switch (end) {
      case PagesFetchFailed(:final page, :final error, :final stackTrace):
        // Deliberately `Object`, not `HouseholdRemoteException`: the data
        // source validates paging locally and throws **ArgumentError** —
        // outside its own taxonomy — before spending a round trip. A
        // narrower catch would let that escape, and the one thing this
        // class must never do is throw.
        //
        // Transient and permanent are logged the same and neither retries
        // here: user-session activate is the retry point, and #266 classifies a
        // list 404 transient precisely so a routing fault does not end
        // hydration for the life of the process.
        _logger.warn(
          'Household hydrate stopped on a failed page',
          error: error,
          stackTrace: stackTrace,
          context: {'page': page, 'limit': limit},
        );
        return HydrateOutcome.failed;
      case PagesStopped():
        // The page step logged why.
        return HydrateOutcome.failed;
      case PagesOverran(:final page, :final result):
        // `hasMore` past the last page the server itself counted is a
        // self-contradictory envelope, and nothing else would stop the
        // drain: it would walk to the server's page-depth ceiling and be
        // terminated ~1000 wasted requests later by the ArgumentError the
        // fetch above now absorbs. Terminating on the server's own count
        // keeps the loop bounded by data rather than by an error, and the set
        // cannot be certified complete when the envelope disagrees with
        // itself.
        _logger.warn(
          'Household list reports another page past its own last page; '
          'ending the drain. The cached set is NOT complete.',
          context: {
            'page': page,
            'totalPages': result.meta.totalPages,
            'total': result.meta.total,
            'limit': result.meta.limit,
          },
        );
        return HydrateOutcome.failed;
      case PagesLast(:final page, :final result):
        if (page > 1) return HydrateOutcome.drained;
        return _finishWholeList(result, purgeable);
    }
  }

  /// Ends a pass whose page 1 says it is the whole list. The purge deletes
  /// whatever page 1 leaves out, so `hasMore` alone does not license it:
  /// [judgeWholeList] must also find the rest of the envelope saying this page
  /// is the whole list, and the rows held to `total`.
  Future<HydrateOutcome> _finishWholeList(
    PaginatedResult<HouseholdWithMembers> pageOne,
    Map<String, String> purgeable,
  ) async {
    final meta = pageOne.meta;
    final counts = {
      'rows': pageOne.items.length,
      'page': meta.page,
      'totalPages': meta.totalPages,
      'total': meta.total,
      'limit': meta.limit,
    };
    switch (judgeWholeList(meta, pageOne.items.length)) {
      case WholeListVerdict.contradicts:
        _logger.warn(
          'Household list reports page 1 as its last but contradicts '
          'itself; purging nothing. The cached set is NOT complete.',
          context: counts,
        );
        return HydrateOutcome.failed;
      case WholeListVerdict.short:
        // Every row it sent is cached, so the pass did not fail. But the
        // count comes from the same membership-scoped read as the rows, so a
        // household counted and not sent is one the user still belongs to,
        // and the page licenses no purge. `judgeWholeList` gives the
        // reasoning: the server reads the rows and the count in one
        // REPEATABLE READ and filters nothing after, so a short page did not
        // come from the API.
        _logger.warn(
          'Household list sent fewer households than it counts on its '
          'only page; caching them and purging nothing.',
          context: counts,
        );
        return HydrateOutcome.drained;
      case WholeListVerdict.whole:
        try {
          final purged = await _repo.purgeHouseholdsAbsentFrom({
            for (final item in pageOne.items) item.household.id,
          }, purgeable: purgeable);
          if (purged.isNotEmpty) {
            _logger.info(
              'Household hydrate removed households the server no longer '
              'lists for this user',
              context: {'householdIds': purged.toList()..sort()},
            );
          }
        } on Object catch (error, stackTrace) {
          // A cache write like any other; see the drain's.
          _logger.warn(
            'Household hydrate could not purge against a complete snapshot',
            error: error,
            stackTrace: stackTrace,
          );
          return HydrateOutcome.failed;
        }
        return HydrateOutcome.complete;
    }
  }

  /// Whether the page that just came back may be written: [confirmSession]
  /// said yes, or there is none to ask. A no, or a throw, is logged.
  Future<bool> _confirmed(int page) => sessionConfirmed(
    confirmSession,
    logger: _logger,
    stopped: 'Household hydrate stopped',
    context: {'page': page},
  );

  /// Writes one page, each household with the roster the list embedded, at
  /// the [ticket] taken before the page was requested (#577), and with the
  /// key it was created with (#599).
  Future<void> _cache(List<HouseholdWithMembers> items, int ticket) async {
    for (final item in items) {
      final write = await _repo.cacheHouseholdWithRoster(
        item.household,
        item.members,
        ticket: ticket,
        createKey: item.createKey,
      );
      if (write == HouseholdRosterWrite.merged) {
        // Every household in a membership-scoped list has the caller on its
        // roster, so this one arrived without its roster in full: most
        // likely a response that dropped the `members` include.
        _logger.warn(
          'Household arrived without a roster that includes the current '
          'user; merged it rather than removing anyone',
          context: {
            'householdId': item.household.id,
            'rosterSize': item.members.length,
          },
        );
      }
    }
  }
}
