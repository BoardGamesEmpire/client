/// `Reach` alone, without the rest of the domain library.
///
/// It exists for `ui`: its goldens run in CI without code generation, and
/// `domain.dart` exports models whose freezed and JSON part files are not
/// checked in, so it does not compile there. `reach.dart` imports only
/// `freezed_annotation` and has no part files.
library;

export 'src/domain/common/reach.dart';
