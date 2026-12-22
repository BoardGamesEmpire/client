/// The analytics event catalog, the service contract that records it (#17),
/// and the recorder features call it through (#976). The only service so far
/// discards what it is given: there is no storage, consent, device id or
/// transport behind it.
library;

export 'src/analytics_event.dart';
export 'src/analytics_recorder.dart';
export 'src/analytics_service.dart';
export 'src/analytics_value.dart';
export 'src/disabled_analytics_service.dart';
