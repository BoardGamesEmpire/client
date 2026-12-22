import 'package:di/di.dart' show LocalClockService;
import 'package:drift_storage/drift_storage.dart';
import 'package:models/domain.dart';

/// Caches [householdId] in [db] with [userId] as its member, as the household
/// hydrate does. The cache takes a household's event list only for a member of
/// it (#779).
Future<void> cacheMembership(
  ServerDatabase db, {
  required String userId,
  required String householdId,
}) async {
  const clock = LocalClockService();
  final households = HouseholdRepositoryImpl(
    db: db,
    currentUserId: () => userId,
    syncQueue: SyncQueueRepositoryImpl(db, clock, userId: userId),
    clock: clock,
  );
  final at = DateTime.utc(2026, 10);
  await households.cacheHouseholdWithRoster(
    Household(id: householdId, name: 'Den', createdAt: at, updatedAt: at),
    [
      HouseholdMember(
        id: 'member-$userId',
        userId: userId,
        householdId: householdId,
        role: HouseholdRole.householdMember,
        createdAt: at,
        updatedAt: at,
      ),
    ],
    ticket: households.readTicket(),
  );
}
