import 'package:network_interface/src/plugin_refusal.dart';

/// Base class for every plugin remote failure.
sealed class PluginRemoteException implements Exception {
  const PluginRemoteException(this.message, {this.statusCode, this.cause});

  final String message;

  /// The HTTP status, when the failure carried a response.
  final int? statusCode;

  /// The underlying error, when there was one.
  final Object? cause;

  @override
  String toString() =>
      // toString names the concrete subclass, so it needs the runtime type.
      // ignore: no_runtimetype_tostring
      '$runtimeType(message: $message, statusCode: $statusCode)';
}

/// The caller may not do this: a 403 from the API itself.
final class PluginForbiddenException extends PluginRemoteException {
  const PluginForbiddenException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The server has no plugin with that slug.
final class PluginNotFoundException extends PluginRemoteException {
  const PluginNotFoundException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The plugin was uninstalled.
final class PluginUninstalledException extends PluginRemoteException {
  const PluginUninstalledException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The server refused the request and coded why.
final class PluginRefusedException extends PluginRemoteException {
  const PluginRefusedException(
    this.refusal, {
    String message = 'The server refused the plugin request',
    super.statusCode,
    super.cause,
  }) : super(message);

  final PluginRefusal refusal;
}

/// The server refused the request without a code, or answered something the
/// client can't read. Sending it again will not change that.
final class PluginPermanentException extends PluginRemoteException {
  const PluginPermanentException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The request did not get an answer from the API that says anything about it.
/// Trying again later may work.
final class PluginTransientException extends PluginRemoteException {
  const PluginTransientException(
    super.message, {
    super.statusCode,
    super.cause,
  });
}

/// The caller stopped posting a plugin artifact before the server answered.
/// The server may have it all the same.
final class PluginPostCancelledException extends PluginRemoteException {
  const PluginPostCancelledException(super.message, {super.cause});
}
