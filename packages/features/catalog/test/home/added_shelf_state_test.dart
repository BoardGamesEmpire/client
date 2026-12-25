import 'package:flutter_test/flutter_test.dart';
import 'package:game_catalog/src/home/added_shelf_state.dart';

import '../support/fake_game_pool.dart';

/// What a shelf the user added holds (#1481).
void main() {
  group('AddedShelfState', () {
    test('states of one kind are told apart by what they hold', () {
      expect(
        const AddedShelfEmpty(AddedShelfEmptyReason.noGames),
        isNot(const AddedShelfEmpty(AddedShelfEmptyReason.notSynced)),
      );
      expect(
        const AddedShelfFailed(),
        isNot(const AddedShelfFailed(retrying: true)),
      );

      final rows = AddedShelfReady(games: [summary('g-1')], draw: 1);
      expect(rows, AddedShelfReady(games: [summary('g-1')], draw: 1));
      expect(rows, isNot(AddedShelfReady(games: [summary('g-1')], draw: 2)));
      expect(rows, isNot(rows.copyWith(drawing: true)));
      expect(rows, isNot(rows.copyWith(offlineKept: 1)));
      expect(rows, isNot(rows.copyWith(games: [summary('g-2')])));
    });

    test('copying keeps the draw, and whatever is not given', () {
      final rows = AddedShelfReady(
        games: [summary('g-1')],
        draw: 3,
        drawing: true,
        offlineKept: 2,
      );

      expect(rows.copyWith(), rows);
      expect(rows.copyWith(drawing: false).draw, 3);
      expect(rows.copyWith(drawing: false).offlineKept, 2);
    });
  });
}
