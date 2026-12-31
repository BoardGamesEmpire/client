import 'package:events/src/bloc/event_detail_state.dart';
import 'package:events/src/detail/event_nominations.dart';
import 'package:events/src/detail/games_date_view.dart';
import 'package:models/domain.dart';

/// One choice Nominate offers (#517): the scope it nominates for, and the
/// date it names, or null for the whole event.
typedef NominateScope = ({NominationScope scope, EventOccurrence? date});

/// What Nominate offers on [detail] as of [now] (#517), in [view], the row
/// of dates' choice (#1042), from which a nomination takes its scope: under
/// one date, that date, while a game can still be nominated for it
/// ([nominatableDates]), and nothing once it can't; under Every date, the
/// whole event. With no view, as on an event with no row of dates, the whole
/// event, then its one date where a game can still be nominated for it
/// (#1010). An event of more than one date has a row, so no view there means
/// the row hasn't settled yet, and offers the whole event alone. Each is
/// checked under its own scope's mode
/// ([openChoicesIn]), and Nominate nominates for the first that is left,
/// never asking, the whole event where its rule allows it, else the lone
/// date; with none, it isn't offered.
List<NominateScope> nominateScopes(
  EventDetail detail, {
  required DateTime now,
  GamesDateView? view,
}) => switch (view) {
  OneDateView(:final occurrenceId) => [
    for (final date in nominatableDates(detail, now: now))
      if (date.id == occurrenceId) (scope: DateScope(date.id), date: date),
  ],
  EveryDateView() => const [(scope: WholeEventScope(), date: null)],
  null => [
    (scope: const WholeEventScope(), date: null),
    if (!showsDateRow(detail.snapshot))
      for (final date in nominatableDates(detail, now: now))
        (scope: DateScope(date.id), date: date),
  ],
};

/// The date a [NominationScope] names.
extension NominationScopeDate on NominationScope {
  /// The date this scope names, or null for the whole event: what a choice
  /// is checked by ([scopeMode], #1070) and sent for.
  String? get occurrenceId => switch (this) {
    WholeEventScope() => null,
    DateScope(:final occurrenceId) => occurrenceId,
  };
}

/// The modes a write was first checked under: its choice's ([scopeMode]), and
/// the event's own beside it. Asked again once the session is confirmed
/// (#1502), the write gives them back ([openChoicesIn]).
typedef CheckedModes = ({GameAdditionMode? choice, GameAdditionMode? event});

/// The [CheckedModes] of a write for [occurrenceId], or null for the whole
/// event, as [detail] has them.
CheckedModes checkedModes(EventDetailReady detail, String? occurrenceId) => (
  choice: scopeMode(detail, occurrenceId),
  event: scopeMode(detail, null),
);

/// The per-choice check Nominate and the direct add share (#1070): which of
/// [scopes], what a control offers in [view] on [detail], it is offered
/// for, by whether [open] says the control is offered under the mode it is
/// checked by. Null where none is.
///
/// Under a view there is one scope, the view's, so the view's mode decides
/// ([viewMode]): all of [scopes] where the control is offered under it, and
/// null where it isn't or while the mode is unknown, its date's policy
/// still to come from a read (#1063). With no view each choice is checked
/// under its own scope's mode ([scopeMode]): the whole event under the
/// event's, a date under its own, and left out while that is unknown.
///
/// A write asked about again once the session is confirmed (#1502) gives the
/// modes it was first [checked] under. A sync meanwhile can leave every date's
/// rules unread, as one that brings a new date does, which says nothing
/// against the choice's mode: it stands, read out or not, while the event's
/// own mode is as it was. Where that changed too, a date is judged by it, as
/// [scopeMode] has it, or by the checked mode while a read is out.
List<NominateScope>? openChoicesIn(
  EventDetailReady detail, {
  required GamesDateView? view,
  required List<NominateScope> scopes,
  required bool Function(GameAdditionMode mode) open,
  CheckedModes? checked,
}) {
  GameAdditionMode? modeOf(String? occurrenceId) {
    final mode = scopeMode(detail, occurrenceId);
    if (checked == null) return mode;
    if (mode == null) return checked.choice;
    final unread =
        occurrenceId != null &&
        detail.detail.snapshot.occurrencePolicies == null;
    return unread && scopeMode(detail, null) == checked.event
        ? checked.choice
        : mode;
  }

  // Not passed on unknown: the gates take a null mode as the event's.
  bool offered(GameAdditionMode? mode) => switch (mode) {
    final known? => open(known),
    null => false,
  };
  if (view != null) {
    final mode = modeOf(switch (view) {
      OneDateView(:final occurrenceId) => occurrenceId,
      EveryDateView() => null,
    });
    return offered(mode) ? scopes : null;
  }
  final choices = [
    for (final choice in scopes)
      if (offered(modeOf(choice.scope.occurrenceId))) choice,
  ];
  return choices.isEmpty ? null : choices;
}

/// Whether whoever brings [game] has answered Not going (#517), which the
/// server refuses a nomination for: the viewer, by their own answer on
/// [detail], as Offer games reads it; anyone else by their row on the
/// roster. Where the roster is withheld the pool holds only the viewer's own
/// games, so their answer decides.
bool supplierNotGoing(EventDetail detail, OfferedGame game) {
  final viewer = detail.attendance;
  final supplier = viewer != null && viewer.id == game.attendeeId
      ? viewer
      : detail.snapshot.attendees
            ?.where((row) => row.id == game.attendeeId)
            .firstOrNull;
  return supplier?.status == EventParticipationStatus.notAttending;
}
