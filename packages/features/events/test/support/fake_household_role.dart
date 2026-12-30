import 'dart:async';

import 'package:models/domain.dart';

import 'event_list_items.dart';

/// The viewer's role in household `h-1`: [cached] on this device, and
/// [served] by the server, as after a change made on another one (#1256).
/// The detail screen is given [households], [roleIn] and [refresh].
class FakeHouseholdRole {
  FakeHouseholdRole({
    this.cached = HouseholdRole.householdAdmin,
    this.served = HouseholdRole.householdMember,
  });

  HouseholdRole cached;
  final HouseholdRole served;

  /// How often [refresh] ran.
  int refreshes = 0;

  final _changes = StreamController<List<Household>>.broadcast();

  /// The cached households, which say so again each time [refresh] ends.
  Stream<List<Household>> get households => _changes.stream;

  Future<HouseholdRole?> roleIn(String householdId) async => cached;

  /// Reads the households again: the cache then holds the [served] role.
  Future<void> refresh() async {
    refreshes++;
    cached = served;
    _changes.add([
      Household(
        id: 'h-1',
        name: 'The Smiths',
        createdAt: kItemInstant,
        updatedAt: kItemInstant,
      ),
    ]);
  }

  Future<void> close() => _changes.close();
}
