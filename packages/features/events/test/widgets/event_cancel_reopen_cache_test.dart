import 'package:bge_test_support/analytics.dart';
import 'package:bge_test_support/session.dart';
import 'package:di/di.dart' show LocalClockService;
import 'package:drift_storage/drift_storage.dart';
import 'package:drift_storage/drift_storage_native.dart'
    show inMemoryServerDatabase;
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';
import '../support/fake_event_remote.dart';

/// A cancel and then a reopen, each with the read after it failing, so the
/// cache is all the screens have (#724). The real repository, since what it
/// writes beside the event's row is the point.
void main() {
  final now = DateTime.utc(2026, 10, 23, 18);

  testWidgets('a cancel then a reopen, neither read again, leaves the event '
      'in Planning and off the home shelf (#724)', (tester) async {
    final db = inMemoryServerDatabase();
    addTearDown(db.close);
    const clock = LocalClockService();
    final repository = EventRepositoryImpl(
      db,
      userId: 'user-me',
      syncQueue: SyncQueueRepositoryImpl(db, clock, userId: 'user-me'),
      clock: clock,
    );
    final event = item('e-1').event;
    final snapshot = EventSnapshot(
      event: event,
      occurrences: [
        confirmed(
          'o-1',
          DateTime.utc(2026, 10, 30, 19),
        ).copyWith(eventId: 'e-1'),
      ],
      attendees: [
        attendance(EventParticipationStatus.attending)
            .copyWith(eventId: 'e-1', role: EventRole.host),
      ],
    );
    await repository.cacheEvent(
      snapshot,
      source: EventAccessSource.attending,
      ticket: repository.readTicket(),
    );

    // The read as the screen opens answers. Every one after it fails.
    var reads = 0;
    final remote = FakeEventRemote.detail(
      (_) => reads++ == 0
          ? snapshot
          : throw const EventRemoteTransientException('offline'),
      statusWritten: (request) => request.call == 'cancel'
          ? event.copyWith(status: EventStatus.cancelled, cancelledAt: now)
          : event,
    );
    final hydration = EventHydrationStatus()
      ..finished(EventHydrateOutcome.complete);
    addTearDown(hydration.close);

    Widget app(Widget home) => MaterialApp(
      theme: BgeTheme.light(),
      localizationsDelegates: EventsLocalizations.localizationsDelegates,
      supportedLocales: EventsLocalizations.supportedLocales,
      home: home,
    );
    Widget shelf() => app(
      Scaffold(
        body: UpcomingEventsSection(
          repository: repository,
          hydration: hydration.watch(),
          onOpenEvents: (_) {},
          now: () => now,
        ),
      ),
    );
    final onShelf = find.byKey(UpcomingEventsSection.rowKey('e-1'));

    Future<void> press(Key key) async {
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    expect(onShelf, findsOneWidget);

    await tester.pumpWidget(
      app(
        EventDetailScreen(
          eventId: 'e-1',
          repository: repository,
          session: FakeSessionLease(),
          analytics: RecordedAnalytics().recorder,
          remote: remote,
          onBack: (_) {},
          now: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The header's line: the event's type, then where it stands.
    Finder header(String status) => find.text('Casual gathering · $status');
    expect(header('Scheduled'), findsOneWidget);

    await press(EventDetailScreen.moreActionsKey);
    await press(EventDetailScreen.cancelKey);
    await press(EventDetailScreen.cancelConfirmKey);
    expect(reads, 2);
    expect(header('Cancelled'), findsOneWidget);

    await press(EventDetailScreen.moreActionsKey);
    await press(EventDetailScreen.reopenKey);
    await press(EventDetailScreen.reopenConfirmKey);
    expect(reads, 3);
    expect(header('Planning'), findsOneWidget);

    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    expect(onShelf, findsNothing);

    // Drift puts off closing a watch by a timer, which the test must not end
    // with.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
