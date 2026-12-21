import 'package:drift_storage/src/repositories/cache_tickets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tickets increase from 1 (#577)', () {
    final counter = CacheTicketCounter();

    expect([counter.take(), counter.take(), counter.take()], [1, 2, 3]);
  });

  test('an older ticket is refused once a newer one wrote the key', () {
    final ledger = CacheTicketLedger<String>()..wrote('k', 5);

    expect(ledger.admits('k', 4), isFalse);
    expect(ledger.admits('k', 5), isTrue);
    expect(ledger.admits('k', 6), isTrue);
    expect(ledger.wrote('k', 4), isFalse);
  });

  test('a removal refuses older copies', () {
    final ledger = CacheTicketLedger<String>()..removed('k', 5);

    expect(ledger.wrote('k', 3), isFalse);
    expect(ledger.isRemoved('k'), isTrue);
  });

  test('a newer copy after a removal is admitted and clears it', () {
    final ledger = CacheTicketLedger<String>()..removed('k', 5);

    expect(ledger.wrote('k', 7), isTrue);
    expect(ledger.isRemoved('k'), isFalse);
  });

  test('a refused removal records nothing', () {
    final ledger = CacheTicketLedger<String>()..wrote('k', 5);

    expect(ledger.removed('k', 2), isFalse);
    expect(ledger.isRemoved('k'), isFalse);
  });

  test('keys are independent', () {
    final ledger = CacheTicketLedger<String>()..removed('a', 9);

    expect(ledger.admits('b', 1), isTrue);
    expect(ledger.isRemoved('b'), isFalse);
  });

  test('a restore undoes only what was recorded at its ticket (#599)', () {
    final ledger = CacheTicketLedger<String>()
      ..wrote('rewritten', 1)
      ..wrote('untouched', 2);
    final snapshot = ledger.snapshot();
    ledger
      ..wrote('rewritten', 5)
      ..wrote('new', 5)
      ..wrote('removed since', 5)
      ..removed('removed since', 6)
      ..wrote('written since', 7)
      ..restore(snapshot, ticket: 5);

    expect(ledger.snapshot(), {
      'rewritten': (ticket: 1, removed: false),
      'untouched': (ticket: 2, removed: false),
      'removed since': (ticket: 6, removed: true),
      'written since': (ticket: 7, removed: false),
    });
  });
}
