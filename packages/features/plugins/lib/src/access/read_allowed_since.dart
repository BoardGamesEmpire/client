import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// Whether [access] has answered again since [sentUnder], the answer a refused
/// plugin read went out under, and the newer answer allows read (#456).
///
/// An answer that lands while a read is out is no change by the time the
/// refusal comes, and the ask the refusal sets off finds that same answer, so
/// nothing says it changed. A screen reads again on this instead, once.
///
/// Compared by identity: a repository keeps an answer only when it differs
/// from the last, so [CallerAccessRepository.current] is still [sentUnder]
/// itself exactly when nothing has landed since.
bool readAllowedSince(CallerAccessRepository? access, CallerAccess? sentUnder) {
  final current = access?.current;
  return current != null &&
      !identical(current, sentUnder) &&
      current.allows(ResourceType.plugin, AccessAction.read);
}
