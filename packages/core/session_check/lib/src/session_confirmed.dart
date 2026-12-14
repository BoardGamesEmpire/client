import 'package:observability/observability.dart';

/// Whether the session is still this user's: [confirm] said yes, or there is
/// none to ask (native). A no is logged at info, a throw at warn and read as
/// no, each led by what the check [stopped].
///
/// The check exists so that a screen or pass whose answer came back after the
/// session moved to another user writes nothing and sends nothing on that
/// user's behalf (#432). The guard behind `confirmSession` never throws, but
/// the callback is the caller's to supply and nothing may escape from here.
///
/// One function, so there is one place that says what a refused check logs
/// (#630). [context] rides on whichever line is logged.
Future<bool> sessionConfirmed(
  Future<bool> Function()? confirm, {
  required BgeLogger logger,
  required String stopped,
  Map<String, Object?>? context,
}) async {
  if (confirm == null) return true;

  final bool confirmed;
  try {
    confirmed = await confirm();
  } on Object catch (error, stackTrace) {
    logger.warn(
      '$stopped: the session could not be checked',
      error: error,
      stackTrace: stackTrace,
      context: context,
    );
    return false;
  }
  if (!confirmed) {
    logger.info(
      "$stopped: the session could not be confirmed as this user's",
      context: context,
    );
  }
  return confirmed;
}
