import 'package:equatable/equatable.dart';

/// Whose switch, permissions and settings a plugin request is about (#237,
/// #1241).
///
/// The server has routes of its own for each kind, and this value chooses
/// between them.
sealed class PluginUnit extends Equatable {
  const PluginUnit();

  @override
  List<Object?> get props => const [];
}

/// The server itself, which a server admin answers for.
final class PluginServerUnit extends PluginUnit {
  const PluginServerUnit();
}

/// One household, which its owners and admins answer for.
final class PluginHouseholdUnit extends PluginUnit {
  const PluginHouseholdUnit(this.householdId);

  final String householdId;

  @override
  List<Object?> get props => [householdId];
}

/// The signed-in user.
final class PluginUserUnit extends PluginUnit {
  const PluginUserUnit();
}
