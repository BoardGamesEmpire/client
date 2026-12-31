import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/edit_date_rules_bloc.dart';
import 'package:events/src/bloc/edit_date_rules_event.dart';
import 'package:events/src/bloc/edit_date_rules_state.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:events/src/date_rules/date_rules_form.dart';
import 'package:events/src/detail/event_actions.dart';
import 'package:events/src/detail/event_date_actions.dart';
import 'package:events/src/widgets/event_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart' hide ConnectionState;
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';

/// The page for the rules one date sets for itself (#1010), beneath the
/// event's screen: how games get added for that date, and how a vote on them
/// is decided. Each is the date's own value, or the event's.
///
/// A save is a direct write, as the event's edit is (#500): it goes straight
/// to the server and its answer is cached, so nothing waits in the sync
/// queue, and Save is disabled offline. The page itself opens offline, from
/// the cache. It is shaped like `EditEventScreen` and follows the same rules
/// for its outcomes, its session (#694) and a save the user walks away from
/// (#464).
///
/// ## Opening
///
/// It reads the event once, from the cache's first answer, with the viewer's
/// role on it and, on a household event, in its household. A later change to
/// the cache never fills the form again, so nothing typed is replaced.
///
/// - An event or date this device doesn't hold says so, with a way back.
/// - A viewer to whom the date doesn't offer its rules (`dateActionsFor`:
///   who may change the event's rules, on a proposed or confirmed date that
///   hasn't passed) is told so, with a way back: they can arrive from a
///   link, or after their role or the date changed.
/// - An event whose rules, or whose dates' rules, this device hasn't read
///   gets a note instead of the form. A form built over no read would diff
///   what the viewer typed against nothing, and send every field.
///
/// ## The outcomes
///
/// - A save takes the user off the page, so it says so in a SnackBar, which
///   outlives the route, then calls [onLeave]. A save that changed nothing
///   sent nothing, and says nothing.
/// - A save of an event or date the server no longer has leaves the page
///   without a word: the event's screen, read again, says what is left.
/// - Any other failure keeps the user on the page, in a banner directly
///   above Save, until the next edit takes it down. A refusal on a
///   household's event also reads the households again ([refreshHouseholds],
///   #1559).
///
/// The page holds its bloc, not a `BlocProvider`, so a save the user walks
/// away from still ends. See `EditEventScreen`. An answer with no rules in
/// it is saved with nothing cached, and the event's screen reads again
/// when the page closes (#1010).
///
/// Decoupled from DI like the other screens: the caller resolves the
/// [repository] and the per-server [remote], and leaves the page in
/// [onLeave].
class EditDateRulesScreen extends StatelessWidget {
  const EditDateRulesScreen({
    required this.eventId,
    required this.occurrenceId,
    required this.repository,
    required this.remote,
    required this.session,
    required this.onLeave,
    this.confirmSession,
    this.householdRole,
    this.refreshHouseholds,
    this.now,
    super.key,
  });

  /// Key on Save.
  static const Key saveKey = Key('date_rules.save');

  /// Key on what shows in place of the form for a viewer to whom the date
  /// doesn't offer its rules.
  static const Key notAllowedKey = Key('date_rules.not_allowed');

  /// Key on what shows in place of the form for an event or date this device
  /// doesn't hold.
  static const Key notCachedKey = Key('date_rules.not_cached');

  /// Key on what shows in place of the form when the dates' rules weren't
  /// read.
  static const Key notReadKey = Key('date_rules.not_read');

  /// Key on the banner of a save that failed, above Save.
  static const Key failureKey = Key('date_rules.failure');

  /// Key on the menu of how games get added.
  static const Key gameAdditionKey = Key('date_rules.game_addition');

  /// Key on the menu of the vote threshold.
  static const Key thresholdKey = Key('date_rules.threshold');

  /// Key on the threshold's number.
  static const Key thresholdValueKey = Key('date_rules.threshold_value');

  /// Key on the menu of the quorum.
  static const Key quorumKey = Key('date_rules.quorum');

  /// Key on the quorum's number.
  static const Key quorumValueKey = Key('date_rules.quorum_value');

  /// Key on the voting window's number.
  static const Key windowKey = Key('date_rules.window');

  /// The event whose date is edited.
  final String eventId;

  /// The date whose rules are edited.
  final String occurrenceId;

  /// The user-session event repository the event is read from, and each
  /// saved answer written to.
  final EventRepository repository;

  /// The per-server event client the edit is sent through.
  final EventRemoteDataSource remote;

  /// The user session this page was opened in, from the same container as
  /// [repository] and [remote]. A save that settles after the page is gone
  /// is said only while it is live (#694).
  final SessionLease session;

  /// Whether the session is still the user [repository] belongs to, asked
  /// before an edit goes out (#432). Null, as on native, is always yes.
  final Future<bool> Function()? confirmSession;

  /// The viewer's role in a household, for what they may do to its events
  /// without attending. Asked once, on a household event. Null, or a lookup
  /// that fails, gives household roles no say.
  final Future<HouseholdRole?> Function(String householdId)? householdRole;

  /// Reads the user's households from the server again (#1559). Run where the
  /// server refuses, with a 403, a save on the event of a household, also once
  /// the page is left: the role that granted it may have changed on another
  /// device, and the event's own read doesn't carry it. Null reads nothing.
  final Future<void> Function()? refreshHouseholds;

  /// The time of day, for whether the date has passed. Null reads the clock.
  final DateTime Function()? now;

  /// Leaves the page, with its context: once an edit is saved, when the
  /// event or date is gone, and from the way back where there is no form.
  /// Called once. A confirmation SnackBar is already showing when an edit
  /// was saved, unless it changed nothing. Not called for a save that lands
  /// once the user has left the page (#464). The feature package doesn't
  /// know the route table.
  ///
  /// After a save, or a save that finds the date gone, the one the page had
  /// when its form's bloc was made is the one called: a later build's may
  /// come from the next session (#928).
  final void Function(BuildContext context) onLeave;

  @override
  Widget build(BuildContext context) => _EditDateRulesOpening(
    // A new date is a new read, and a new form.
    key: ValueKey<(String, String)>((eventId, occurrenceId)),
    screen: this,
  );
}

/// What the page opened with: the event as the cache held it, the date, and
/// what the viewer may do to it. The date is null when the event holds none
/// by the id. `allowed` is what the viewer's roles give on the event, and
/// `actions` what the date offers them of it ([dateActionsFor]).
typedef _Opened = ({
  EventDetail detail,
  EventOccurrence? date,
  Set<EventAction> allowed,
  Set<EventAction> actions,
});

class _EditDateRulesOpening extends StatefulWidget {
  const _EditDateRulesOpening({required this.screen, super.key});

  final EditDateRulesScreen screen;

  @override
  State<_EditDateRulesOpening> createState() => _EditDateRulesOpeningState();
}

class _EditDateRulesOpeningState extends State<_EditDateRulesOpening> {
  final BgeLogger _logger = BgeLogger('bge.events.date_rules');

  /// The one read the page makes. Null when the cache holds no such event
  /// for this user, or couldn't be read, or the page closed before it
  /// answered.
  late final Future<_Opened?> _opened = _open();

  Future<_Opened?> _open() async {
    final screen = widget.screen;
    final repository = screen.repository;
    final eventId =
        repository.reconciledEventId(screen.eventId) ?? screen.eventId;
    final EventDetail? detail;
    try {
      detail = await repository.watchEvent(eventId).first;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Date rules could not read the event from the cache',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
    // A page closed while the cache answered shows nothing, so it asks
    // nothing more.
    if (detail == null || !mounted) return null;

    final event = detail.snapshot.event;
    final householdId = event.householdId;
    final date = detail.snapshot.occurrences
        .where((occurrence) => occurrence.id == screen.occurrenceId)
        .firstOrNull;
    final actions = eventActionsFor(
      event,
      eventRole: detail.attendance?.role,
      householdRole: householdId == null
          ? null
          : await _householdRole(householdId),
    );
    final now = (screen.now ?? DateTime.now)();
    return (
      detail: detail,
      date: date,
      allowed: actions,
      actions: date == null
          ? const <EventAction>{}
          : dateActionsFor(event, date, actions, now: now),
    );
  }

  /// The viewer's role in [householdId], or null when there is no way to
  /// ask or the lookup fails.
  Future<HouseholdRole?> _householdRole(String householdId) async {
    final lookUp = widget.screen.householdRole;
    if (lookUp == null) return null;
    try {
      return await lookUp(householdId);
    } on Object catch (error, stackTrace) {
      // The household's say is lost, not the page.
      _logger.warn(
        'Date rules household role lookup failed',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final screen = widget.screen;
    return FutureBuilder<_Opened?>(
      future: _opened,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return BgePage(
            title: Text(l10n.eventsDateEditRules),
            centerVertically: true,
            child: BgeLoadingState(label: l10n.eventsDetailLoading),
          );
        }
        final opened = snapshot.data;
        final date = opened?.date;
        if (opened == null || date == null) {
          return _Note(
            noteKey: EditDateRulesScreen.notCachedKey,
            text: l10n.eventDateRulesNotCached,
            onLeave: screen.onLeave,
          );
        }
        if (!opened.actions.contains(EventAction.editDateRules)) {
          return _Note(
            noteKey: EditDateRulesScreen.notAllowedKey,
            text: l10n.eventDateRulesNotAllowed,
            onLeave: screen.onLeave,
          );
        }
        final detail = opened.detail;
        // A form over rules not read would be diffed against nothing.
        if (detail.snapshot.policy == null ||
            detail.snapshot.occurrencePolicies == null) {
          return _Note(
            noteKey: EditDateRulesScreen.notReadKey,
            text: l10n.eventDateRulesNotRead,
            onLeave: screen.onLeave,
          );
        }
        return _EditDateRulesView(
          detail: detail,
          date: date,
          allowed: opened.allowed,
          screen: screen,
        );
      },
    );
  }
}

/// Why there is no form, under the page's title, and the way back.
class _Note extends StatelessWidget {
  const _Note({
    required this.noteKey,
    required this.text,
    required this.onLeave,
  });

  final Key noteKey;
  final String text;
  final void Function(BuildContext context) onLeave;

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    return BgePage(
      title: Text(l10n.eventsDateEditRules),
      centerVertically: true,
      child: BgeEmptyState(
        key: noteKey,
        title: text,
        // The app bar's back button does the same. This one is here
        // because leaving is all there is to do.
        action: FilledButton(
          onPressed: () => onLeave(context),
          child: Text(l10n.eventsOfferBack),
        ),
      ),
    );
  }
}

class _EditDateRulesView extends StatefulWidget {
  const _EditDateRulesView({
    required this.detail,
    required this.date,
    required this.allowed,
    required this.screen,
  });

  /// The event as the page opened with it. Read once, by the bloc and the
  /// form.
  final EventDetail detail;

  /// The date whose rules are edited.
  final EventOccurrence date;

  /// What the viewer's roles give on the event, as the page opened. Read
  /// once, for the check before Save sends.
  final Set<EventAction> allowed;

  final EditDateRulesScreen screen;

  @override
  State<_EditDateRulesView> createState() => _EditDateRulesViewState();
}

class _EditDateRulesViewState extends State<_EditDateRulesView> {
  /// Held here rather than by a `BlocProvider`, which would close it with
  /// the page: a save still on its way then would never say how it ended.
  /// See [dispose].
  late final EditDateRulesBloc _bloc;

  /// The date's own rules as the page opened with them, or null for a date
  /// that sets none.
  late final EventOccurrencePolicy? _original;

  /// The lease the screen had when the bloc was made, beside the repository
  /// and remote it came from: [dispose] can't trust a later build's.
  late final SessionLease _session;

  /// The way out the screen had with [_session] (#928).
  late final void Function(BuildContext context) _onLeave;

  /// The messenger above the route, which says a bar only while [_session]
  /// is live, and this page's strings, captured while it is mounted: a save
  /// that settles after it is gone is said with them, and [dispose] can't
  /// look them up.
  late final SessionMessenger _messenger = SessionMessenger(
    sessionIsLive: () => _session.isLive,
    sessionEnded: () => _session.ended,
  );
  late EventsLocalizations _l10n;

  /// Whether the page has left through [EditDateRulesScreen.onLeave]. The
  /// route stays mounted through its exit, so nothing calls it again.
  bool _left = false;

  /// Whether the check before Save found that the date no longer offers its
  /// rules: it passed, was cancelled or declined, or is gone while the page
  /// was open. The page then says so in place of the form.
  bool _withdrawn = false;

  /// Whether [_submit] is reading the event again before it sends. The form
  /// is busy meanwhile, so nothing typed then is left out of the save, and a
  /// second press asks nothing.
  bool _checking = false;

  final BgeLogger _logger = BgeLogger('bge.events.date_rules');

  @override
  void initState() {
    super.initState();
    final screen = widget.screen;
    final snapshot = widget.detail.snapshot;
    _session = screen.session;
    _onLeave = screen.onLeave;
    // This build's, as the rest: a later build's may be the next session's.
    final refresh = screen.refreshHouseholds;
    _original = snapshot.occurrencePolicies
        ?.where((policy) => policy.occurrenceId == screen.occurrenceId)
        .firstOrNull;
    _bloc = EditDateRulesBloc(
      eventId: snapshot.event.id,
      occurrenceId: screen.occurrenceId,
      original: _original,
      remote: screen.remote,
      repository: screen.repository,
      confirmSession: screen.confirmSession,
      onRefused: refresh == null || snapshot.event.householdId == null
          ? null
          : () => unawaited(refresh()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger.attach(context);
    _l10n = EventsLocalizations.of(context);
  }

  @override
  void dispose() {
    // Left with a save on its way: it settles, is said while the session
    // lives, and the bloc closes then. Otherwise the page has already shown
    // whatever there was, and the bloc closes now.
    unawaited(
      closeWhenSettled<EditDateRulesState>(
        current: _bloc.state,
        states: _bloc.stream,
        underWay: (state) => state is EditDateRulesSaving,
        outcomeOf: _lateOutcome,
        say: _messenger.say,
        close: _bloc.close,
      ),
    );
    super.dispose();
  }

  /// What is said of a save that settled after the page went, or while it
  /// was going (#464): a save as the listener says it, and a failure by its
  /// banner's heading, since the banner went with the page. A date the server
  /// no longer has is said the same way: this page can't take the user to the
  /// event's screen, so the bar is its only word.
  String? _lateOutcome(EditDateRulesState state) => switch (state) {
    EditDateRulesSaved() => _savedMessage(_l10n, state),
    final EditDateRulesFailed failed => editDateRulesFailureTitle(
      _l10n,
      failed,
    ),
    EditDateRulesEditing() || EditDateRulesSaving() => null,
  };

  /// Answers a save that has just ended.
  void _onEnded(BuildContext context, EditDateRulesState state) {
    if (_left) return;
    // Popped or removed, and mounted only for its exit: the user has left,
    // so the outcome is said as it would be once the page had gone, a
    // failure too, and [EditDateRulesScreen.onLeave] is not called (#464).
    if (ModalRoute.isActiveOf(context) == false) {
      _messenger.say(_lateOutcome(state));
      return;
    }
    switch (state) {
      case EditDateRulesSaved():
        // A SnackBar, since the next line takes this page away; the
        // messenger outlives the route, and its bar is already a live
        // region (#191).
        _leave(context, _savedMessage(_l10n, state));
      case EditDateRulesFailed(failure: EditDateRulesFailure.gone):
        // The event's screen, read again, says what is left (#498).
        _leave(context, null);
      // Any other failure stays: the form draws it as a banner.
      case EditDateRulesFailed() ||
          EditDateRulesEditing() ||
          EditDateRulesSaving():
        break;
    }
  }

  /// Sends [draft], once the date still offers its rules.
  ///
  /// The offer was worked out when the page opened, and a date can stop
  /// offering them while it stays open: its time goes by, or a co-host
  /// declines or cancels it. So the event is read from the cache again, and
  /// the date asked once more ([dateActionsFor]) before anything is sent.
  /// Where the cache can't be read, the event the page opened with is
  /// asked, which still sees the time go by.
  ///
  /// The form is held busy while it asks ([_checking]), so [draft] is still
  /// what it shows when it is sent.
  Future<void> _submit(DateRulesDraft draft) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await _checkAndSend(draft);
    } finally {
      // The bloc is saving by the next frame, or the page says why not.
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _checkAndSend(DateRulesDraft draft) async {
    final screen = widget.screen;
    var detail = widget.detail;
    try {
      final latest = await screen.repository
          .watchEvent(widget.detail.snapshot.event.id)
          .first;
      // Gone from the cache: nothing offers its rules.
      if (latest == null) return _withdraw();
      detail = latest;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Date rules could not read the event again before saving',
        error: error,
        stackTrace: stackTrace,
      );
    }
    // Left while it asked, before anything went: nothing goes now, whether
    // the page is gone or still mounted for its exit. A save already sent
    // still settles (#464).
    if (!mounted || _bloc.isClosed) return;
    if (ModalRoute.isActiveOf(context) == false) return;

    final date = detail.snapshot.occurrences
        .where((occurrence) => occurrence.id == widget.date.id)
        .firstOrNull;
    final offered =
        date != null &&
        dateActionsFor(
          detail.snapshot.event,
          date,
          widget.allowed,
          now: (screen.now ?? DateTime.now)(),
        ).contains(EventAction.editDateRules);
    if (!offered) return _withdraw();
    _bloc.add(EditDateRulesSubmitted(draft));
  }

  void _withdraw() {
    if (mounted) setState(() => _withdrawn = true);
  }

  void _leave(BuildContext context, String? message) {
    _left = true;
    _messenger.say(message);
    _onLeave(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final snapshot = widget.detail.snapshot;
    final screen = widget.screen;
    final name = eventDateName(
      context,
      widget.date,
      now: (screen.now ?? DateTime.now)(),
    );
    if (_withdrawn) {
      return _Note(
        noteKey: EditDateRulesScreen.notAllowedKey,
        text: l10n.eventDateRulesNotAllowed,
        onLeave: screen.onLeave,
      );
    }
    return BlocProvider<EditDateRulesBloc>.value(
      value: _bloc,
      child: BlocConsumer<EditDateRulesBloc, EditDateRulesState>(
        listenWhen: (_, state) =>
            state is EditDateRulesSaved || state is EditDateRulesFailed,
        listener: _onEnded,
        builder: (context, state) => BgePage(
          title: Text(l10n.eventDateRulesTitle(name)),
          child: DateRulesForm(
            original: _original,
            // The event's own, or the server's default where it stores none.
            eventRules: effectiveGamePolicy(snapshot.policy, null),
            state: state,
            checking: _checking,
            onSubmit: (draft) => unawaited(_submit(draft)),
            onEdited: () => _bloc.add(const EditDateRulesEdited()),
          ),
        ),
      ),
    );
  }
}

/// What the SnackBar says once the rules are saved, or null for a save that
/// changed nothing: it sent nothing. Said by the listener as the page goes,
/// or as a late outcome for a save that lands once the user has left (#464).
String? _savedMessage(EventsLocalizations l10n, EditDateRulesSaved state) =>
    state.changed ? l10n.eventDateRulesSaved : null;
