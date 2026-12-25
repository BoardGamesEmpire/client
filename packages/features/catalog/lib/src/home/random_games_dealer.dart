import 'dart:async';
import 'dart:math';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Reads random games once for all the added shelves that ask for them
/// together, and deals them out (#1481).
///
/// The server limits how often one address may ask a route, 20 times a minute
/// by default, and everyone in a home can share an address. The shelves of a
/// page all ask as it opens, and again as a connection returns, so with a
/// request each, two visits in a minute could use that up. Asks made in one
/// turn share a read instead, up to the most games the server sends at once.
///
/// No game is dealt to two shelves of a read while there are enough to go
/// round. With too few, a shelf is filled up with ones others hold too, so
/// each shows as many as it would have alone.
///
/// One dealer is for one source, and for one session's shelves.
class RandomGamesDealer {
  /// Deals from what the function given sends: that many of the source's games,
  /// or fewer where it holds fewer.
  RandomGamesDealer(this._read, {Random? random})
    : _random = random ?? Random();

  final Future<List<GameSummary>> Function(int size) _read;
  final Random _random;

  List<_Ask> _waiting = [];

  /// [count] random games, or as many as the source has. Fails as the read
  /// does.
  Future<List<GameSummary>> deal(int count) {
    if (_waiting.isEmpty) scheduleMicrotask(_send);
    final ask = _Ask(count);
    _waiting.add(ask);
    return ask.hand.future;
  }

  void _send() {
    final waiting = _waiting;
    _waiting = [];
    var together = <_Ask>[];
    var size = 0;
    for (final ask in waiting) {
      if (together.isNotEmpty &&
          size + ask.count > GamesRemoteDataSource.maxSampleSize) {
        unawaited(_answer(together, size));
        together = [];
        size = 0;
      }
      together.add(ask);
      size += ask.count;
    }
    unawaited(_answer(together, size));
  }

  Future<void> _answer(List<_Ask> asks, int size) async {
    final List<GameSummary> games;
    try {
      games = await _read(size);
    } on Object catch (error, stackTrace) {
      for (final ask in asks) {
        ask.hand.completeError(error, stackTrace);
      }
      return;
    }
    var dealt = 0;
    for (final ask in asks) {
      final hand = games.skip(dealt).take(ask.count).toList();
      dealt += hand.length;
      if (hand.length < ask.count) {
        final held = {for (final game in hand) game.id};
        final others = [
          for (final game in games)
            if (!held.contains(game.id)) game,
        ]..shuffle(_random);
        hand.addAll(others.take(ask.count - hand.length));
      }
      ask.hand.complete(hand);
    }
  }
}

/// One shelf's ask: how many games it shows, and the games it is dealt.
class _Ask {
  _Ask(this.count);

  final int count;
  final Completer<List<GameSummary>> hand = Completer();
}
