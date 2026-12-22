import 'package:analytics/src/analytics_event.dart';
import 'package:analytics/src/analytics_service.dart';

/// Records events for one user session (#976).
///
/// Features take this rather than the [AnalyticsService]. The service is
/// device-global and [AnalyticsService.record] takes no server, so an action
/// that settles after the user switched servers would count for the new one,
/// and could name the old server's game to it. This drops such an event.
///
/// It also keeps recording from ever breaking the action recorded: an event
/// that can't be built, as when a server's id isn't one the catalog takes, is
/// reported and goes no further.
final class AnalyticsRecorder {
  /// `isLive` says whether the session is still the user's, and is asked at
  /// each [record]. `onError` is told what went wrong, and must not throw.
  /// An [ArgumentError] from the catalog prints the value it refused, so a
  /// log should name the error's type alone.
  const AnalyticsRecorder({
    required this._service,
    required this._isLive,
    this._onError,
  });

  final AnalyticsService _service;
  final bool Function() _isLive;
  final void Function(Object error, StackTrace stackTrace)? _onError;

  /// Records the event [build] makes. Never throws. Once the session has
  /// ended it does nothing, and [build] isn't called.
  void record(AnalyticsEvent Function() build) {
    try {
      if (!_isLive()) return;
      _service.record(build());
      // An ArgumentError is an Error, not an Exception.
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace);
    }
  }
}
