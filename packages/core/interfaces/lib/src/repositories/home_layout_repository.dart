import 'package:models/domain.dart';

/// The signed-in user's customized Home layout (#1369).
///
/// Per user, on this device, and not synced yet (#1371): a shared device's
/// users each keep their own, and a user who never customized has none, so
/// Home follows the default.
abstract class HomeLayoutRepository {
  /// The signed-in user's saved layout, then each change; null while they
  /// have none.
  Stream<HomeLayout?> watch();

  /// Replaces the saved layout. A layout with no entries is the same as
  /// [clear]: an empty saved layout can't be told from a garbled one, so it
  /// isn't kept.
  ///
  /// Fails with [ArgumentError], naming the entry, when an entry's
  /// `settings` isn't the text `jsonEncode` gives for a value other than
  /// null, and then keeps what was saved. So the layout [watch] gives back
  /// equals the one written.
  Future<void> write(HomeLayout layout);

  /// Deletes it, so the user follows the default again.
  Future<void> clear();
}
