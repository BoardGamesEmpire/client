import 'package:events/src/detail/date_end.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';

import '../support/event_list_items.dart';

/// When a date ends, and whether it has passed, as the server has it (#654).
void main() {
  final start = DateTime.utc(2026, 11, 10, 19);
  final end = DateTime.utc(2026, 11, 10, 22);
  const microsecond = Duration(microseconds: 1);

  EventOccurrence date({
    DateTime? start,
    DateTime? end,
    OccurrenceStatus status = OccurrenceStatus.proposed,
  }) => confirmed(
    'o-1',
    kItemInstant,
  ).copyWith(startDate: start, endDate: end, status: status);

  test('a date with no end ends as it starts', () {
    final open = date(start: start);

    expect(dateEndOf(open), start);
    expect(dateHasPassed(open, start.subtract(microsecond)), isFalse);
    expect(dateHasPassed(open, start), isTrue);
  });

  test('a date with an end ends at it', () {
    final closed = date(start: start, end: end);

    expect(dateEndOf(closed), end);
    expect(
      dateHasPassed(closed, end.subtract(const Duration(minutes: 1))),
      isFalse,
    );
    expect(dateHasPassed(closed, end), isTrue);
  });

  test('an end before the start counts as the start', () {
    final crossed = date(
      start: start,
      end: start.subtract(const Duration(hours: 1)),
    );

    expect(dateEndOf(crossed), start);
    expect(
      dateHasPassed(crossed, start.subtract(const Duration(minutes: 30))),
      isFalse,
    );
    expect(dateHasPassed(crossed, start), isTrue);
  });

  test('a date with no start has no end, and never passes', () {
    final undated = date(end: start.subtract(const Duration(hours: 1)));

    expect(dateEndOf(undated), isNull);
    expect(dateHasPassed(undated, DateTime.utc(2100)), isFalse);
  });

  test('instants compare as instants, whatever their zone', () {
    expect(dateHasPassed(date(start: start.toLocal()), start), isTrue);
  });

  test('a proposal has passed only while it is Proposed', () {
    for (final status in OccurrenceStatus.values) {
      expect(
        proposalHasPassed(date(start: start, status: status), start),
        status == OccurrenceStatus.proposed,
        reason: status.name,
      );
    }
  });

  test('a proposal is open while it is Proposed and has not passed', () {
    for (final status in OccurrenceStatus.values) {
      final each = date(start: start, end: end, status: status);

      expect(
        proposalIsOpen(each, start),
        status == OccurrenceStatus.proposed,
        reason: status.name,
      );
      expect(proposalIsOpen(each, end), isFalse, reason: status.name);
    }
    expect(proposalIsOpen(date(), DateTime.utc(2100)), isTrue);
  });
}
