import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/detail/event_date_outcome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/event_list_items.dart';

/// What a date write's end says (#506), and each refusal of opening, ending
/// and reopening (#1302).
void main() {
  // Local, as the device's clock reads it.
  final now = DateTime(2026, 10, 23, 18);
  const changed =
      'This date changed meanwhile. Check it below before trying again.';

  Future<String> say(WidgetTester tester, EventActionOutcome outcome) async {
    late String words;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en', 'US'),
        localizationsDelegates: EventsLocalizations.localizationsDelegates,
        supportedLocales: EventsLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            words = dateOutcomeMessage(context, outcome, now: now);
            return const SizedBox();
          },
        ),
      ),
    );
    return words;
  }

  EventActionOutcome refusal(
    String? code, {
    EventAction action = EventAction.openDate,
    DateTime? opensAt,
    DateTime? closesAt,
  }) => EventActionOutcome(
    action: action,
    result: EventActionResult.changed,
    error: EventWriteConflictException(
      'no',
      statusCode: 400,
      code: code,
      opensAt: opensAt,
      closesAt: closesAt,
    ),
  );

  testWidgets('each refusal has its own words', (tester) async {
    final words = <String, String>{
      EventWriteConflictException.eventArchived:
          "This event is archived, so its dates can't be opened, ended or "
          'reopened.',
      EventWriteConflictException.occurrenceNotConfirmed:
          'Only a confirmed date can be opened or reopened.',
      EventWriteConflictException.occurrenceOpenTooEarly:
          "It's too early to open this date.",
      EventWriteConflictException.occurrenceOpenTooLate:
          "It's too late to open this date.",
      EventWriteConflictException.occurrenceAlreadyLive:
          'This date is already live.',
      EventWriteConflictException.occurrenceEnded:
          'This date has already ended.',
      EventWriteConflictException.occurrenceNotLive: "This date isn't live.",
      EventWriteConflictException.occurrenceNotEnded: "This date hasn't ended.",
    };

    for (final MapEntry(key: code, value: said) in words.entries) {
      expect(await say(tester, refusal(code)), said, reason: code);
    }
    expect(words.values.toSet(), hasLength(words.length));
  });

  testWidgets('a window refusal names its time on the device\u{2019}s clock', (
    tester,
  ) async {
    expect(
      await say(
        tester,
        refusal(
          EventWriteConflictException.occurrenceOpenTooEarly,
          opensAt: DateTime(2026, 11, 7, 8).toUtc(),
        ),
      ),
      'You can open this date from Sat, Nov 7 \u00b7 8:00 AM.',
    );
    expect(
      await say(
        tester,
        refusal(
          EventWriteConflictException.occurrenceOpenTooLate,
          closesAt: DateTime(2026, 10, 22, 23).toUtc(),
        ),
      ),
      'This date could be opened until Thu, Oct 22 \u00b7 11:00 PM.',
    );
  });

  testWidgets('an edit of an ended date says a host can reopen it', (
    tester,
  ) async {
    expect(
      await say(
        tester,
        refusal(
          EventWriteConflictException.occurrenceEnded,
          action: EventAction.editDate,
        ),
      ),
      'This date has ended. A host can reopen it to change when '
      'it is.',
    );
  });

  testWidgets('a confirm refused because the date has passed says to move it '
      'first (#654)', (tester) async {
    const passed = EventWriteConflictException.occurrenceDatePassed;
    expect(
      await say(tester, refusal(passed, action: EventAction.confirmDate)),
      "This date has already passed, so it can't be confirmed. Move it to a "
      'later time first.',
    );
    // The server sends it for no other date write, so those words would be
    // untrue of one.
    for (final action in [
      EventAction.addDate,
      EventAction.editDate,
      EventAction.declineDate,
      EventAction.openDate,
    ]) {
      expect(
        await say(tester, refusal(passed, action: action)),
        changed,
        reason: '$action',
      );
    }
  });

  testWidgets('an unknown code, no code and a write never sent say the date '
      'changed', (tester) async {
    expect(await say(tester, refusal('SOMETHING_NEW')), changed);
    expect(await say(tester, refusal(null)), changed);
    expect(
      await say(
        tester,
        const EventActionOutcome(
          action: EventAction.endLiveDate,
          result: EventActionResult.changed,
        ),
      ),
      changed,
    );
  });

  testWidgets('a write dropped for a date that ended says so', (tester) async {
    for (final action in [EventAction.openDate, EventAction.endLiveDate]) {
      expect(
        await say(
          tester,
          EventActionOutcome(
            action: action,
            result: EventActionResult.changed,
            dropped: true,
            dropReason: EventDropReason.dateEnded,
          ),
        ),
        'This date has already ended.',
        reason: '$action',
      );
    }
  });

  testWidgets('a write dropped for a lost role says what a refusal does '
      '(#722)', (tester) async {
    for (final action in [EventAction.confirmDate, EventAction.endLiveDate]) {
      expect(
        await say(
          tester,
          EventActionOutcome(
            action: action,
            result: EventActionResult.changed,
            dropped: true,
            dropReason: EventDropReason.notAllowed,
          ),
        ),
        "You can't change this date.",
        reason: '$action',
      );
    }
  });

  test('only a confirmed date that reads ended drops a write for ending', () {
    final date = confirmed('o-1', now);
    final ended = endedAt(date, now);
    expect(dropReasonOf(ended, now), EventDropReason.dateEnded);
    // Live until an end the clock has passed.
    expect(dropReasonOf(liveUntil(date, now), now), EventDropReason.dateEnded);
    expect(
      dropReasonOf(liveUntil(date, now.add(const Duration(hours: 1))), now),
      isNull,
    );
    expect(dropReasonOf(date, now), isNull);
    expect(
      dropReasonOf(
        ended.copyWith(status: OccurrenceStatus.cancelled),
        now,
      ),
      isNull,
    );
  });

  testWidgets('each done says what was done', (tester) async {
    for (final (action, said) in [
      (EventAction.openDate, 'Date opened.'),
      (EventAction.endLiveDate, 'Date ended.'),
      (EventAction.reopenDate, 'Date reopened.'),
      (EventAction.confirmDate, 'Date confirmed'),
    ]) {
      expect(
        await say(
          tester,
          EventActionOutcome(action: action, result: EventActionResult.done),
        ),
        said,
        reason: '$action',
      );
    }
  });
}
