import 'dart:async';

import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/bloc/create_event_state.dart';
import 'package:events/src/create/create_refusal_message.dart';
import 'package:events/src/create/event_basics_section.dart';
import 'package:events/src/create/event_create_controls.dart';
import 'package:events/src/create/event_create_dates_section.dart';
import 'package:events/src/create/event_create_parts.dart';
import 'package:events/src/create/event_invitees_section.dart';
import 'package:events/src/create/event_rules_section.dart';
import 'package:events/src/create/parked_event_create.dart';
import 'package:events/src/screens/create_event_screen.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The event create form (#499): one scrolling page of its basics, *When*,
/// *Who's invited* and *Advanced: rules*, then the submit.
///
/// It owns its [FormGroup], built by [buildEventCreateForm], as the
/// household forms own theirs. A valid submit hands [onSubmit] the draft the
/// form shows ([draftOf]). An invalid one is refused: every error shows,
/// and the first takes the focus.
///
/// The submit sits at the end of the page, not pinned below it: a submit
/// refused for too few dates reveals *Add a date* from below, and the
/// message under it shows only because the submit is lower still.
///
/// ## The household
///
/// The picker offers no household, then the households [households] last
/// listed. Until the first list arrives it offers nothing else, and takes no
/// pick. [householdId] is picked from the first list that offers it, so a
/// link opened before the households are read still lands in its household.
/// Until then it waits, and it is dropped once the user picks a household
/// or submits, so it never replaces a choice of theirs.
///
/// A later list can drop a household, as when the user's role in it, read
/// again, no longer may create events. A household picked that it drops is
/// unpicked. Otherwise the picker would show *No household* for it, while
/// the form went on sending it. The unpick is no edit of the user's, so a
/// refusal the drop follows, as a 403's read of the households does, stays
/// up.
///
/// The picker is drawn anew whenever a list changes which households it
/// offers, a household added as much as one dropped, though not for a
/// rename or the same households again. Drawn anew, it closes a menu open
/// on it and loses the focus if it had it. An open menu keeps the
/// households it opened with, so after a drop a pick from it could set one
/// the list dropped. After an addition the menu closes all the same,
/// though nothing in it went stale.
///
/// ## A parked create
///
/// Opened on one ([reopened], #590), the form is filled from its draft
/// before anything is edited. The household is set as queued, not through
/// [householdId], so a submit that beats the first list still goes out in
/// it. Until a list arrives, and if none ever does, the picker shows it as the
/// event's own household and offers it and no household, so the user sees what
/// the form would send and can take the event out of it.
///
/// A list that drops that household unpicks it, as any other, and says so
/// under the picker until a household is picked or a list offers it again.
/// Offered again, it is picked again, unless the user has picked from the
/// menu or submitted since, so it never replaces a choice of theirs.
///
/// Why the server refused it shows at the top, where the page opens, until
/// the first submit the form takes. It is titled as the form's own refusals
/// are (#211). It is there from the start, so it neither announces itself
/// nor scrolls itself into view. Not by the submit, where the form's own
/// failures go: there it would be at the far end of a page just opened.
///
/// ## While a create is on its way
///
/// [state] is what became of the last submit. While a create is on its way,
/// and once one succeeded and the form is about to close, every section is
/// read-only, as the household forms are: nothing takes an edit, but no
/// control is disabled, since enabling one again would emit a value change,
/// and every value change takes the outcome's banner down ([onEdited]).
class CreateEventForm extends StatefulWidget {
  const CreateEventForm({
    required this.state,
    required this.onSubmit,
    required this.onEdited,
    this.households,
    this.householdId,
    this.reopened,
    this.now,
    super.key,
  });

  /// What became of the last submit. A refusal or a failure shows directly
  /// above the submit.
  final CreateEventState state;

  /// Takes the draft of a valid form.
  final void Function(EventDraft draft) onSubmit;

  /// Called on every change to the form's values, so the caller can take
  /// down a refusal or a failure, which is about the values as they were
  /// sent.
  final VoidCallback onEdited;

  /// See [CreateEventScreen.households]. Read once.
  final Stream<List<Household>>? households;

  /// See [CreateEventScreen.householdId]. Read once.
  final String? householdId;

  /// See [CreateEventScreen.reopened]. Read once.
  final ParkedEventCreate? reopened;

  /// See [CreateEventScreen.now].
  final DateTime Function()? now;

  @override
  State<CreateEventForm> createState() => _CreateEventFormState();
}

class _CreateEventFormState extends State<CreateEventForm> {
  final FormGroup _form = buildEventCreateForm();
  final BgeLogger _logger = BgeLogger('bge.events.create');

  StreamSubscription<List<Household>>? _householdsSubscription;
  StreamSubscription<Object?>? _editSubscription;
  StreamSubscription<String?>? _pickSubscription;

  /// [CreateEventForm.householdId], until a list offers it, or the user
  /// picks a household or submits first.
  late String? _prefill = widget.householdId;

  /// The households the picker offers, or null until the first list
  /// arrives: until then it offers [_parkedIn] alone.
  List<Household>? _offered;

  /// Counts each change to which households [_offered] holds. The picker is
  /// keyed on it, so it is drawn anew for each.
  int _offerVersion = 0;

  /// The draft last handed to [CreateEventForm.onSubmit]: the one a refusal
  /// is about.
  EventDraft? _sent;

  /// Whether why the parked create was refused still shows: until a submit
  /// the form takes.
  late bool _showsReason = widget.reopened != null;

  /// Whether a list has unpicked the parked create's own household, and since
  /// then no list has offered it and no household has been picked.
  bool _householdGone = false;

  /// Whether that household is picked again once a list offers it: it was
  /// unpicked, and the user has neither picked from the menu nor submitted
  /// since.
  bool _repicksHousehold = false;

  FormControl<String> get _household =>
      _form.control(EventCreateControls.household) as FormControl<String>;

  FormControl<List<UserSummary>> get _invitees =>
      _form.control(EventCreateControls.invitees)
          as FormControl<List<UserSummary>>;

  /// The household the parked create was queued in.
  String? get _parkedIn => widget.reopened?.draft.householdId;

  /// Whether a create is on its way, or done with the form about to close.
  bool get _busy => switch (widget.state) {
    CreateEventSubmitting() || CreateEventSuccess() => true,
    CreateEventInitial() ||
    CreateEventRefused() ||
    CreateEventFailure() => false,
  };

  @override
  void initState() {
    super.initState();
    // Before anything listens: filling the form is no edit of the user's.
    if (widget.reopened case final reopened?) {
      fillEventCreateForm(_form, reopened.draft);
    }
    _householdsSubscription = widget.households?.listen(
      _onHouseholds,
      // The picker keeps what it offers. Before a first list, a new event
      // joins no household, and a parked one keeps its own, unless the user
      // takes it off.
      onError: (Object error, StackTrace stackTrace) => _logger.warn(
        'Could not read the households an event can be created in',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    // A refusal or a failure is about the form as it was sent, so any
    // change takes it down. The bloc drops the event unless one is showing.
    _editSubscription = _form.valueChanges.listen((_) {
      if (mounted) widget.onEdited();
    });
    // Whoever set the household, the prefill has nothing left to do.
    _pickSubscription = _household.valueChanges.listen((_) => _prefill = null);
  }

  /// The user picked from the household menu, what it showed already
  /// included.
  void _onHouseholdPicked(String? householdId) {
    _repicksHousehold = false;
    if (householdId != null && _householdGone) {
      setState(() => _householdGone = false);
    }
  }

  @override
  void dispose() {
    unawaited(_householdsSubscription?.cancel());
    unawaited(_editSubscription?.cancel());
    unawaited(_pickSubscription?.cancel());
    _form.dispose();
    super.dispose();
  }

  /// Offers [households], picking the prefill from the first list that
  /// offers it, and unpicking what a list no longer offers: see
  /// [CreateEventForm]'s "The household".
  void _onHouseholds(List<Household> households) {
    if (!mounted) return;
    final offered = {for (final household in households) household.id};
    final before = switch (_offered) {
      null => {?_parkedIn},
      final offered => {for (final household in offered) household.id},
    };
    final picked = _household.value;
    final prefill = _prefill;
    final parkedIn = _parkedIn;
    if (prefill != null && offered.contains(prefill)) {
      _prefill = null;
      _household.value = prefill;
    } else if (picked != null && !offered.contains(picked)) {
      _setHousehold(null);
      if (picked == parkedIn) _householdGone = _repicksHousehold = true;
    }
    // Offered again, so no longer gone, whatever is picked now.
    if (parkedIn != null && offered.contains(parkedIn)) {
      if (_repicksHousehold) _setHousehold(parkedIn);
      _householdGone = _repicksHousehold = false;
    }
    setState(() {
      if (!setEquals(offered, before)) _offerVersion++;
      _offered = households;
    });
  }

  /// Sets the household as the form's own doing, not an edit of the user's,
  /// so it takes no refusal down. In the same turn as the list it follows, so
  /// the picker is never drawn without the household the form would send: the
  /// list offers other households than before, so the picker is drawn anew
  /// from the control. The form is updated apart, as a control's update emits
  /// on its parent whatever its own emitEvent says.
  void _setHousehold(String? householdId) {
    _household.updateValue(householdId, updateParent: false, emitEvent: false);
    _form.updateValueAndValidity(emitEvent: false);
  }

  void _submit() {
    if (_busy) return;
    if (!_form.valid) {
      _form.rejectSubmit();
      return;
    }
    final draft = draftOf(_form);
    // The user submitted the household they saw.
    _prefill = null;
    _repicksHousehold = false;
    _sent = draft;
    if (_showsReason) setState(() => _showsReason = false);
    widget.onSubmit(draft);
  }

  /// The outcome of the last submit, while it shows.
  ///
  /// Titled (#211), as the household invite send's is: some of its messages
  /// give only a cause, such as an invitee who can't be invited, and never
  /// say that the event wasn't created. One title for every refusal and the
  /// failure here, which is true of each of them. Under it, each message
  /// gives only why, since one that named the create as well would say it
  /// twice.
  BgeFormFailure? _failure(EventsLocalizations l10n) => switch (widget.state) {
    final CreateEventRefused refused => BgeFormFailure(
      key: CreateEventScreen.refusedKey,
      title: l10n.eventCreateFailedTitle,
      message: _refusal(l10n, refused),
    ),
    CreateEventFailure() => BgeFormFailure(
      key: CreateEventScreen.errorKey,
      title: l10n.eventCreateFailedTitle,
      message: l10n.eventCreateError,
    ),
    CreateEventInitial() ||
    CreateEventSubmitting() ||
    CreateEventSuccess() => null,
  };

  /// What [refused] says of the create [_sent]: see [createRefusalMessage].
  /// The invitee it names goes by the name the form shows them by.
  ///
  /// The invitees the form holds are the ones sent: the form takes no edit
  /// while a create is on its way, and an edit takes the refusal down.
  String _refusal(EventsLocalizations l10n, CreateEventRefused refused) {
    final invitees = _invitees.value ?? const <UserSummary>[];
    final named = invitees
        .where((user) => user.id == refused.inviteeId)
        .firstOrNull;
    final sent = _sent;
    return createRefusalMessage(
      l10n,
      status: refused.statusCode,
      inviteeName: named == null ? null : inviteeLabel(l10n, named),
      quota: refused.quota,
      // With nothing sent to go by, who's invited stays the likeliest cause.
      invited: sent == null || sent.inviteUserIds.isNotEmpty,
      inHousehold: sent?.householdId != null,
    );
  }

  /// Why the server refused [parked], in the words a refusal of the form's
  /// own send takes, about the draft it judged.
  String _reason(EventsLocalizations l10n, ParkedEventCreate parked) {
    final ParkedEventCreate(:draft, :refusal) = parked;
    final inviteeId = refusal.inviteeId;
    return createRefusalMessage(
      l10n,
      status: refusal.status,
      inviteeName: inviteeId == null
          ? null
          : inviteeLabel(
              l10n,
              UserSummary(
                id: inviteeId,
                username: draft.inviteeNames[inviteeId] ?? '',
              ),
            ),
      quota: refusal.quota,
      invited: draft.inviteUserIds.isNotEmpty,
      inHousehold: draft.householdId != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EventsLocalizations.of(context);
    final busy = _busy;

    return ReactiveForm(
      formGroup: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.reopened case final parked? when _showsReason) ...[
            BgeInlineBanner(
              key: CreateEventScreen.reasonKey,
              tone: BgeBannerTone.warning,
              announce: false,
              reveal: false,
              title: l10n.eventCreateFailedTitle,
              message: _reason(l10n, parked),
            ),
            const BgeGap.lg(),
          ],
          EventBasicsSection(
            readOnly: busy,
            // A parked create's own shows even where there are none to read.
            offersHouseholds: widget.households != null || _parkedIn != null,
            offered: _offered,
            offerVersion: _offerVersion,
            ownHousehold: _parkedIn,
            householdNote: _householdGone
                ? l10n.eventCreateHouseholdGone
                : null,
            onHouseholdPicked: _onHouseholdPicked,
          ),
          const BgeGap.xl(),
          EventCreateDatesSection(readOnly: busy, now: widget.now),
          const BgeGap.xl(),
          EventInviteesSection(readOnly: busy),
          const BgeGap.xl(),
          EventRulesSection(readOnly: busy),
          const BgeGap.lg(),
          BgeFormActions(
            failure: _failure(l10n),
            action: BgeSubmitButton(
              key: CreateEventScreen.submitKey,
              label: l10n.eventCreateSubmit,
              progressLabel: l10n.eventCreateSubmitting,
              submitting: busy,
              onPressed: _submit,
            ),
          ),
        ],
      ),
    );
  }
}
