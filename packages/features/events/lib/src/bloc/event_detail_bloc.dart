import 'dart:async';

import 'package:events/src/bloc/event_detail_event.dart';
import 'package:events/src/bloc/event_detail_state.dart';
import 'package:events/src/detail/event_actions.dart';
import 'package:events/src/detail/event_date_actions.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// Drives the event detail screen (#498): one cached event, read from the
/// server once per open and written back, plus its household's name and
/// what the viewer may do to it.
///
/// The overview's design: the screen's state is a function of the cache and
/// of the read, and the cache stream ends in two ways that are not events.
/// The read never reaches the screen itself. It writes to the cache, and the
/// watch delivers what it wrote.
///
/// The first case below that matches decides:
///
/// - cache: any; the read: 404, and nothing written since; state: not
///   found, for the bloc's life or until a follow.
/// - cache: a detail; the read: any other; state: ready: a populated
///   cache is never hidden.
/// - cache: null; the read: 404, its forget running; state: not found.
/// - cache: null or an error; the read: succeeded, the cache holding the
///   event for this user after its write, and no answer since; state:
///   loading.
/// - cache: null or an error; the read: the user's, running; state:
///   error, `refreshing`.
/// - cache: null or an error; the read: the open's, running; state:
///   loading.
/// - cache: an error; the read: any other; state: error, `refreshing`
///   while a retry reads it again.
/// - cache: nothing yet; the read: not started; state: loading.
/// - cache: null; the read: failed; state: error.
/// - cache: null; the read: succeeded, overtaken, or never run; state:
///   not found. A read whose copy the cache refused outright, as for an
///   event deleted or forgotten after its request went out (#589), leaves
///   nothing on the way, and lands here.
/// - cache: ended; the read: any; state: error where the cases above say
///   loading, else theirs.
///
/// "The cache" is its latest answer. A cache error, logged, leaves the
/// detail it last delivered on screen, and is a case of its own only where
/// there is none and no read is running. Drift keeps a stream open after a
/// failed query, so the next write delivers on the same subscription, and
/// a running read settles the screen as it would have without the error:
/// an error over it would offer a retry the read refuses.
///
/// [EventDetailReady.refreshFailed] says the last read to finish failed,
/// so the detail is the cache's. A read starting does not clear it; one
/// succeeding does.
///
/// [EventDetailReady.reading] says a read is running, the open's included,
/// which `refreshing` leaves out. A read runs until it settles, and one that
/// succeeds settles after its write has reached the cache. One answered 404
/// runs until its forget has ended, in not found or overtaken. The screen
/// holds Delete and the date writes on it, so that a read's answer cannot
/// cache the event again after the write (#501), and a write waiting on it
/// is never sent to an event the forget is taking away (#506).
///
/// [EventDetailReady.occurrencePoliciesArriving] says a read that carried the
/// dates' policies has settled, its write made, over a cached detail that holds
/// them unread, and the cache, which now holds them read, has yet to answer
/// (#1063). The detail is the cache's from before the read until then. The
/// cache is sure to answer, since the bloc watches it anew as the read settles,
/// and a new watch always answers. The running one might not: it drops an
/// answer equal to its last, which is what it reads where a later write has
/// undone the read's (#1302). Any answer ends it, as do a cache failure, the
/// cache ending and a move followed (#499), and nothing sets it while the cache
/// has failed, which may have been that answer, or once it has ended. An answer
/// read before the write can't end it early: the cache's reads and writes take
/// turns, each a round trip to the database's isolate or worker, so an answer
/// read before the write reaches the bloc before the write returns, and so
/// before the read settles. A read that carried no policies, as one refused
/// them, that found them read already, or after which the cache still holds
/// them unread, may change nothing the cache holds and so get no answer, and
/// leaves it unset. The cache leaves them unread where it declined the write,
/// as for an event the sync queue owns (`EventRepository.cacheEvent`), or where
/// a date's rules were saved since the read went out, though the read's details
/// land (#1359).
/// [EventDetailReady.occurrencePoliciesArrivingAfterFailure] says the read
/// before that one failed.
///
/// [EventDetailReady.occurrencePoliciesWithheld] says the latest read to
/// succeed on this screen carried no dates' policies, as for a viewer
/// refused them (#1063), so a read running isn't waited on for them. A
/// failed read keeps it, one that carries the policies clears it, and so
/// does a move followed, whose id nothing has been read for yet.
///
/// [EventDetailReady.occurrencesArriving] is the same wait for the dates a
/// read carried that the cached detail lacks (#1302): set as it settles,
/// ended as the policies' is, and sure of its answer for the same reason.
///
/// ## The read on open
///
/// Every open reads the event (#498), on the cache's first answer. Waiting
/// for it lets the bloc see first whether the event is local-only, created
/// offline under an id the server has never heard of. Such an event is never
/// read, by the open or by a retry, since the server would answer 404 and
/// the 404 would forget it. A null `remote` means there is no server to ask,
/// so the read counts as never run.
///
/// A read that succeeds while the cache holds nothing stays loading until the
/// cache next answers. The bloc hears the read settle before the watch has
/// read back what it wrote, so the null it still holds is from before the
/// write: not found there would flash on every open of an uncached event.
/// The write adds `read` access, so that answer is the event, unless a later
/// write has taken it away again, and then it is a null, which is not found.
/// It comes from a new watch, as the dates' policies' does.
///
/// A read whose write fails is a failed read: the server's answer never
/// reached the cache, and the screen shows only the cache.
///
/// ## An event created on this device (#499)
///
/// An event created here is cached under a local id until the sync queue
/// delivers its create. The reconcile then deletes the local event and
/// caches the server's copy under the id the server gave it. To the watch on
/// the local id that is the event going, as a null, which the screen must
/// not show as not found.
///
/// So each cache answer first asks [EventRepository.reconciledEventId]
/// whether the id has moved. The repository reads the moves before it
/// delivers an answer, so the one that drops the local event finds the move,
/// whichever tab ran the reconcile. The bloc then follows it as though it
/// had been opened on the server's id. It watches that id instead, and drops
/// whatever the local id's watch or a read of the local id still delivers.
/// The server id's first answer starts the open's read, as any open's
/// does. The reconcile has cached the server's copy by then, but the
/// create's answer embeds each attendee's role and not their user, so the
/// read is what names the roster. The local event stays on screen until the
/// server's copy replaces it, so the screen passes through neither a spinner
/// nor not found. A bloc built on the local id after the move follows it on
/// its first answer, and reads only the server's id.
///
/// A replay of a create whose event was deleted since records no move: the
/// local event goes, and the detail settles on not found. An open on the
/// local event reads nothing, since the local-only flag outlasts the null.
///
/// ## A 404
///
/// The server no longer serves this user the event, so the bloc forgets it
/// ([EventRepository.forgetEvent]), and it leaves the overview at once
/// rather than on the next hydrate. While the forget runs, the screen shows
/// what the cache holds, and not found once the forget's null reaches it, so
/// it never passes through a spinner. Not found then holds for the bloc's
/// life, bar a follow of a reconcile (#499), which starts the outcome over:
/// what the cache says afterwards is not a new answer from the server.
/// A forget that fails is logged, and the event is not found all the same.
///
/// The forget takes the cache's [EventRepository.lastWrite], read before the
/// request went out, and leaves alone an event written since. The read runs
/// on after the screen closes, so its 404 can land after the event was
/// opened again and cached, or after a hydrate cached it for a user invited
/// back. That write is newer than the 404, and wins on screen too: the read
/// is overtaken, and the screen shows the cache as though the read had never
/// run. A 404 over nothing cached forgets nothing, and is overtaken the same
/// way by a write that lands while it is out.
///
/// Every other failure, a 403 included, is a failed read: only a 404 is an
/// answer about this event.
///
/// ## The session
///
/// On web every tab shares one session cookie, and a sign-in in another tab
/// moves it to another user under this screen (#432). A read sent then is
/// answered for that user: its event would be cached as this user's, and its
/// 404 would forget this user's. So `confirmSession` is asked before the
/// request goes out and again before its answer is written or forgotten, as
/// the hydrate asks before a pass and before each page. A no, or a throw, is
/// a failed read. A null `confirmSession`, as on native, is always yes.
///
/// ## The retry
///
/// [EventDetailRetryRequested] runs the read again, and the state says so
/// while it runs: `refreshing` on the detail, or on the error it was pressed
/// on, which stays up rather than giving way to a spinner. It does nothing
/// while a read is running, in not found, for a local-only event, without a
/// `remote`, or once the cache has ended, since its repository is gone.
/// The ready and error states' `canRetry` says when it would, for the screen
/// to draw its button. It leaves out the running read, which shows as one in
/// progress, and not found, which draws no retry.
///
/// [EventDetailRereadRequested] is the same read with nobody waiting on it
/// (#1302), so `refreshing` stays false, as in the read on open.
///
/// A retry from a cache that failed before it ever answered reads the cache
/// again instead, on a new subscription: until it answers, nothing says
/// whether the event is local-only. Its answer starts the read, as the
/// open's would have.
///
/// ## A cache that ends
///
/// The user session's teardown closes the stream. A detail already shown
/// stays up while the auth redirect pops the route. A loading state becomes
/// an error: nothing will answer it, and the read's write can reach the
/// screen only through the cache.
///
/// ## The annotations
///
/// The household name comes from the latest `households` emission, and the
/// viewer's household role from `householdRole`. The role is asked for when
/// a household is first seen, and again on each `households` emission for
/// the event's own: right after sign-in the event can be cached before the
/// viewer's membership is, and a membership or role change reaches that
/// stream. The answer asked for last wins. Neither is waited on, so the
/// event is up before either arrives. A households error or a failed lookup
/// is logged, and a failed lookup leaves the last answer, or none. The
/// actions are recomputed from the event, the viewer's role on it and that
/// household role on each derivation ([eventActionsFor]).
class EventDetailBloc extends Bloc<EventDetailEvent, EventDetailState> {
  EventDetailBloc({
    required this._eventId,
    required this._repository,
    this._remote,
    this._confirmSession,
    Stream<List<Household>>? households,
    this._householdRole,
    this._onIdMoved,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.detail'),
       super(const EventDetailLoading()) {
    on<EventDetailCacheUpdated>(_onCacheUpdated);
    on<EventDetailCacheFailed>(_onCacheFailed);
    on<EventDetailCacheEnded>(_onCacheEnded);
    on<EventDetailHouseholdsUpdated>(_onHouseholdsUpdated);
    on<EventDetailHouseholdRoleResolved>(_onHouseholdRoleResolved);
    on<EventDetailReadSettled>(_onReadSettled);
    on<EventDetailRetryRequested>((_, emit) => _readAgain(emit, asked: true));
    on<EventDetailRereadRequested>(
      (_, emit) => _readAgain(emit, asked: false),
    );

    _cache = _watchCache();

    _householdUpdates = households?.listen(
      (households) => add(EventDetailHouseholdsUpdated(households)),
      // The name annotates the header. Losing it must not lose the event,
      // and the last names read stay up.
      onError: (Object error, StackTrace stackTrace) => _logger.warn(
        'Event detail households stream failed',
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }

  /// The id this detail watches and reads, which a reconcile can move
  /// (#499); see [_followReconcile].
  String _eventId;
  final EventRepository _repository;
  final EventRemoteDataSource? _remote;
  final Future<bool> Function()? _confirmSession;
  final Future<HouseholdRole?> Function(String householdId)? _householdRole;

  /// Told of each move [_followReconcile] follows, once this detail is on the
  /// new id, so the screen's owner can correct its address (#642).
  final void Function()? _onIdMoved;
  final BgeLogger _logger;

  late StreamSubscription<EventDetail?> _cache;
  StreamSubscription<List<Household>>? _householdUpdates;

  /// Whether the cache has delivered a value yet, which is not the same as
  /// having delivered a detail. A follow clears it, so that the server id's
  /// first answer is an open's.
  bool _cacheAnswered = false;

  /// The cache's latest value. A cache error leaves it as it was.
  EventDetail? _detail;

  /// Whether the event, as last delivered, was created offline. Kept apart
  /// from [_detail] so it outlasts a null, though not a follow: the server
  /// id's first answer decides it, null included.
  bool _localOnly = false;

  /// Set by a cache error, cleared by its next value.
  bool _cacheFailed = false;

  /// Set once the cache stream has ended, after which nothing reads it, or
  /// the server, again.
  bool _cacheEnded = false;

  /// Whether a retry is waiting on a cache read it started again, before
  /// the cache had ever answered.
  bool _cacheRetry = false;

  /// Whether a read is running, and whether the user asked for it.
  bool _reading = false;
  bool _userRead = false;

  /// How the last read to finish ended, or null before one has.
  EventDetailReadOutcome? _outcome;

  /// Set when a read's write lands, cleared by the cache's next answer: the
  /// window in which the cache's null is from before the write.
  bool _writePending = false;

  /// The dates a read carried, and the cache wrote, that the cached detail
  /// lacks, set as it settles while the cache is still watched; cleared as
  /// [_occurrencePoliciesArriving] is
  /// ([EventDetailReady.occurrencesArriving], #1302).
  Set<String> _occurrencesArriving = const {};

  /// Set when a read that carried the dates' policies, and after which the
  /// cache holds them read, settles over a cached detail that holds them
  /// unread, while the cache is still watched;
  /// cleared by the cache's next answer, its failure or its end, or a move
  /// followed: the window in which the cache's detail still holds the
  /// policies unread, and is sure to answer with them read
  /// ([EventDetailReady.occurrencePoliciesArriving], #1063).
  bool _occurrencePoliciesArriving = false;

  /// Whether the read that set [_occurrencePoliciesArriving] followed one
  /// that failed. Read only beside it, so it needs no clearing of its own
  /// ([EventDetailReady.occurrencePoliciesArrivingAfterFailure]).
  bool _arrivingAfterFailure = false;

  /// Whether the latest read to succeed on this screen carried no dates'
  /// policies, as for a viewer refused them
  /// ([EventDetailReady.occurrencePoliciesWithheld], #1063). Kept through a
  /// failed read; cleared by one that carries them and by a move followed
  /// (#499).
  bool _occurrencePoliciesWithheld = false;

  /// Each cached household's name, by id. Empty until the households
  /// stream emits, and for good when there is none.
  Map<String, String> _householdNames = const {};

  /// The viewer's role in each household asked about. A household asked
  /// about and not yet answered has no entry.
  final Map<String, HouseholdRole?> _householdRoles = {};

  /// How many lookups have been asked for each household, so an answer to
  /// any but the latest is dropped.
  final Map<String, int> _householdRoleLookups = {};

  /// Set once [close] starts. The read and the role lookup can end after
  /// it, and must add nothing: the event stream closes before [isClosed]
  /// says so.
  bool _closing = false;

  /// Whether a retry could read anything: there is a server to ask, the
  /// cache hasn't ended and the event isn't local-only. The states carry
  /// it, so the screen can't offer a button this bloc would ignore (#498).
  ///
  /// The other refusals aren't here. A read already running shows as one
  /// in progress, not found draws no retry, and a closing bloc's screen is
  /// already gone.
  bool get _canRetry => _remote != null && !_cacheEnded && !_localOnly;

  /// Whether a read the user asked for is still under way, or the cache read
  /// a retry started again.
  bool get _refreshing => (_reading && _userRead) || _cacheRetry;

  StreamSubscription<EventDetail?> _watchCache() {
    final eventId = _eventId;
    return _repository
        .watchEvent(eventId)
        .listen(
          (detail) => add(EventDetailCacheUpdated(detail, eventId: eventId)),
          onError: (Object error, StackTrace stackTrace) {
            _logger.warn(
              'Event detail cache read failed',
              error: error,
              stackTrace: stackTrace,
            );
            add(EventDetailCacheFailed(eventId: eventId));
          },
          onDone: () => add(const EventDetailCacheEnded()),
        );
  }

  /// Leaves the cache's watch for a new one, which answers with what the cache
  /// holds now, whatever the one it replaces last delivered.
  void _watchCacheAgain() {
    final left = _cache;
    _cache = _watchCache();
    unawaited(left.cancel());
  }

  void _onCacheUpdated(
    EventDetailCacheUpdated event,
    Emitter<EventDetailState> emit,
  ) {
    _followReconcile();
    // An answer about an id this detail has followed a move off: the one
    // that dropped the local event, or one sent before the move was known.
    // The server id's watch answers next, and the screen keeps what it
    // shows until then.
    if (event.eventId != _eventId) return;

    final detail = event.detail;
    final first = !_cacheAnswered;
    _cacheAnswered = true;
    _cacheFailed = false;
    _writePending = false;
    _occurrencePoliciesArriving = false;
    _occurrencesArriving = const {};
    _detail = detail;
    if (detail != null) {
      _localOnly = detail.snapshot.event.isLocalOnly;
      _lookUpHouseholdRole(detail.snapshot.event.householdId);
    } else if (first) {
      // Set already only after a follow, and then it was the local event's.
      _localOnly = false;
    }

    if (first) {
      // A retry that read the cache again started this read, so it is the
      // user's.
      final asked = _cacheRetry;
      _cacheRetry = false;
      _startRead(asked: asked);
    }

    _emitDerived(emit);
  }

  /// Moves this detail onto the id a reconcile moved its event to, if one
  /// has (#499), as though it had been opened on that id: it watches that id
  /// instead, and its first answer starts the open's read.
  ///
  /// Asked on every cache answer, since the reconcile can land at any point
  /// in the detail's life, and the repository reads the moves before it
  /// delivers one, in whichever tab the reconcile ran.
  ///
  /// What the bloc knew of the old id's reads goes with it: whether one is
  /// running, how the last ended, a write waiting on the cache, dates and
  /// dates' policies on their way to it and withheld dates' policies. The
  /// local event is never read, so these are only ever set for a local id
  /// read before its move, whose answer is about that id alone. The detail
  /// and the cache's failure stay, so the screen keeps what it shows, and a
  /// retry the user pressed keeps its read theirs.
  void _followReconcile() {
    if (_closing) return;
    final movedTo = _repository.reconciledEventId(_eventId);
    if (movedTo == null) return;
    _eventId = movedTo;
    _cacheAnswered = false;
    _reading = false;
    _userRead = false;
    _outcome = null;
    _writePending = false;
    _occurrencePoliciesArriving = false;
    _occurrencesArriving = const {};
    _occurrencePoliciesWithheld = false;
    _watchCacheAgain();
    _onIdMoved?.call();
  }

  void _onCacheFailed(
    EventDetailCacheFailed event,
    Emitter<EventDetailState> emit,
  ) {
    // The local id's watch, failing after the move was followed.
    if (event.eventId != _eventId) return;
    _cacheFailed = true;
    _cacheRetry = false;
    // The cache's next answer, though not the one the write was waiting on.
    _writePending = false;
    _occurrencePoliciesArriving = false;
    _occurrencesArriving = const {};
    _emitDerived(emit);
  }

  void _onCacheEnded(
    EventDetailCacheEnded event,
    Emitter<EventDetailState> emit,
  ) {
    _cacheEnded = true;
    _cacheRetry = false;
    // Nothing more will answer.
    _occurrencePoliciesArriving = false;
    _occurrencesArriving = const {};
    _emitDerived(emit);
  }

  void _onHouseholdsUpdated(
    EventDetailHouseholdsUpdated event,
    Emitter<EventDetailState> emit,
  ) {
    _householdNames = {for (final h in event.households) h.id: h.name};
    final householdId = _detail?.snapshot.event.householdId;
    if (householdId != null) _lookUpHouseholdRole(householdId, again: true);
    _emitDerived(emit);
  }

  void _onHouseholdRoleResolved(
    EventDetailHouseholdRoleResolved event,
    Emitter<EventDetailState> emit,
  ) {
    _householdRoles[event.householdId] = event.role;
    _emitDerived(emit);
  }

  void _onReadSettled(
    EventDetailReadSettled event,
    Emitter<EventDetailState> emit,
  ) {
    // A read of an id this detail has followed a move off.
    if (event.eventId != _eventId) return;
    _reading = false;
    _userRead = false;
    final failedBefore = _outcome == EventDetailReadOutcome.failed;
    _outcome = event.outcome;
    final succeeded = event.outcome == EventDetailReadOutcome.succeeded;
    // Only while the cache holds the event: one it refused outright has no
    // answer coming (#589).
    _writePending = succeeded && event.cacheHolds;
    // The cache held them after the write and the detail doesn't, so there is
    // an answer to wait for, unless the cache has ended and nothing answers
    // any more, or has failed, which may have been that answer.
    final answers = !_cacheEnded && !_cacheFailed;
    _occurrencePoliciesArriving =
        succeeded &&
        event.cacheHoldsOccurrencePolicies &&
        answers &&
        _detail?.snapshot.occurrencePolicies == null;
    _occurrencesArriving = succeeded && answers
        ? event.occurrenceIds.difference({
            ...?_detail?.snapshot.occurrences.map((date) => date.id),
          })
        : const {};
    _arrivingAfterFailure = failedBefore;
    // Whatever waits on the cache's answer gets one from a new watch: the
    // running one says nothing where a later write has undone this one's.
    final waits =
        (_writePending && _detail == null) ||
        _occurrencePoliciesArriving ||
        _occurrencesArriving.isNotEmpty;
    if (waits && !_cacheEnded && !_closing) _watchCacheAgain();
    // A failed read says nothing about the dates' policies.
    if (succeeded) {
      _occurrencePoliciesWithheld = !event.carriedOccurrencePolicies;
    }
    _emitDerived(emit);
  }

  /// Reads the event again where it can be. [asked] says whether the user
  /// asked for it.
  void _readAgain(Emitter<EventDetailState> emit, {required bool asked}) {
    if (_remote == null || _closing || _cacheEnded) return;
    // One read at a time, whoever started it.
    if (_reading || _cacheRetry) return;
    if (_localOnly || state is EventDetailNotFound) return;
    // A 404 whose forget is still deciding it.
    if (_outcome == EventDetailReadOutcome.forgetting) return;

    if (!_cacheAnswered) {
      // Still waiting on the cache's first answer, which starts the read.
      if (!_cacheFailed) return;
      _cacheRetry = true;
      _watchCacheAgain();
      return _emitDerived(emit);
    }

    _startRead(asked: asked);
    _emitDerived(emit);
  }

  /// Starts a read of the event unless there is no server to ask or the
  /// event is local-only. [asked] says whether the user asked for it.
  void _startRead({required bool asked}) {
    final remote = _remote;
    if (remote == null || _localOnly || _closing) return;
    _reading = true;
    _userRead = asked;
    unawaited(_read(remote, _eventId));
  }

  /// Reads the event [eventId] and writes it to the cache as `read` access,
  /// or forgets it on a 404.
  ///
  /// Runs whether or not the screen is still open: a write or a forget is the
  /// server's answer either way. Only the settled event depends on it. It
  /// keeps to [eventId] when the bloc follows a move while it runs (#499), so
  /// a 404 for the local id never forgets the server's event.
  Future<void> _read(EventRemoteDataSource remote, String eventId) async {
    if (!await _confirmed()) {
      return _settle(eventId, EventDetailReadOutcome.failed);
    }

    int? lastWrite;
    // Taken with the mark, before the request goes out, and passed with its
    // answer: a copy the cache has a newer one of is skipped (#589).
    int? ticket;
    final EventSnapshot snapshot;
    try {
      // Before the request goes out, so that a write landing while it is out
      // is one its 404 can't speak for.
      lastWrite = await _repository.lastWrite(eventId);
      ticket = _repository.readTicket();
      snapshot = await remote.fetchEvent(eventId);
    } on EventRemoteNotFoundException {
      if (!await _confirmed()) {
        return _settle(eventId, EventDetailReadOutcome.failed);
      }
      // Settled before the forget starts, so the null its write puts on the
      // cache finds the screen on not found rather than a spinner. With
      // nothing cached there is nothing to forget, and no null coming.
      if (lastWrite != null) {
        _settle(eventId, EventDetailReadOutcome.forgetting);
      }
      return _settle(eventId, await _forget(eventId, lastWrite, ticket));
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Event detail read failed',
        error: error,
        stackTrace: stackTrace,
      );
      return _settle(eventId, EventDetailReadOutcome.failed);
    }

    if (!await _confirmed()) {
      return _settle(eventId, EventDetailReadOutcome.failed);
    }
    // The cache keeps the dates' policies only beside the event's (#1009).
    final carriedPolicies =
        snapshot.policy != null && snapshot.occurrencePolicies != null;
    final bool held;
    final bool holdsPolicies;
    final Set<String> datesWritten;
    try {
      final written = await _repository.cacheEvent(
        snapshot,
        source: EventAccessSource.read,
        ticket: ticket,
      );
      // A copy whose details the cache refused may still have recorded the
      // event for this user, and the cache's answer with it is then on its
      // way, or here. One it refused outright, as for an event deleted or
      // forgotten after the request went out, leaves nothing to wait for
      // (#589).
      held = written || await _repository.lastWrite(eventId) != null;
      // The dates are part of the details the write answers for.
      datesWritten = written
          ? {for (final date in snapshot.occurrences) date.id}
          : const {};
      // Asked, not taken from the write: it can land the details and not the
      // policies, or the policies alone (#1359).
      holdsPolicies =
          carriedPolicies &&
          (await _repository.getEvent(eventId))?.occurrencePolicies != null;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Event detail read could not be written to the cache',
        error: error,
        stackTrace: stackTrace,
      );
      return _settle(eventId, EventDetailReadOutcome.failed);
    }

    _settle(
      eventId,
      EventDetailReadOutcome.succeeded,
      carriedOccurrencePolicies: carriedPolicies,
      cacheHoldsOccurrencePolicies: holdsPolicies,
      cacheHolds: held,
      occurrenceIds: datesWritten,
    );
  }

  void _settle(
    String eventId,
    EventDetailReadOutcome outcome, {
    bool carriedOccurrencePolicies = false,
    bool cacheHoldsOccurrencePolicies = false,
    bool cacheHolds = false,
    Set<String> occurrenceIds = const {},
  }) {
    if (_closing) return;
    add(
      EventDetailReadSettled(
        outcome,
        eventId: eventId,
        carriedOccurrencePolicies: carriedOccurrencePolicies,
        cacheHoldsOccurrencePolicies: cacheHoldsOccurrencePolicies,
        cacheHolds: cacheHolds,
        occurrenceIds: occurrenceIds,
      ),
    );
  }

  /// Whether the session is still this cache's user's: `confirmSession`
  /// said yes, or there is none to ask. A no is logged.
  Future<bool> _confirmed() => sessionConfirmed(
    _confirmSession,
    logger: _logger,
    stopped: 'Event detail read stopped',
  );

  /// Forgets [eventId], which a 404 answered for, unless the cache was
  /// written since [lastWrite] was read, and says which of the two the 404
  /// was. [ticket] is the one taken with [lastWrite], before the request.
  Future<EventDetailReadOutcome> _forget(
    String eventId,
    int? lastWrite,
    int? ticket,
  ) async {
    try {
      // Even with nothing cached when the read went out, so the 404 is kept
      // against a 200 that was read before it (#589).
      if (ticket != null &&
          await _repository.forgetEvent(
            eventId,
            lastWrite: lastWrite,
            ticket: ticket,
          )) {
        return EventDetailReadOutcome.notFound;
      }
      // Declined, or nothing was cached to forget. A write since the request
      // went out names a new last write, and is newer than the 404. One that
      // isn't, for an event the sync queue owns say, leaves the 404 standing.
      return await _repository.lastWrite(eventId) == lastWrite
          ? EventDetailReadOutcome.notFound
          : EventDetailReadOutcome.overtaken;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Could not forget an event the server no longer serves',
        error: error,
        stackTrace: stackTrace,
      );
      return EventDetailReadOutcome.notFound;
    }
  }

  /// Asks for the viewer's role in [householdId] the first time it is seen,
  /// or [again] whether or not it has been.
  void _lookUpHouseholdRole(String? householdId, {bool again = false}) {
    final lookUp = _householdRole;
    if (lookUp == null || householdId == null || _closing) return;
    final asked = _householdRoleLookups[householdId] ?? 0;
    if (asked > 0 && !again) return;
    _householdRoleLookups[householdId] = asked + 1;
    unawaited(_resolveHouseholdRole(lookUp, householdId, asked + 1));
  }

  Future<void> _resolveHouseholdRole(
    Future<HouseholdRole?> Function(String householdId) lookUp,
    String householdId,
    int lookup,
  ) async {
    final HouseholdRole? role;
    try {
      role = await lookUp(householdId);
    } on Object catch (error, stackTrace) {
      // The household's actions are lost, not the event.
      _logger.warn(
        'Event detail household role lookup failed',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    if (_closing || _householdRoleLookups[householdId] != lookup) return;
    add(EventDetailHouseholdRoleResolved(householdId, role));
  }

  void _emitDerived(Emitter<EventDetailState> emit) => emit(_derive());

  /// The class doc's table, row by row.
  EventDetailState _derive() {
    if (_outcome == EventDetailReadOutcome.notFound) {
      return const EventDetailNotFound();
    }

    final detail = _detail;
    if (detail != null) return _ready(detail);
    // The forget's own null, or nothing newer yet.
    if (_outcome == EventDetailReadOutcome.forgetting) {
      return const EventDetailNotFound();
    }

    if (_writePending) return _waiting();
    if (_reading) return _userRead ? _error() : _waiting();
    if (_cacheFailed || _outcome == EventDetailReadOutcome.failed) {
      return _error();
    }
    if (!_cacheAnswered) return _waiting();
    return const EventDetailNotFound();
  }

  /// Loading while an answer can still arrive, and an error once the cache
  /// that would deliver it has ended.
  EventDetailState _waiting() =>
      _cacheEnded ? _error() : const EventDetailLoading();

  EventDetailError _error() =>
      EventDetailError(refreshing: _refreshing, canRetry: _canRetry);

  EventDetailReady _ready(EventDetail detail) {
    final event = detail.snapshot.event;
    final householdId = event.householdId;
    final householdRole = householdId == null
        ? null
        : _householdRoles[householdId];
    return EventDetailReady(
      detail: detail,
      householdName: householdId == null ? null : _householdNames[householdId],
      actions: eventActionsFor(
        event,
        eventRole: detail.attendance?.role,
        householdRole: householdRole,
      ),
      attendeeReach: attendeeReachFor(
        event,
        eventRole: detail.attendance?.role,
        householdRole: householdRole,
      ),
      // Nobody is invited to an event that takes no more writes, as nobody
      // was added to one (#510). The server has no such guard, so an invite
      // sent to a cancelled or archived event would seat whoever accepted
      // it. Listing them follows the role alone: what is open can still be
      // seen and revoked.
      inviteRoles: takesDateWrites(event)
          ? eventInviteRolesFor(
              event,
              policy: detail.snapshot.policy,
              eventRole: detail.attendance?.role,
              householdRole: householdRole,
            )
          : const <EventRole>[],
      listsInvites: canListEventInvites(
        event,
        eventRole: detail.attendance?.role,
        householdRole: householdRole,
      ),
      refreshing: _refreshing,
      // A 404's forget is still the read: until it ends, the screen can't
      // tell a gone event from one a newer write kept (#506).
      reading: _reading || _outcome == EventDetailReadOutcome.forgetting,
      occurrencesArriving: _occurrencesArriving,
      occurrencePoliciesArriving: _occurrencePoliciesArriving,
      occurrencePoliciesArrivingAfterFailure:
          _occurrencePoliciesArriving && _arrivingAfterFailure,
      occurrencePoliciesWithheld: _occurrencePoliciesWithheld,
      refreshFailed: _outcome == EventDetailReadOutcome.failed,
      canRetry: _canRetry,
    );
  }

  @override
  Future<void> close() async {
    _closing = true;
    await _cache.cancel();
    await _householdUpdates?.cancel();
    return super.close();
  }
}
