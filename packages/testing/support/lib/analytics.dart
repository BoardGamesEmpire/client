/// Test doubles for analytics (#976): an `AnalyticsService` that keeps what a
/// bloc or screen records, and a recorder for the suites that don't look.
///
/// Needs only `analytics`, which is pure Dart, so it is separate from
/// `widgets.dart` for the same reason `network.dart` is (#354).
library;

export 'src/analytics/recorded_analytics.dart';
