import 'dart:async';

import 'package:analytics/analytics.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/event_actions_bloc.dart';
import 'package:events/src/bloc/event_actions_event.dart';
import 'package:events/src/bloc/event_actions_state.dart';
import 'package:events/src/bloc/event_check_ins_bloc.dart';
import 'package:events/src/bloc/event_check_ins_event.dart';
import 'package:events/src/bloc/event_check_ins_state.dart';
import 'package:events/src/bloc/event_detail_bloc.dart';
import 'package:events/src/bloc/event_detail_event.dart';
import 'package:events/src/bloc/event_detail_state.dart';
import 'package:events/src/detail/event_actions.dart';
import 'package:events/src/detail/event_check_in_outcome.dart';
import 'package:events/src/detail/event_check_in_rules.dart';
import 'package:events/src/detail/event_date_actions.dart';
import 'package:events/src/detail/event_date_outcome.dart';
import 'package:events/src/detail/event_detail_write.dart';
import 'package:events/src/detail/event_live_date.dart';
import 'package:events/src/detail/event_status_now.dart';
import 'package:events/src/widgets/check_in_people_popup.dart';
import 'package:events/src/widgets/check_in_section.dart';
import 'package:events/src/widgets/confirm_dialog.dart';
import 'package:events/src/widgets/event_date_dialogs.dart';
import 'package:events/src/widgets/event_date_poll.dart' show PollRetryButton;
import 'package:events/src/widgets/event_detail_sections.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:events/src/widgets/event_outside_lines.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One date of an event, on a page of its own (#1302): when and where it is
/// and whether it is live, the viewer's check-in, and who's here.
///
/// The event comes from the cache, as on the event's screen, and is read
/// from the server once as the page opens. Who's here is read online once the
/// event shows the date, and never cached. An event made on this device that
/// isn't on the server yet has neither, and the page says so.
///
/// ## What it offers
///
/// - Open, End or Reopen, whichever fits the date (`dateActionsFor`), to
///   whoever may change the event's dates.
/// - *Check me in*, to an attendee, while the date may take it
///   (`mayCheckIn`). Outside that the page says why, as far as it can tell:
///   the server's own hours before the start aren't known here, so a
///   check-in can still be refused as too early, and the refusal says when
///   it opens. Nothing is said of the viewer's check-in until the whole list
///   has been read: part of it can't say they aren't on it.
/// - *Check someone in*, and *Undo* on each row, to a host, a co-host and an
///   organizer (`runsCheckIn`).
///
/// Opening, ending and undoing ask first. A write is checked again as its
/// dialog closes, and once more when the session is confirmed (#1502), and one
/// the date no longer takes is dropped, with a banner saying so. Every write
/// needs a connection, so offline the controls stay in place, disabled.
///
/// ## Reading again
///
/// The page doesn't poll. Both reads run again on a pull or the refresh
/// button, and as the date's `endsAt` passes, since a date ends by itself
/// with no word from the server. The event is read again after every write
/// that reached the server, and the list after every check-in and undo that
/// did (`EventCheckInsBloc`). Only a read the viewer asked for is
/// narrated over the page: the banner would move the list under a host who
/// has scrolled it.
///
/// ## Outcomes
///
/// How the last write went is said in the page's footer, on screen and heard
/// wherever the list is scrolled, until dismissed or replaced. Focus on a
/// control the write takes away goes to its Dismiss, and from a Dismiss that
/// is pressed to the page's title. A check-in the viewer walks away from
/// still lands, and the event is read again after it, as after a date write
/// they walk away from. A check-in that then fails is said in a SnackBar
/// (#464), with its reason while the page is still on its way out, whichever
/// of several ends last.
///
/// Decoupled from DI like the other screens: the caller resolves the
/// [repository] and the per-server clients, and leaves the page in
/// [onLeave].
class EventDateScreen extends StatelessWidget {
  const EventDateScreen({
    required this.eventId,
    required this.occurrenceId,
    required this.repository,
    required this.remote,
    required this.checkIns,
    required this.session,
    required this.analytics,
    required this.onLeave,
    this.viewerUserId,
    this.confirmSession,
    this.householdRole,
    this.now,
    super.key,
  });

  /// Key on the refresh button in the app bar.
  static const Key refreshKey = Key('event_date.refresh');

  /// Key on the retry of the event's failed read, in its banner over the
  /// page or in the page's place.
  static const Key retryKey = Key('event_date.retry');

  /// Key on what shows in place of the page for a date the event no longer
  /// holds.
  static const Key goneKey = Key('event_date.gone');

  /// Key on what shows in place of the page for an event that is gone.
  static const Key notFoundKey = Key('event_date.not_found');

  /// Key on Open, End or Reopen.
  static Key actionKey(EventAction action) =>
      Key('event_date.action_${action.name}');

  /// Key on *Check me in*.
  static const Key checkInKey = Key('event_date.check_in');

  /// Key on the line about the viewer's own check-in, in the button's place.
  static const Key checkInNoteKey = Key('event_date.check_in_note');

  /// Key on the who's here section.
  static const Key whosHereKey = Key('event_date.whos_here');

  /// Key on the retry of a read of who's here that failed.
  static const Key whosHereRetryKey = Key('event_date.whos_here_retry');

  /// Key on *Check someone in*.
  static const Key checkInSomeoneKey = Key('event_date.check_in_someone');

  /// Key on the row of the person with the attendee id [attendeeId], in the
  /// pop-up to check someone in from.
  static Key personKey(String attendeeId) =>
      Key('event_date.person_$attendeeId');

  /// Key on the row of who's here for the attendee [attendeeId].
  static Key checkInRowKey(String attendeeId) =>
      Key('event_date.row_$attendeeId');

  /// Key on the *Undo* of the check-in [checkInId].
  static Key undoKey(String checkInId) => Key('event_date.undo_$checkInId');

  /// Key on *Undo check-in* in the dialog that asks first.
  static const Key undoConfirmKey = Key('event_date.undo_confirm');

  /// Key on the banner saying how the last write went.
  static const Key outcomeKey = Key('event_date.outcome');

  /// Key on that banner's Dismiss.
  static const Key dismissKey = Key('event_date.dismiss');

  /// The event whose date is shown.
  final String eventId;

  /// The date shown.
  final String occurrenceId;

  /// The user-session event repository the event is read from, and each
  /// read's and date write's answer written to.
  final EventRepository repository;

  /// The per-server event client.
  final EventRemoteDataSource remote;

  /// The per-server client who's here is read and changed through.
  final EventCheckInRemoteDataSource checkIns;

  /// The user session this page was opened in, from the same container as
  /// [repository], [remote] and [checkIns]. A check-in that settles after
  /// the page is gone is said only while it is live (#694).
  final SessionLease session;

  /// Records the date writes, as the event's screen does.
  final AnalyticsRecorder analytics;

  /// Leaves the page, with its context, from the way back where the date is
  /// gone. The feature package doesn't know the route table.
  final void Function(BuildContext context) onLeave;

  /// Answers the signed-in user, by whom their own check-in is known where
  /// the cache holds no attendance of theirs. Asked as the page builds: a
  /// link can open it before the session has named anybody.
  final String? Function()? viewerUserId;

  /// Whether the session is still the user [repository] belongs to, asked
  /// before each read and write (#432). Null, as on native, is always yes.
  final Future<bool> Function()? confirmSession;

  /// The viewer's role in a household, for what they may do to its events
  /// without attending. Null, or a lookup that fails, gives household roles
  /// no say.
  final Future<HouseholdRole?> Function(String householdId)? householdRole;

  /// The time of day. Null reads the clock.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => _EventDateBlocs(
    // A new date is new reads, of a page of its own.
    key: ValueKey<(String, String)>((eventId, occurrenceId)),
    screen: this,
  );
}

/// Holds the page's blocs, so a write the viewer walks away from still
/// lands, and says how a check-in ended that did (#464).
class _EventDateBlocs extends StatefulWidget {
  const _EventDateBlocs({required this.screen, super.key});

  final EventDateScreen screen;

  @override
  State<_EventDateBlocs> createState() => _EventDateBlocsState();
}

class _EventDateBlocsState extends State<_EventDateBlocs> {
  late final EventDetailBloc _detail;
  late final EventActionsBloc _actions;
  late final EventCheckInsBloc _checkIns;

  late final StreamSubscription<EventDetailState> _detailStates;

  /// These two outlive the page while a write of theirs is out: see
  /// [dispose].
  late final StreamSubscription<EventActionsState> _actionStates;
  late final StreamSubscription<EventCheckInsState> _checkInStates;

  /// Whether who's here has been asked for.
  bool _listAsked = false;

  /// The check-in outcome last heard.
  CheckInOutcome? _heard;

  /// The date write's outcome last heard.
  EventActionOutcome? _heardAction;

  /// The last read of the event asked for, once it has started.
  Future<void> _eventRead = Future.value();

  /// Whether the page has gone.
  bool _left = false;

  /// Whether a check-in or an undo that ended since [_left] didn't go
  /// through, whichever ended last.
  bool _lateFailure = false;

  /// The lease the page had when the blocs were made: [dispose] can't trust
  /// a later build's.
  late final SessionLease _session;

  late final SessionMessenger _messenger = SessionMessenger(
    sessionIsLive: () => _session.isLive,
    sessionEnded: () => _session.ended,
  );
  late EventsLocalizations _l10n;

  @override
  void initState() {
    super.initState();
    final screen = widget.screen;
    _session = screen.session;
    _detail = EventDetailBloc(
      eventId: screen.eventId,
      repository: screen.repository,
      remote: screen.remote,
      confirmSession: screen.confirmSession,
      householdRole: screen.householdRole,
    );
    _actions = EventActionsBloc(
      repository: screen.repository,
      remote: screen.remote,
      analytics: screen.analytics,
      confirmSession: screen.confirmSession,
    );
    _checkIns = EventCheckInsBloc(
      eventId:
          screen.repository.reconciledEventId(screen.eventId) ?? screen.eventId,
      occurrenceId: screen.occurrenceId,
      remote: screen.checkIns,
      confirmSession: screen.confirmSession,
    );
    _detailStates = _detail.stream.listen(_onDetail);
    _actionStates = _actions.stream.listen(_onActions);
    _checkInStates = _checkIns.stream.listen(_onCheckIns);
  }

  /// Reads who's here once the event shows the date. An event only this
  /// device holds never asks: the server has never heard of it, and would
  /// answer that the date is gone.
  void _onDetail(EventDetailState state) {
    if (_listAsked ||
        state is! EventDetailReady ||
        state.detail.snapshot.event.isLocalOnly ||
        _dateOf(state, widget.screen.occurrenceId) == null) {
      return;
    }
    _listAsked = true;
    _checkIns.add(const CheckInsLoadRequested());
  }

  /// Reads the event again after a date write that ended once the page had
  /// gone, for the event's screen, which may have read it before the write
  /// landed, or not at all. While the page is here, that is its own to ask
  /// for.
  void _onActions(EventActionsState state) {
    final outcome = state.outcome;
    final heard = _heardAction;
    _heardAction = outcome;
    if (!_left || outcome == null || identical(outcome, heard)) return;
    if (_rereadsOnceLeft(outcome)) unawaited(_readEventAgain());
  }

  /// Reads the event again after a check-in or an undo that reached the
  /// server, whether or not the page is still here: a first check-in makes
  /// the date live. Once the page has gone, keeps that one failed, to be
  /// said when the last of them has settled.
  void _onCheckIns(EventCheckInsState state) {
    final outcome = state.outcome;
    final heard = _heard;
    _heard = outcome;
    if (outcome == null || identical(outcome, heard)) return;
    if (outcome.rereadsEvent) unawaited(_readEventAgain());
    if (_left && outcome.result != EventActionResult.done) _lateFailure = true;
  }

  /// Reads the event again, after any read asked for before this one.
  /// [asked] says whether the viewer asked for it, and so is told.
  Future<void> _readEventAgain({bool asked = false}) =>
      _eventRead = _askEventAgain(asked: asked);

  /// Asks for the read once no read of the event is running and no date
  /// write is out: a read that began before what this answers to would show
  /// the event as it was, and one that lands after a write's answer would
  /// put it back (#589). Completes once the read has started, after which it
  /// reaches the cache even if the bloc closes.
  Future<void> _askEventAgain({required bool asked}) async {
    await readEnded(_detail);
    // Another ask can start a read while this one waits for the write, and
    // the bloc would drop this one's.
    while (_actions.state.busy && !_actions.isClosed) {
      await _actions.stream.firstWhere(
        (state) => !state.busy,
        orElse: () => _actions.state,
      );
      await readEnded(_detail);
    }
    if (_detail.isClosed || !_canRetry(_detail.state)) return;
    final started = _detail.stream.firstWhere(
      _reading,
      orElse: () => _detail.state,
    );
    _detail.add(
      asked
          ? const EventDetailRetryRequested()
          : const EventDetailRereadRequested(),
    );
    await started;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger.attach(context);
    _l10n = EventsLocalizations.of(context);
  }

  @override
  void dispose() {
    _left = true;
    unawaited(_detailStates.cancel());
    // A date write says nothing once the page has gone: the event is read
    // again after it, and its screen shows the date as it stands.
    final dateWritten = closeWhenSettled<EventActionsState>(
      current: _actions.state,
      states: _actions.stream,
      underWay: (state) => state.busy,
      outcomeOf: (_) => null,
      say: _messenger.say,
      close: () async {
        unawaited(_actionStates.cancel());
        await _actions.close();
      },
    );
    final checkedIn = closeWhenSettled<EventCheckInsState>(
      current: _checkIns.state,
      states: _checkIns.stream,
      underWay: (state) => state.busy.isNotEmpty,
      // Nothing where they all went through, as the viewer expects.
      outcomeOf: (_) => _lateFailure ? _l10n.eventsCheckInLate : null,
      say: _messenger.say,
      close: () async {
        unawaited(_checkInStates.cancel());
        await _checkIns.close();
      },
    );
    unawaited(_closeDetail(dateWritten, checkedIn));
    super.dispose();
  }

  /// Closes the event once every write has settled, and the read the last of
  /// them asked for has started: the event's screen shows what it writes to
  /// the cache.
  Future<void> _closeDetail(
    Future<void> dateWritten,
    Future<void> checkedIn,
  ) async {
    await dateWritten;
    await checkedIn;
    await _eventRead;
    await _detail.close();
  }

  @override
  Widget build(BuildContext context) => MultiBlocProvider(
    providers: [
      BlocProvider<EventDetailBloc>.value(value: _detail),
      BlocProvider<EventActionsBloc>.value(value: _actions),
      BlocProvider<EventCheckInsBloc>.value(value: _checkIns),
    ],
    child: _EventDateView(
      occurrenceId: widget.screen.occurrenceId,
      viewerUserId: widget.screen.viewerUserId,
      now: widget.screen.now ?? DateTime.now,
      onLeave: widget.screen.onLeave,
      readEventAgain: _readEventAgain,
      say: _messenger.say,
    ),
  );
}

/// Whether the event is read again after a date write that ended in [outcome]
/// with the page gone or going: every one that reached the server, or may
/// have. A page that is still here says a failure may not have been saved and
/// leaves the next step to the viewer. Nothing says it once it has gone, so
/// the event's screen has to show it.
bool _rereadsOnceLeft(EventActionOutcome outcome) =>
    outcome.rereads || outcome.error != null;

/// The date [id] as [state] shows it, or null where it doesn't.
EventOccurrence? _dateOf(EventDetailState state, String id) =>
    state is EventDetailReady
    ? state.detail.snapshot.occurrences.where((o) => o.id == id).firstOrNull
    : null;

/// Whether a retry of [state]'s read would read anything.
bool _canRetry(EventDetailState state) => switch (state) {
  EventDetailReady(:final canRetry) => canRetry,
  EventDetailError(:final canRetry) => canRetry,
  EventDetailLoading() || EventDetailNotFound() => false,
};

/// Whether [state] says a read of the event is running.
bool _reading(EventDetailState state) => switch (state) {
  EventDetailReady(:final reading) => reading,
  EventDetailError(:final refreshing) => refreshing,
  EventDetailLoading() => true,
  EventDetailNotFound() => false,
};

/// Which bloc's outcome the footer shows: the one that came last.
enum _Said { date, checkIn }

class _EventDateView extends StatefulWidget {
  const _EventDateView({
    required this.occurrenceId,
    required this.viewerUserId,
    required this.now,
    required this.onLeave,
    required this.readEventAgain,
    required this.say,
  });

  final String occurrenceId;
  final String? Function()? viewerUserId;
  final DateTime Function() now;
  final void Function(BuildContext context) onLeave;

  /// Reads the event again, once nothing that is out can put it back, and
  /// completes as that read starts. `asked` has the page say it is running,
  /// for a read the viewer asked for.
  final Future<void> Function({bool asked}) readEventAgain;

  /// Says a message over whatever page the viewer went to.
  final void Function(String? message) say;

  @override
  State<_EventDateView> createState() => _EventDateViewState();
}

class _EventDateViewState extends State<_EventDateView>
    with BgeOutcomeFocus<_EventDateView> {
  /// The longest [_timer] waits before it is set again: a browser fires a
  /// timeout longer than about 24.8 days at once.
  static const _maxWait = Duration(days: 1);

  /// Fires when the page next moves on with the clock, if it will.
  Timer? _timer;

  /// The `endsAt` both reads last ran again for, so a server whose clock is
  /// behind this one's isn't asked over and over.
  DateTime? _readAtEnd;

  /// Whether the event has shown the date yet.
  bool _dateSeen = false;

  /// Whether a refresh the viewer asked for is running.
  bool _refreshing = false;

  _Said _said = _Said.checkIn;

  /// Whether focus was sent to the title because its control went before the
  /// outcome that took it away was in: it goes on to that outcome's Dismiss.
  bool _awaitingOutcome = false;

  EventDetailBloc get _detail => context.read<EventDetailBloc>();
  EventActionsBloc get _actions => context.read<EventActionsBloc>();
  EventCheckInsBloc get _checkIns => context.read<EventCheckInsBloc>();

  @override
  String get focusLabel => 'EventDateScreen';

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Sets [_timer] for the date's next boundary: its start or end, an edge
  /// of its window to open, or the end of a live one.
  void _arm() {
    _timer?.cancel();
    _timer = null;
    final state = _detail.state;
    final date = _dateOf(state, widget.occurrenceId);
    if (state is! EventDetailReady || date == null) return;

    final now = widget.now();
    final next = nextDetailBoundary(
      state.detail.snapshot.event,
      [date],
      now: now,
    );
    if (next == null) return;
    // Never negative: the boundary lies after now.
    final wait = next.difference(now);
    _timer = Timer(wait < _maxWait ? wait : _maxWait, _tick);
  }

  void _tick() {
    _arm();
    // The controls can go with the boundary.
    _keepFocus();
    // The page reads the clock again as it builds.
    setState(() {});
    _readOnceEnded();
  }

  /// Reads both again where a live date's `endsAt` has passed, once for each
  /// `endsAt`. One already past as the page first shows the date needs no
  /// more than the reads the page opens with.
  void _readOnceEnded() {
    final date = _dateOf(_detail.state, widget.occurrenceId);
    if (date == null) return;
    final opening = !_dateSeen;
    _dateSeen = true;
    final endsAt = date.endsAt;
    if (endsAt == null ||
        endsAt == _readAtEnd ||
        date.liveState != OccurrenceLiveState.live ||
        widget.now().isBefore(endsAt)) {
      return;
    }
    _readAtEnd = endsAt;
    if (opening) return;
    unawaited(widget.readEventAgain());
    _checkIns.add(const CheckInsLoadRequested());
  }

  /// Reads both again, as the viewer asked, and completes when both have.
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final detail = _detail;
    final checkIns = _checkIns;
    // Listened for before either is asked: the streams replay nothing.
    final listRead = checkIns.stream.firstWhere(
      (state) => !state.reading,
      orElse: () => checkIns.state,
    );
    checkIns.add(const CheckInsLoadRequested());
    await widget.readEventAgain(asked: true);
    if (_reading(detail.state)) {
      await detail.stream.firstWhere(
        (state) => !_reading(state),
        orElse: () => detail.state,
      );
    }
    await listRead;
    if (mounted) setState(() => _refreshing = false);
  }

  /// Whether focus is on one of the page's controls, or on the retry of who's
  /// here.
  bool get _onControl {
    final control = FocusManager.instance.primaryFocus?.context;
    return control != null &&
        control.mounted &&
        (control.findAncestorWidgetOfExactType<DateActionButton>() != null ||
            control.findAncestorWidgetOfExactType<PollRetryButton>() != null) &&
        // Not a pop-up's, or another page's, over this one.
        control.findAncestorStateOfType<_EventDateViewState>() == this;
  }

  /// Hands focus on a control the state just heard may take away to the
  /// outcome's Dismiss, or to the title where no outcome shows. Called
  /// before the frame that takes it away. A control that stays keeps it.
  void _keepFocus() {
    if (!_onControl) return;
    handFocusOnAfterFrame(
      context,
      to: () {
        if (nodeIsBuilt(dismissFocus)) return dismissFocus;
        if (!nodeIsBuilt(headingFocus)) return null;
        _awaitingOutcome =
            _actions.state.busy || _checkIns.state.busy.isNotEmpty;
        return headingFocus;
      },
    );
  }

  /// Takes focus from the title, where [_keepFocus] put it to wait, to the
  /// Dismiss of the outcome just heard.
  void _followOutcome() {
    if (!_awaitingOutcome) return;
    _awaitingOutcome = false;
    if (!headingFocus.hasPrimaryFocus) return;
    handFocusOnAfterFrame(
      context,
      untouched: headingFocus,
      to: () => nodeIsBuilt(dismissFocus) ? dismissFocus : null,
    );
  }

  void _onDetail(BuildContext context, EventDetailState state) {
    _keepFocus();
    _arm();
    // The timer waits only for an end still to come.
    _readOnceEnded();
  }

  void _onAction(BuildContext context, EventActionsState state) {
    _keepFocus();
    final outcome = state.outcome;
    if (outcome == null) return;
    setState(() => _said = _Said.date);
    _followOutcome();
    // Popped or removed, and mounted only for its exit.
    final leaving = ModalRoute.isActiveOf(context) == false;
    if (leaving ? _rereadsOnceLeft(outcome) : outcome.rereads) {
      unawaited(widget.readEventAgain());
    }
  }

  void _onCheckIns(EventCheckInsState before, EventCheckInsState state) {
    _keepFocus();
    // The date may have gone, which only the event's read can show.
    if (state.load == CheckInsLoad.gone && before.load != CheckInsLoad.gone) {
      unawaited(widget.readEventAgain());
    }
    final outcome = state.outcome;
    if (outcome == null || outcome == before.outcome) return;
    // Popped or removed, and mounted only for its exit: said as it would be
    // once the page had gone (#464).
    if (ModalRoute.isActiveOf(context) == false) {
      widget.say(switch (outcome.result) {
        EventActionResult.done => null,
        // Its answer was lost, and there is no list here to look at.
        EventActionResult.failed => EventsLocalizations.of(
          context,
        ).eventsCheckInLate,
        _ => checkInOutcomeMessage(context, outcome, now: widget.now()),
      });
      return;
    }
    setState(() => _said = _Said.checkIn);
    _followOutcome();
  }

  /// The check-ins as [_onCheckIns] last heard them.
  late EventCheckInsState _heard = _checkIns.state;

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      BlocListener<EventDetailBloc, EventDetailState>(listener: _onDetail),
      BlocListener<EventActionsBloc, EventActionsState>(
        listenWhen: (before, state) => before.outcome != state.outcome,
        listener: _onAction,
      ),
      BlocListener<EventCheckInsBloc, EventCheckInsState>(
        listener: (_, state) {
          final before = _heard;
          _heard = state;
          _onCheckIns(before, state);
        },
      ),
    ],
    child: Builder(
      builder: (context) => _page(
        context,
        context.watch<EventDetailBloc>().state,
        context.watch<EventActionsBloc>().state,
        context.watch<EventCheckInsBloc>().state,
      ),
    ),
  );

  Widget _page(
    BuildContext context,
    EventDetailState state,
    EventActionsState actions,
    EventCheckInsState checkIns,
  ) {
    final l10n = EventsLocalizations.of(context);
    final date = _dateOf(state, widget.occurrenceId);
    if (state is EventDetailReady && date != null) {
      return _ready(context, state, date, actions, checkIns);
    }

    return BgePage(
      title: Text(l10n.eventDateScreenTitle),
      width: BgePageWidth.pane,
      centerVertically: true,
      child: switch (state) {
        EventDetailNotFound() => BgeEmptyState(
          key: EventDateScreen.notFoundKey,
          title: l10n.eventsDetailNotFoundTitle,
          body: l10n.eventsDetailNotFoundBody,
        ),
        EventDetailError(canRetry: true) ||
        EventDetailReady(refreshFailed: true, canRetry: true) => BgeErrorState(
          icon: Icons.error_outline,
          title: l10n.eventsDetailError,
          body: l10n.eventsDetailErrorBody,
          retryKey: EventDateScreen.retryKey,
          retryLabel: l10n.eventsRefreshRetry,
          retryProgressLabel: l10n.eventsRefreshInProgress,
          retrying: _reading(state),
          onRetry: () => _detail.add(const EventDetailRetryRequested()),
        ),
        EventDetailError() => BgeInlineBanner(
          tone: BgeBannerTone.error,
          message: l10n.eventsDetailError,
        ),
        // A link or a notice can name a date this device hasn't read yet,
        // so it is gone only once the read has ended without it, and not
        // while the date it brought is on its way through the cache.
        EventDetailReady(reading: false, :final occurrencesArriving)
            when !occurrencesArriving.contains(widget.occurrenceId) =>
          BgeEmptyState(
            key: EventDateScreen.goneKey,
            title: l10n.eventsDateGone,
            // The app bar's back button does the same. This one is here
            // because leaving is all there is to do.
            action: FilledButton(
              onPressed: () => widget.onLeave(context),
              child: Text(l10n.eventsOfferBack),
            ),
          ),
        EventDetailLoading() || EventDetailReady() => BgeLoadingState(
          label: l10n.eventsDetailLoading,
        ),
      },
    );
  }

  Widget _ready(
    BuildContext context,
    EventDetailReady state,
    EventOccurrence date,
    EventActionsState actions,
    EventCheckInsState checkIns,
  ) {
    final l10n = EventsLocalizations.of(context);
    final now = widget.now();
    final event = state.detail.snapshot.event;
    final takesWrites = takesDateWrites(event);
    final runs = takesWrites && runsCheckIn(state.detail.attendance?.role);
    final others =
        runs &&
        mayCheckIn(
          date,
          self: false,
          status: EventParticipationStatus.unknown,
          now: now,
        );
    final mine = _mine(context, state, date, checkIns, takesWrites, now);
    final action = dateActionsFor(event, date, state.actions, now: now)
        .intersection(const {
          EventAction.openDate,
          EventAction.endLiveDate,
          EventAction.reopenDate,
        })
        .firstOrNull;
    final rows = checkIns.rows ?? const <EventCheckIn>[];
    final here = {for (final row in rows) row.attendeeId};

    return BgePage.slivers(
      // Takes the focus a dismissed outcome had, and Tab skips it.
      title: Focus(
        focusNode: headingFocus,
        child: Text(l10n.eventDateScreenTitle),
      ),
      width: BgePageWidth.pane,
      semanticChildCount: checkIns.rows?.length,
      // Neither read has a server to ask about an event only this device
      // holds.
      onRefresh: event.isLocalOnly ? null : _refresh,
      actions: [
        if (!event.isLocalOnly)
          BgeRefreshButton(
            buttonKey: EventDateScreen.refreshKey,
            label: l10n.eventDateRefresh,
            inProgressLabel: l10n.eventsRefreshInProgress,
            refreshing: _refreshing,
            onPressed: () => unawaited(_refresh()),
          ),
      ],
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.refreshFailed || state.refreshing) ...[
            BgeRefreshBanner(
              retryKey: EventDateScreen.retryKey,
              failedMessage: l10n.eventsDetailRefreshFailed,
              inProgressLabel: l10n.eventsRefreshInProgress,
              retryLabel: l10n.eventsRefreshRetry,
              refreshing: state.refreshing,
              // After any read that is running, which nothing narrates, so
              // a press is never lost to it.
              onRetry: state.canRetry && !actions.busy
                  ? () => unawaited(widget.readEventAgain(asked: true))
                  : null,
            ),
            const BgeGap.lg(),
          ],
        ],
      ),
      // On every build, an empty box with nothing to say, so the page keeps
      // one shape. Under the list, not over it: a host undoing the fortieth
      // check-in would otherwise lose their place (#457).
      footer: _outcome(context, actions, checkIns, now),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DateHeader(event: event, date: date, now: now),
              if (action != null) ...[
                const BgeGap.md(),
                Align(
                  // By the action, so End never takes the place, and the
                  // focus, of an Open that has gone (#741).
                  key: ValueKey<EventAction>(action),
                  alignment: AlignmentDirectional.centerStart,
                  child: DateActionButton(
                    buttonKey: EventDateScreen.actionKey(action),
                    label: switch (action) {
                      EventAction.openDate => l10n.eventsDateOpen,
                      EventAction.endLiveDate => l10n.eventsDateEnd,
                      _ => l10n.eventsDateReopen,
                    },
                    style: action == EventAction.endLiveDate
                        ? DateActionStyle.destructive
                        : DateActionStyle.secondary,
                    // The page's only date writes, so one that is out is
                    // this button's.
                    busy: actions.busy,
                    busyLabel: l10n.eventDateInProgress,
                    // Not while a read runs, whose answer landing after the
                    // write would put the date back as it was (#589).
                    enabled: !state.reading && !actions.busy,
                    onPressed: () => unawaited(_changeDate(action, date)),
                  ),
                ),
              ],
              if (mine != null) ...[
                const BgeGap.md(),
                // It keeps its place, and its focus, as the button over it
                // comes or goes.
                KeyedSubtree(key: const ValueKey('mine'), child: mine),
              ],
              const BgeGap.xl(),
            ],
          ),
        ),
        WhosHereSection(
          state: checkIns,
          notSynced: event.isLocalOnly,
          now: now,
          onRetry: () => _checkIns.add(const CheckInsLoadRequested()),
          // Of the writes that are out, the ones for people not on
          // the list yet.
          checkingSomeoneIn: checkIns.busy.difference({
            EventCheckInsState.self,
            ...here,
          }).isNotEmpty,
          onCheckInSomeone: others ? () => unawaited(_checkSomeoneIn()) : null,
          onUndo: runs && mayUndoCheckIn(date, now)
              ? (row) => unawaited(_undo(row))
              : null,
        ),
      ],
    );
  }

  /// Whether [row] is the viewer's own check-in.
  bool _isMine(EventCheckIn row, EventAttendee? me) {
    if (row.attendeeId == me?.id) return true;
    final viewer = widget.viewerUserId?.call();
    return viewer != null && row.attendee?.userId == viewer;
  }

  /// The viewer's own check-in: that they are here, the button, or why there
  /// is none. Null with nothing to say: the list isn't known yet, or the
  /// viewer isn't on the event, or the date takes no check-in and says so
  /// itself, as an ended one does.
  Widget? _mine(
    BuildContext context,
    EventDetailReady state,
    EventOccurrence date,
    EventCheckInsState checkIns,
    bool takesWrites,
    DateTime now,
  ) {
    final rows = checkIns.rows;
    if (rows == null) return null;

    final l10n = EventsLocalizations.of(context);
    final me = state.detail.attendance;
    final own = rows.where((row) => _isMine(row, me)).firstOrNull;
    if (own != null) {
      return _MineNote(
        l10n.eventsCheckInMineSince(
          eventMomentLabel(context, own.checkedInAt, day: now, now: now),
        ),
        icon: Icons.check_circle_outline,
      );
    }
    if (me == null ||
        !takesWrites ||
        date.status != OccurrenceStatus.confirmed) {
      return null;
    }

    final busy = checkIns.busy.contains(EventCheckInsState.self);
    if (busy || mayCheckIn(date, self: true, status: me.status, now: now)) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: DateActionButton(
          buttonKey: EventDateScreen.checkInKey,
          style: DateActionStyle.primary,
          label: l10n.eventsCheckInMine,
          busyLabel: l10n.eventsCheckInMineInProgress,
          busy: busy,
          icon: Icons.how_to_reg_outlined,
          onPressed: _checkMeIn,
        ),
      );
    }
    // Only their answer keeps it from them.
    if (mayCheckIn(
      date,
      self: true,
      status: EventParticipationStatus.attending,
      now: now,
    )) {
      return _MineNote(l10n.eventsCheckInNotAttending);
    }
    if (liveStateAt(date, now) != OccurrenceLiveState.notOpen) return null;
    final window = openWindowOf(date);
    return _MineNote(
      window == null
          ? l10n.eventsCheckInWaitsForHost
          : now.isBefore(window.opensAt)
          ? l10n.eventsCheckInNotYet
          : l10n.eventsCheckInTooLate,
    );
  }

  /// How the last write went, until dismissed or replaced. Keyed by its
  /// outcome, so one that says what the last said is a new banner, and is
  /// heard as it lands (#723).
  Widget _outcome(
    BuildContext context,
    EventActionsState actions,
    EventCheckInsState checkIns,
    DateTime now,
  ) {
    final (outcome, result, message) = switch (_said) {
      _Said.date => switch (actions.outcome) {
        final outcome? => (
          outcome,
          outcome.result,
          dateOutcomeMessage(context, outcome, now: now),
        ),
        null => (null, null, ''),
      },
      _Said.checkIn => switch (checkIns.outcome) {
        final outcome? => (
          outcome,
          outcome.result,
          checkInOutcomeMessage(context, outcome, now: now),
        ),
        null => (null, null, ''),
      },
    };
    if (result == null) return const SizedBox.shrink();

    return KeyedSubtree(
      key: ObjectKey(outcome),
      child: BgeInlineBanner(
        key: EventDateScreen.outcomeKey,
        tone: switch (result) {
          EventActionResult.done => BgeBannerTone.success,
          EventActionResult.failed => BgeBannerTone.error,
          EventActionResult.gone ||
          EventActionResult.refused ||
          EventActionResult.changed ||
          EventActionResult.partlyDone => BgeBannerTone.warning,
        },
        message: message,
        action: TextButton(
          key: EventDateScreen.dismissKey,
          focusNode: dismissFocus,
          onPressed: _dismiss,
          child: Text(EventsLocalizations.of(context).eventsActionDismiss),
        ),
      ),
    );
  }

  void _dismiss() {
    handDismissFocusOn(
      shows: () => switch (_said) {
        _Said.date => _actions.state.outcome != null,
        _Said.checkIn => _checkIns.state.outcome != null,
      },
    );
    switch (_said) {
      case _Said.date:
        _actions.add(const EventActionOutcomeDismissed());
      case _Said.checkIn:
        _checkIns.add(const CheckInsOutcomeDismissed());
    }
  }

  /// Opens, ends or reopens [date], asking first where [action] asks.
  Future<void> _changeDate(EventAction action, EventOccurrence date) =>
      sendDetailWrite<EventAction>(
        context,
        ask: () {
          final name = eventDateName(context, date, now: widget.now());
          final asked = switch (action) {
            EventAction.openDate => showOpenDateDialog(context, name),
            EventAction.endLiveDate => showEndDateDialog(context, name),
            // Reopening takes nothing back, so it doesn't ask.
            _ => Future.value(true),
          };
          return asked.then((go) => go ? action : null);
        },
        check: (state, action) => checkDateWrite(
          state,
          action: action,
          occurrenceId: date.id,
          now: widget.now,
          request: (shown) => switch (action) {
            EventAction.openDate => EventDateOpenRequested(
              shown.event.id,
              date.id,
            ),
            EventAction.endLiveDate => EventDateEndRequested(
              shown.event.id,
              date.id,
            ),
            _ => EventDateReopenRequested(shown.event.id, date.id),
          },
        ),
      );

  void _checkMeIn() => _sendCheckIn(
    CheckInWrite.checkIn,
    (recheck) => CheckInRequested(recheck: recheck),
    self: true,
    offered: (state, date, now) {
      final me = state.detail.attendance;
      return me != null &&
          mayCheckIn(date, self: true, status: me.status, now: now);
    },
  );

  /// Has a host pick someone from the cached roster, and checks them in.
  Future<void> _checkSomeoneIn() async {
    final state = _detail.state;
    if (state is! EventDetailReady) return;
    final l10n = EventsLocalizations.of(context);
    final picked = await showCheckInPeople(
      context,
      attendees: state.detail.snapshot.attendees,
      checkedIn: {
        for (final row in _checkIns.state.rows ?? const <EventCheckIn>[])
          row.attendeeId,
      },
      viewerAttendeeId: state.detail.attendance?.id,
    );
    if (picked == null || !mounted) return;
    final name = picked.name ?? l10n.eventsCheckInNoName;
    _sendCheckIn(
      CheckInWrite.checkIn,
      (recheck) => CheckInRequested(
        attendeeId: picked.id,
        name: name,
        recheck: recheck,
      ),
      name: name,
      offered: (state, date, now) =>
          runsCheckIn(state.detail.attendance?.role) &&
          mayCheckIn(date, self: false, status: picked.status, now: now),
    );
  }

  /// Asks before [row]'s check-in is undone, naming the person.
  Future<void> _undo(EventCheckIn row) async {
    final l10n = EventsLocalizations.of(context);
    // Mid-sentence in the title.
    final name = row.attendee?.name ?? l10n.eventsAttendeeSomeone;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.eventsCheckInUndoTitle(name),
      body: l10n.eventsCheckInUndoBody,
      keepLabel: l10n.eventsCheckInUndoKeep,
      confirmLabel: l10n.eventsCheckInUndoConfirm,
      destructive: true,
      confirmKey: EventDateScreen.undoConfirmKey,
    );
    if (!confirmed || !mounted) return;
    _sendCheckIn(
      CheckInWrite.undo,
      (recheck) => CheckInUndoRequested(row, recheck: recheck),
      name: row.attendee?.name,
      offered: (state, date, now) =>
          runsCheckIn(state.detail.attendance?.role) &&
          mayUndoCheckIn(date, now),
    );
  }

  /// Sends what [request] builds where [offered] still says the date takes
  /// it, and otherwise says it wasn't sent ([_checkInDrop]). The bloc asks the
  /// same again through the check [request] is handed, once the write's turn
  /// has come and the session is confirmed (#1502).
  ///
  /// A pop-up can have stood open past the date's end, and a sync can have
  /// changed the event under it. It waits for no read, as a date write does:
  /// nothing of a check-in's answer is cached for one to put back.
  void _sendCheckIn(
    CheckInWrite write,
    EventCheckInsEvent Function(CheckInDropped? Function() recheck) request, {
    required _CheckInOffered offered,
    bool self = false,
    String? name,
  }) {
    // Held, since the second ask can come once the page has gone, and its
    // context with it.
    final detail = _detail;
    if (detail.state is! EventDetailReady) return;
    CheckInDropped? drop() => _checkInDrop(
      detail.state,
      write,
      offered: offered,
      self: self,
      name: name,
    );
    _checkIns.add(drop() ?? request(drop));
  }

  /// The drop to say in place of [write] on [name], or null where [state]
  /// still takes it: `checkDateWrite`'s equal for a check-in, in its order. An
  /// event cancelled or archived says only that it changed, and so does one
  /// the page no longer shows. A role lost, which everybody's check-in but the
  /// viewer's own ([self]) needs, says so in the refusal's words (#722),
  /// though the date ended too. A date gone meanwhile goes on to the server,
  /// whose answer says so.
  CheckInDropped? _checkInDrop(
    EventDetailState state,
    CheckInWrite write, {
    required _CheckInOffered offered,
    required bool self,
    required String? name,
  }) {
    if (state is! EventDetailReady ||
        !takesDateWrites(state.detail.snapshot.event)) {
      return CheckInDropped(write, name: name);
    }
    final date = _dateOf(state, widget.occurrenceId);
    final now = widget.now();
    if (date == null || offered(state, date, now)) return null;
    final roleHolds = self || runsCheckIn(state.detail.attendance?.role);
    return CheckInDropped(
      write,
      name: name,
      reason: roleHolds ? dropReasonOf(date, now) : EventDropReason.notAllowed,
    );
  }
}

/// Whether the viewer is offered a check-in, or its undo, on [date] as [state]
/// shows the event at [now].
typedef _CheckInOffered = bool Function(
  EventDetailReady state,
  EventOccurrence date,
  DateTime now,
);

/// The date's name, its event, when it is, where, and whether it is live.
class _DateHeader extends StatelessWidget {
  const _DateHeader({
    required this.event,
    required this.date,
    required this.now,
  });

  final Event event;
  final EventOccurrence date;
  final DateTime now;

  /// Whether the date is confirmed, unopened and not past its window to open.
  /// The page says that in place of Confirmed. The event's rows don't: every
  /// date still to come would say it.
  bool get _notYetOpen {
    if (date.status != OccurrenceStatus.confirmed ||
        liveStateAt(date, now) != OccurrenceLiveState.notOpen) {
      return false;
    }
    final window = openWindowOf(date);
    return window == null || now.isBefore(window.closesAt);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final theme = Theme.of(context);
    final quiet = eventDetailQuiet(theme);
    final name = eventDateName(context, date, now: now);
    final start = date.startDate;
    final end = date.endDate;
    final when = start == null
        ? l10n.eventsNoDateYet
        : eventWhenLabel(context, start, now: now);
    final place = _present(date.location) ?? _present(event.location);
    final standing = _notYetOpen
        ? l10n.eventsOccurrenceNotYetOpen
        : occurrenceStandingLabel(context, date, now: now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgeHeading(
          name,
          headingLevel: 2,
          style: theme.textTheme.headlineSmall,
        ),
        EventDetailEntry(
          children: [
            // Which event: a notice or a link lands here with no event
            // under it to say.
            Text(event.title, style: quiet),
            // A date with no label is named by its time already.
            if (when != name) Text(when, style: theme.textTheme.bodyLarge),
            if (end != null)
              Text(
                l10n.eventsDetailUntil(
                  eventMomentLabel(context, end, day: start, now: now),
                ),
              ),
            if (standing != null)
              // In words, so the colour of a live one only adds to them.
              Text(
                standing,
                style: isLiveAt(date, now)
                    ? quiet?.copyWith(color: theme.colorScheme.primary)
                    : quiet,
              ),
          ],
        ),
        // Outside the node above: inside it, the link would make all of it
        // the link (#526).
        if (place != null) EventVenueLine(venue: place, style: quiet),
      ],
    );
  }
}

/// A line about the viewer's own check-in, where the button isn't.
class _MineNote extends StatelessWidget {
  const _MineNote(this.text, {this.icon});

  final String text;

  /// Drawn before the words, which say it all, so it has no label.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = this.icon;
    return Row(
      key: EventDateScreen.checkInNoteKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Icon(icon, color: theme.colorScheme.primary),
          const BgeGap.sm(axis: Axis.horizontal),
        ],
        Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
      ],
    );
  }
}

/// [text], or null where there is nothing in it to show.
String? _present(String? text) =>
    text == null || text.trim().isEmpty ? null : text;
