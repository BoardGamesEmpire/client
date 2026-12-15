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
}
