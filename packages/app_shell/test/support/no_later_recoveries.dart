import 'package:app_shell/app_shell.dart';
import 'package:models/domain.dart';

/// For the `MockCubit` stand-ins of `AppBootstrapCubit`, whose unstubbed
/// getters return null: the recovery notice listens to this one from the
/// first build, and no rebuild after boot happens in these tests.
///
/// It also answers the two things the router reads when it shows the failure
/// screen (#55, #953): the platform's scope, which is native's, and a
/// classifier that finds nothing to say.
mixin NoLaterRecoveries {
  Stream<List<ServerConfig>> get laterRecoveries => const Stream.empty();

  LocalDataScope get localDataScope => LocalDataScope.device;

  FailureKind classifyFailure(Object error) => const OtherFailure();
}
