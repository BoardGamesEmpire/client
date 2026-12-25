import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/home/random_games_dealer.dart';
import 'package:models/domain.dart';

import '../support/fake_game_pool.dart';

/// One read of random games, dealt to the shelves that asked (#1481).
void main() {
  late List<int> reads;

  /// The dealer of a source holding [held] games, which counts its reads.
  RandomGamesDealer dealerOf(int held) => RandomGamesDealer((size) async {
    reads.add(size);
    return [for (var n = 0; n < min(size, held); n++) summary('g-$n')];
  }, random: Random(1));

  setUp(() => reads = []);

  List<String> ids(List<GameSummary> games) => [
    for (final game in games) game.id,
  ];

  test('shelves that ask together share one read, and no game is dealt '
      'twice', () async {
    final dealer = dealerOf(100);

    final hands = await Future.wait([
      dealer.deal(5),
      dealer.deal(20),
      dealer.deal(10),
    ]);

    expect(reads, [35]);
    expect([for (final hand in hands) hand.length], [5, 20, 10]);
    expect(hands.expand(ids).toSet(), hasLength(35));
  });

  test('the most a user can add is a few reads, none over what the server '
      'takes', () async {
    final dealer = dealerOf(100);

    final hands = await Future.wait([
      for (var n = 0; n < 10; n++) dealer.deal(10),
    ]);

    expect(reads, [50, 50]);
    expect(hands, everyElement(hasLength(10)));

    reads.clear();
    await Future.wait([for (var n = 0; n < 10; n++) dealer.deal(20)]);
    expect(reads, [40, 40, 40, 40, 40]);
  });

  test('a source with too few to go round still fills each shelf, with no '
      'game twice in one', () async {
    final dealer = dealerOf(12);

    final hands = await Future.wait([
      dealer.deal(10),
      dealer.deal(10),
      dealer.deal(20),
    ]);

    expect([for (final hand in hands) hand.length], [10, 10, 12]);
    for (final hand in hands) {
      expect(ids(hand).toSet(), hasLength(hand.length));
    }
  });

  test('an empty source deals each shelf none', () async {
    final dealer = dealerOf(0);

    expect(await Future.wait([dealer.deal(5), dealer.deal(5)]), [
      isEmpty,
      isEmpty,
    ]);
  });

  test('a shelf that asks later gets a read of its own', () async {
    final dealer = dealerOf(100);
    await dealer.deal(5);

    await dealer.deal(5);

    expect(reads, [5, 5]);
  });

  test('a failure reaches every shelf that asked, and not the next '
      'one', () async {
    var fails = true;
    final dealer = RandomGamesDealer((size) async {
      if (fails) throw StateError('down');
      return [summary('a')];
    });

    final asked = [dealer.deal(5), dealer.deal(5)];
    await Future.wait([
      for (final hand in asked) expectLater(hand, throwsStateError),
    ]);

    fails = false;
    expect(ids(await dealer.deal(5)), ['a']);
  });

  test('a read that throws before it is a future is a failure too', () async {
    final dealer = RandomGamesDealer((_) => throw ArgumentError('size'));

    await expectLater(dealer.deal(5), throwsArgumentError);
  });
}
