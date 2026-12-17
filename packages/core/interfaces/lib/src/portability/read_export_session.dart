import 'package:interfaces/src/orchestration/active_server_scope.dart';
import 'package:interfaces/src/portability/user_data_export_exception.dart';
import 'package:interfaces/src/repositories/auth_repository.dart';
import 'package:models/dto.dart';

/// The signed-in session an export of [server] reads from, or the
/// [UserDataExportException] that says why there is none (#91).
///
/// Shared by the bundler and by any exporter that needs the session, so that
/// a session that is gone, or can't be read, ends the export the same way
/// whichever of them meets it.
///
/// Throws [ExportNotAuthenticatedException] when there is no cached session,
/// and [ExportSessionUnavailableException], with the original stack trace,
/// when reading it fails. That is any [Exception], not only an
/// `AuthException`: native reads the keychain, and a locked one throws a raw
/// `PlatformException`. An [Error] is a bug and propagates.
Future<AuthResponse> readExportSession(ActiveServer server) async {
  final repository = server.container.get<AuthRepository>();
  final AuthResponse? session;
  try {
    session = await repository.getCachedSession();
  } on Exception catch (error, stackTrace) {
    Error.throwWithStackTrace(
      ExportSessionUnavailableException(cause: error),
      stackTrace,
    );
  }
  if (session == null) throw const ExportNotAuthenticatedException();
  return session;
}
