import 'package:analytics/analytics.dart';
import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  late _KeptEvents service;
  late List<Object> errors;

  setUp(() {
    service = _KeptEvents();
    errors = [];
  });

  AnalyticsRecorder recorder({
    bool Function()? isLive,
    AnalyticsService? to,
  }) => AnalyticsRecorder(
    service: to ?? service,
    isLive: isLive ?? () => true,
    onError: (error, _) => errors.add(error),
  );

  /// An event whose id isn't one the catalog takes.
  AnalyticsEvent malformed() => CollectionGameAdded(
    platformGameId: 'pg_1',
    medium: GameMedium.physical,
  );

  group('AnalyticsRecorder (#976)', () {
    test('records the event it builds', () {
      recorder().record(HouseholdCreated.new);

      expect(service.events, [isA<HouseholdCreated>()]);
      expect(errors, isEmpty);
    });

    test('builds and records nothing once the session has ended', () {
      var built = false;
      recorder(isLive: () => false).record(() {
        built = true;
        return const HouseholdCreated();
      });

      expect(built, isFalse);
      expect(service.events, isEmpty);
      expect(errors, isEmpty);
    });

    test('asks whether the session is live at each record', () {
      var live = true;
      final bound = recorder(isLive: () => live)..record(HouseholdCreated.new);
      live = false;
      bound.record(HouseholdCreated.new);

      expect(service.events, hasLength(1));
    });

    test('reports an event that cannot be built, and does not throw', () {
      expect(() => recorder().record(malformed), returnsNormally);

      expect(service.events, isEmpty);
      expect(errors, [isA<ArgumentError>()]);
    });

    test('reports a service that throws, and does not throw', () {
      expect(
        () => recorder(to: _ThrowingService()).record(HouseholdCreated.new),
        returnsNormally,
      );

      expect(errors, [isA<StateError>()]);
    });

    test('a build error with no onError is swallowed', () {
      final silent = AnalyticsRecorder(service: service, isLive: () => true);

      expect(() => silent.record(malformed), returnsNormally);
      expect(service.events, isEmpty);
    });
  });
}

final class _KeptEvents implements AnalyticsService {
  final List<AnalyticsEvent> events = [];

  @override
  void record(AnalyticsEvent event) => events.add(event);
}

final class _ThrowingService implements AnalyticsService {
  @override
  void record(AnalyticsEvent event) => throw StateError('broken');
}
