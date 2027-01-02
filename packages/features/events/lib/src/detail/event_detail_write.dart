import 'package:events/src/bloc/event_actions_bloc.dart';
import 'package:events/src/bloc/event_actions_event.dart';
import 'package:events/src/bloc/event_actions_state.dart';
import 'package:events/src/bloc/event_detail_bloc.dart';
import 'package:events/src/bloc/event_detail_state.dart';
import 'package:events/src/detail/event_actions.dart';
import 'package:events/src/detail/event_date_actions.dart';
import 'package:events/src/detail/event_date_outcome.dart';
import 'package:events/src/detail/event_poll.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';

/// What a write's re-check decided, once its dialog closed and any running
/// read ended (#751), and again once the session was confirmed (#1502).
sealed class DetailWriteCheck {
  const DetailWriteCheck();
}

/// Send [request]: the write still stands against the detail as it is then.
final class SendWrite extends DetailWriteCheck {
  const SendWrite(this.request);

  final EventActionsEvent request;
}

/// Send nothing, and say so with [dropped]'s banner: while the dialog was
/// open, or the session was checked, a sync changed the event or the viewer's
/// grant, or the clock moved on (a date passed, or one ended and moved the
/// status on), and the page already shows it without the control. Silent, a
/// screen reader would hear nothing happen (#655).
final class DropWrite extends DetailWriteCheck {
  const DropWrite(this.dropped);

  final EventWriteDropped dropped;
}

/// Nothing to send and nothing to say: an unchanged note or answer.
final class SkipWrite extends DetailWriteCheck {
  const SkipWrite();
}

/// [detail]'s state once no read is running: now, or when the running one
/// ends. Its last state if it closes first. Every write [sendDetailWrite]
/// sends waits on it. A read's end waits too for the dates' policies it
/// carried to reach the cache
/// ([EventDetailReady.occurrencePoliciesArriving]), which they are sure to,
/// so a press held for the read is checked under the modes the read gives
/// (#1063).
Future<EventDetailState> readEnded(EventDetailBloc detail) {
  bool ended(EventDetailState state) =>
      state is! EventDetailReady ||
      !state.reading && !state.occurrencePoliciesArriving;

  if (ended(detail.state)) return Future.value(detail.state);
  return detail.stream.firstWhere(ended, orElse: () => detail.state);
}

/// Sends one of the event detail's writes (#751): reads both blocs from
/// [context] before anything is awaited, asks with [ask], waits for any
/// running read, re-checks with [check] against the detail as it is then,
/// and adds what [check] decides to the `EventActionsBloc`.
///
/// [ask] opens the write's dialog, or answers at once for a write that has
/// none, and answers null when nothing is to be sent. It starts before
/// anything is awaited, so it can still read [context] before its own
/// dialog opens.
///
/// A read can have started while the dialog was open, and the write waits
/// for it to end: the read's answer landing after the write would put the
/// event back as it was (#501, #589). [check] then sees the event as the
/// detail shows it, whose id a reconcile can have moved (#499).
///
/// The bloc then asks for the session, and a sync can change the event while it
/// does. So the request goes as an [EventCheckedWrite], and [check] runs again
/// on the detail once the session is confirmed (#1502): the request it builds
/// then is sent, not this one, since a sync can have changed what goes in it, a
/// drop is said, and a skip is neither. A detail that shows no event by then
/// sends nothing and says nothing, as here. [check] can run once the screen is
/// gone, so it reads nothing from a context. The detail's bloc closes with its
/// screen, so for a write the user walks away from, the check sees the event as
/// it was when they left, and a change after that is the server's to refuse.
///
/// Answers whether a request was added: false when [ask] answers null, the
/// actions bloc closed meanwhile, the detail isn't [EventDetailReady],
/// [check] drops or skips, or a request is already out
/// (`EventActionsState.busy`).
///
/// The busy check runs last, and holds back only a request. One request goes
/// at a time, and the bloc ignores one added while another is out. A press
/// before a frame showed another control's request out gets here, and has to
/// hear that it sent nothing, or a control held pressed while what it sent
/// is out, as the RSVP's are, would stay held. A drop is added even then,
/// and the bloc ignores that too while a request is out, whose own outcome
/// says what happened. A write whose control holds nothing while its request
/// is out doesn't use what this answers, so for it nobody sees a difference.
/// A request the second check stops was added all the same, so this answers
/// true, and the control is let go as the bloc stops being busy.
Future<bool> sendDetailWrite<T extends Object>(
  BuildContext context, {
  required Future<T?> Function() ask,
  required DetailWriteCheck Function(EventDetailReady state, T answer) check,
}) async {
  // Read before the dialog opens: the page under it can rebuild without
  // the control, and take the context it was asked from with it.
  final actions = context.read<EventActionsBloc>();
  final detail = context.read<EventDetailBloc>();
  final answer = await ask();
  if (answer == null || actions.isClosed) return false;

  final state = await readEnded(detail);
  if (state is! EventDetailReady || actions.isClosed) return false;

  switch (check(state, answer)) {
    case SkipWrite():
      return false;
    case DropWrite(:final dropped):
      actions.add(dropped);
      return false;
    case SendWrite(:final request):
      if (actions.state.busy) return false;
      actions.add(
        EventCheckedWrite(
          request,
          recheck: () => switch (detail.state) {
            final EventDetailReady state => switch (check(state, answer)) {
              SendWrite(:final request) => (send: request, dropped: null),
              DropWrite(:final dropped) => (send: null, dropped: dropped),
              SkipWrite() => (send: null, dropped: null),
            },
            _ => (send: null, dropped: null),
          },
        ),
      );
      return true;
  }
}

/// The check of a vote on the poll's date [occurrenceId], against [detail] as
/// it is once the session is confirmed (#1502), and against the clock, as the
/// date can have passed by then (#654). A vote has no other: its answers are
/// offered only where [takesVotes] holds, and a press sends it at once.
///
/// A date gone from the event goes on to the server, whose answer says so, as
/// a date write does ([checkDateWrite]). Dropped, it says the viewer may not
/// answer where only their role keeps them from it (#722).
WriteRecheck voteRecheck(
  EventDetailBloc detail,
  String occurrenceId, {
  required DateTime Function() now,
}) => () {
  final state = detail.state;
  if (state is! EventDetailReady) return (send: false, dropped: null);

  final shown = state.detail.snapshot;
  final date = shown.occurrences.where((o) => o.id == occurrenceId).firstOrNull;
  // Read once for both answers: a date passing between them would be put
  // down to the viewer's role.
  final at = now();
  if (date == null || takesVotes(shown.event, date, state.actions, now: at)) {
    return (send: true, dropped: null);
  }
  final onlyRole = takesVotes(
    shown.event,
    date,
    EventAction.values.toSet(),
    now: at,
  );
  return (
    send: false,
    dropped: EventWriteDropped(
      EventAction.voteAvailability,
      reason: onlyRole ? EventDropReason.notAllowed : null,
    ),
  );
};

/// Decides whether [action], on the date [occurrenceId] or null for an add, is
/// sent against [state], the detail as it stands once the write's dialog has
/// closed, and again once the session is confirmed (#1502): the check the
/// event's dates and a date's own page share (#506, #1302). [request] builds
/// what is sent, from the event as [state] shows it, whose id a reconcile can
/// have moved (#499).
DetailWriteCheck checkDateWrite(
  EventDetailReady state, {
  required EventAction action,
  required String? occurrenceId,
  required DateTime Function() now,
  required EventActionsEvent Function(EventSnapshot shown) request,
}) {
  // A sync can have cancelled the event while the dialog was open, and the
  // server still takes an edit or a removal on a cancelled event
  // (backend#956). Or taken the action from the viewer, and the server still
  // takes a confirm, decline or cancel from an organizer (backend#979). The
  // page already shows either, without the control, and its banner says the
  // write was dropped, or a screen reader would hear nothing happen (#655).
  // It says a role lost as the server's refusal would (#722), but not where
  // the event changed too: then nobody could make the write.
  final shown = state.detail.snapshot;
  if (!takesDateWrites(shown.event)) {
    return DropWrite(EventWriteDropped(action));
  }
  if (!state.actions.contains(action)) {
    return DropWrite(
      EventWriteDropped(action, reason: EventDropReason.notAllowed),
    );
  }

  // Or the date can have passed while the dialog was open, and the server
  // would refuse to confirm it (backend#1005), so the clock is read again and
  // no request is spent on it (#655). The page moved on as it passed, without
  // the control.
  // A date that changed meanwhile is checked the same way, and one gone
  // meanwhile goes on to the server, whose answer says so.
  final occurrence = occurrenceId == null
      ? null
      : shown.occurrences.where((o) => o.id == occurrenceId).firstOrNull;
  if (occurrence != null) {
    final at = now();
    final offered = dateActionsFor(
      shown.event,
      occurrence,
      state.actions,
      now: at,
    );
    if (!offered.contains(action)) {
      return DropWrite(
        EventWriteDropped(action, reason: dropReasonOf(occurrence, at)),
      );
    }
  }
  return SendWrite(request(shown));
}
