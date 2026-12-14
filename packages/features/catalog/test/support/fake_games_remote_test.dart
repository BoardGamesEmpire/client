import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

import 'fake_games_remote.dart';

void main() {
  group('GameUpdate', () {
    test('equal updates hash alike, whatever order their fields were set', () {
      const a = GameUpdate(id: 'g1', title: 'X', minPlayers: 2);
      const b = GameUpdate(minPlayers: 2, title: 'X', id: 'g1');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('a cleared field is part of the update', () {
      const cleared = GameUpdate(
        id: 'g1',
        clear: {ClearableGameField.image},
      );

      expect(cleared, isNot(const GameUpdate(id: 'g1')));
      expect(
        cleared.hashCode,
        const GameUpdate(id: 'g1', clear: {ClearableGameField.image}).hashCode,
      );
    });
  });
}
