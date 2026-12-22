import 'package:analytics/analytics.dart';

/// An [AnalyticsService] that keeps what it is given, and the
/// [AnalyticsRecorder] that feeds it (#976).
final class RecordedAnalytics implements AnalyticsService {
  /// Whether the [recorder]'s session is still the user's. False ends it.
  bool live = true;

  /// What the [recorder] reported: an event that couldn't be built.
  final List<Object> errors = [];

  /// Each event in the order recorded, as its name under `name` beside its
  /// properties as a transport would send them.
  final List<Map<String, Object>> recorded = [];

  /// Records here while [live].
  late final AnalyticsRecorder recorder = AnalyticsRecorder(
    service: this,
    isLive: () => live,
    onError: (error, _) => errors.add(error),
  );

  @override
  void record(AnalyticsEvent event) => recorded.add({
    'name': event.name,
    for (final MapEntry(:key, :value) in event.properties.entries)
      key: value.wireValue,
  });
}

/// A recorder for a test that doesn't look at analytics. Records nothing.
const AnalyticsRecorder noAnalytics = AnalyticsRecorder(
  service: DisabledAnalyticsService(),
  isLive: _never,
);

bool _never() => false;
