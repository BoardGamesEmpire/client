import 'dart:async';

import 'package:bge_test_support/analytics.dart';
import 'package:bge_test_support/session.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/detail/event_check_in_outcome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show ReadContext;
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';
import '../support/fake_event_check_in_server.dart';
import '../support/fake_event_remote.dart';

class _MockEventRepository extends Mock implements EventRepository {}

const _onlineOnlyCopy = "Available when you're online";
const _waitsForHost = 'You can check in once a host opens this date.';
const _tooLate = "It's too late to check in to this date.";
const _alreadyEnded = 'This date has already ended.';
const _notGoing =
    "You said you're not going. To check in, change your answer on the "
    "event's page.";
const _changed =
    'This date changed meanwhile, so nothing was saved. Look at it again '
    'before you try again.';
const _dateChanged =
    'This date changed meanwhile. Check it below before trying again.';
const _undoRefused = "You can't undo check-ins on this date.";
const _otherRefused = "You can't check other people in to this date.";
const _gone = "This date isn't on the event any more.";

/// The date's start: 10 November 2026 at 19:00 on the device.
final _start = DateTime(2026, 11, 10, 19);

final Event _event = item(
  'e-1',
  title: 'Friday games',
  location: 'The Mill',
).event.copyWith(status: EventStatus.scheduled);

/// The date `o-1`, called Finals, confirmed and not open yet.
EventOccurrence _date() =>
    confirmed(
      'o-1',
      _start,
      end: DateTime(2026, 11, 10, 23),
    ).copyWith(
      eventId: 'e-1',
      label: 'Finals',
      liveState: OccurrenceLiveState.notOpen,
    );

/// When a live date in these tests ends by itself.
final _endsAt = DateTime(2026, 11, 11, 2);

EventOccurrence _live() => liveUntil(_date(), _endsAt);

EventAttendee _person(
  String id, {
  String? name,
  String? guest,
  EventParticipationStatus status = EventParticipationStatus.attending,
}) => EventAttendee(
  id: id,
  eventId: 'e-1',
  userId: guest == null ? 'user-$id' : null,
  displayName: name,
  guestName: guest,
  status: status,
  createdAt: kItemInstant,
  updatedAt: kItemInstant,
);

/// One date's page end to end (#1302), over a mocked cache that keeps what
/// is written to it, and two scripted servers.
void main() {
  late _MockEventRepository repository;
  late StreamController<EventDetail?> cache;
  late FakeSessionLease lease;
  late FakeEventCheckInServer server;
  late ValueNotifier<bool> offline;
  late int leaves;

  /// The page's clock, which a test moves on.
  late DateTime clock;

  /// What the server holds of the event, answered to each read of it.
  late EventSnapshot held;

  /// What this device holds.
  late EventDetail? cached;

  late EventRole? role;
  late EventParticipationStatus answer;

  EventAttendee? me() => role == null
      ? null
      : attendance(answer).copyWith(role: role, eventId: 'e-1');

  EventDetail seen(EventSnapshot snapshot) =>
      EventDetail(snapshot: snapshot, attendance: me());

  void store(EventDetail? next) {
    cached = next;
    cache.add(next);
  }

  /// Puts [date] on the server and this device.
  void holding(
    EventOccurrence? date, {
    Event? event,
    List<EventAttendee>? attendees,
  }) {
    held = EventSnapshot(
      event: event ?? _event,
      occurrences: [?date],
      attendees: attendees,
    );
    cached = seen(held);
  }

  setUpAll(() {
    registerFallbackValue(EventSnapshot(event: _event, occurrences: const []));
    registerFallbackValue(EventAccessSource.read);
    registerFallbackValue(_date());
  });

  setUp(() {
    repository = _MockEventRepository();
    cache = StreamController<EventDetail?>.broadcast();
    lease = FakeSessionLease();
    server = FakeEventCheckInServer.listing(const []);
    offline = ValueNotifier(false);
    leaves = 0;
    clock = _start;
    role = EventRole.participant;
    answer = EventParticipationStatus.attending;
    holding(_date());

    when(() => repository.readTicket()).thenReturn(1);
    when(() => repository.lastWrite(any())).thenAnswer((_) async => 7);
    when(() => repository.watchEvent(any())).thenAnswer((_) async* {
      yield cached;
      yield* cache.stream;
    });
    when(
      () => repository.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((invocation) async {
      store(seen(invocation.positionalArguments.first as EventSnapshot));
      return true;
    });
    when(() => repository.cacheOccurrence(any())).thenAnswer((
      invocation,
    ) async {
      final date = invocation.positionalArguments.single as EventOccurrence;
      store(
        seen(
          EventSnapshot(
            event: cached!.snapshot.event,
            occurrences: [date],
            attendees: cached!.snapshot.attendees,
          ),
        ),
      );
      return true;
    });
    when(
      () => repository.forgetEvent(
        any(),
        lastWrite: any(named: 'lastWrite'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((_) async {
      store(null);
      return true;
    });
  });

  tearDown(() {
    unawaited(cache.close());
    offline.dispose();
  });

  /// A server answering each read of the event with what it holds, and a
  /// date write with [written].
  FakeEventRemote events({
    EventOccurrence Function(EventDateRequest request)? written,
  }) => FakeEventRemote.detail(
    (_) => held,
    dateWritten: (request) {
      final date = written!(request);
      held = EventSnapshot(
        event: held.event,
        occurrences: [date],
        attendees: held.attendees,
      );
      return date;
    },
  );

  Widget harness({
    FakeEventRemote? remote,
    Future<bool> Function()? confirmSession,
    TextScaler? textScaler,
    ThemeData? theme,
  }) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    locale: const Locale('en', 'US'),
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    builder: (context, child) => ValueListenableBuilder<bool>(
      valueListenable: offline,
      builder: (context, offline, _) => BgeConnectivityScope(
        offline: offline,
        noticeShowing: offline,
        onlineOnlyReason: _onlineOnlyCopy,
        child: textScaler == null
            ? child!
            : MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: child!,
              ),
      ),
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => EventDateScreen(
                eventId: 'e-1',
                occurrenceId: 'o-1',
                repository: repository,
                remote: remote ?? events(),
                checkIns: server,
                confirmSession: confirmSession,
                session: lease,
                analytics: RecordedAnalytics().recorder,
                viewerUserId: () => 'user-me',
                now: () => clock,
                onLeave: (context) {
                  leaves++;
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );

  Future<void> open(
    WidgetTester tester, {
    FakeEventRemote? remote,
    Future<bool> Function()? confirmSession,
    TextScaler? textScaler,
  }) async {
    await tester.pumpWidget(
      harness(
        remote: remote,
        confirmSession: confirmSession,
        textScaler: textScaler,
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder action(EventAction action) =>
      find.byKey(EventDateScreen.actionKey(action));

  /// Brings [finder] into view, building its row first where the list hasn't.
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        100,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(finder);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await reveal(tester, finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder inDialog(String text) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text(text),
  );

  Finder inOutcome(String text) => find.descendant(
    of: find.byKey(EventDateScreen.outcomeKey),
    matching: find.text(text),
  );

  bool enabled(WidgetTester tester, Key key) =>
      tester.widget<ButtonStyleButton>(find.byKey(key)).enabled;

  bool dismissFocused(WidgetTester tester) => tester
      .widget<TextButton>(find.byKey(EventDateScreen.dismissKey))
      .focusNode!
      .hasPrimaryFocus;

  /// Whether focus is on the page's title, and not on a scope around it.
  bool titleFocused() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    bool holds(Finder finder) => find
        .descendant(
          of: find.byElementPredicate((e) => e == focused),
          matching: finder,
        )
        .evaluate()
        .isNotEmpty;
    return holds(find.text('Event date')) && !holds(find.byType(BackButton));
  }

  void focusOn(WidgetTester tester, Finder button) {
    final label = find.descendant(of: button, matching: find.byType(Text));
    Focus.of(tester.element(label.first)).requestFocus();
  }

  group('the page', () {
    testWidgets('names the date, its event, its time and its place', (
      tester,
    ) async {
      await open(tester);

      expect(find.text('Finals'), findsOneWidget);
      expect(find.text('Friday games'), findsOneWidget);
      expect(find.text('until 11:00 PM'), findsOneWidget);
      expect(find.text('The Mill'), findsOneWidget);
      expect(
        tester
            .getSemantics(find.text('Finals'))
            .getSemanticsData()
            .headingLevel,
        2,
      );
    });

    testWidgets("a date's own place stands in for the event's", (
      tester,
    ) async {
      holding(_date().copyWith(location: 'The Annexe'));
      await open(tester);

      expect(find.text('The Annexe'), findsOneWidget);
      expect(find.text('The Mill'), findsNothing);
    });

    testWidgets('its place is a link of its own, whichever it is', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      for (final (own, shown) in [
        ('The Annexe', 'The Annexe'),
        (null, 'The Mill'),
      ]) {
        holding(_date().copyWith(location: own));
        // Its own navigator each time, back at the page that opens it.
        await tester.pumpWidget(const SizedBox.shrink());
        await open(tester);

        // Outside the date's one node (#526).
        expect(
          tester.getSemantics(find.text('Friday games')).label,
          isNot(contains(shown)),
        );
        expect(
          tester.getSemantics(
            find.ancestor(of: find.text(shown), matching: find.byType(InkWell)),
          ),
          isSemantics(
            label: shown,
            hint: 'Opens in a maps app',
            isLink: true,
            hasTapAction: true,
          ),
        );
        expect(find.byTooltip('Copy the venue'), findsOneWidget);
      }
      handle.dispose();
    });

    testWidgets('with no place anywhere there is no link', (tester) async {
      holding(_date(), event: _event.copyWith(location: ' '));
      await open(tester);

      expect(find.byType(BgeTextLink), findsNothing);
      expect(find.byTooltip('Copy the venue'), findsNothing);
    });

    testWidgets('a live date says so in words', (tester) async {
      holding(_live());
      await open(tester);

      expect(find.textContaining('Live now'), findsOneWidget);
    });

    testWidgets('a date nobody has opened says so, not that it is confirmed', (
      tester,
    ) async {
      await open(tester);

      expect(find.text('Not yet open'), findsOneWidget);
      expect(find.text('Confirmed'), findsNothing);
    });

    testWidgets('a date with no start says it is not yet open', (tester) async {
      holding(_date().copyWith(startDate: null, endDate: null));
      await open(tester);

      expect(find.text('Not yet open'), findsOneWidget);
    });

    testWidgets('once it can no longer be opened, a date stops saying yet', (
      tester,
    ) async {
      // The window closes 12 hours after the 11 PM end.
      clock = DateTime(2026, 11, 11, 11);
      await open(tester);

      expect(find.text('Not yet open'), findsNothing);
      expect(find.text('Confirmed'), findsOneWidget);
    });

    testWidgets('a date whose live state is not known claims neither', (
      tester,
    ) async {
      holding(_date().copyWith(liveState: OccurrenceLiveState.unknown));
      await open(tester);

      expect(find.text('Not yet open'), findsNothing);
      expect(find.text('Confirmed'), findsOneWidget);
    });
  });

  group('a host', () {
    setUp(() => role = EventRole.host);

    testWidgets('opens, ends and reopens the date', (tester) async {
      final remote = events(
        written: (request) => switch (request.call) {
          'end' => endedAt(_date(), clock),
          _ => _live(),
        },
      );
      await open(tester, remote: remote);

      await tap(tester, action(EventAction.openDate));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tap(tester, inDialog('Open date'));
      expect(action(EventAction.openDate), findsNothing);
      expect(find.textContaining('Live now'), findsOneWidget);
      expect(find.byKey(EventDateScreen.outcomeKey), findsOneWidget);

      await tap(tester, action(EventAction.endLiveDate));
      await tap(tester, inDialog('End date'));
      expect(action(EventAction.endLiveDate), findsNothing);

      // Reopening asks nothing.
      await tap(tester, action(EventAction.reopenDate));
      expect(find.byType(AlertDialog), findsNothing);
      expect(action(EventAction.endLiveDate), findsOneWidget);
    });

    testWidgets('an attendee is offered none of it', (tester) async {
      role = EventRole.participant;
      holding(_live());
      await open(tester);

      expect(action(EventAction.openDate), findsNothing);
      expect(action(EventAction.endLiveDate), findsNothing);
    });

    testWidgets('a host checks in a guest, then undoes it after being asked', (
      tester,
    ) async {
      holding(
        _live(),
        attendees: [
          me()!,
          _person('att-g', guest: 'Grandpa'),
          _person('att-b', name: 'Bea'),
        ],
      );
      server
        ..listing([checkInRow('b', name: 'Bea')])
        ..onCheckIn = (attendeeId) async {
          final row = checkInRow('g', attendeeId: attendeeId, guest: 'Grandpa');
          server.listing([checkInRow('b', name: 'Bea'), row]);
          return row;
        };
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));
      // The one already here, and the host, aren't on the list.
      expect(find.byKey(EventDateScreen.personKey('att-b')), findsNothing);
      expect(find.byKey(EventDateScreen.personKey('att-me')), findsNothing);
      await tap(tester, find.byKey(EventDateScreen.personKey('att-g')));

      expect(server.writes, ['checkIn(e-1, o-1, att-g)']);
      expect(inOutcome('Grandpa is checked in.'), findsOneWidget);
      expect(find.text("Who's here (2)"), findsOneWidget);

      server.onUndo = (_) async =>
          server.listing([checkInRow('b', name: 'Bea')]);
      await tap(tester, find.byKey(EventDateScreen.undoKey('g')));
      expect(find.text("Undo Grandpa's check-in?"), findsOneWidget);
      expect(find.text("They'll no longer show as here."), findsOneWidget);
      expect(server.writes, hasLength(1));

      await tap(tester, find.byKey(EventDateScreen.undoConfirmKey));
      expect(server.writes.last, 'undo(e-1, o-1, g)');
      expect(inOutcome("Grandpa's check-in is undone."), findsOneWidget);
      expect(find.text("Who's here (1)"), findsOneWidget);
    });

    testWidgets('keeping a check-in sends nothing', (tester) async {
      holding(_live());
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.undoKey('b')));
      await tap(tester, find.text('Keep it'));

      expect(server.writes, isEmpty);
      expect(find.text('Bea'), findsOneWidget);
    });

    for (final other in [
      EventRole.moderator,
      EventRole.participant,
      EventRole.spectator,
    ]) {
      testWidgets('a ${other.name} checks nobody else in and undoes nothing', (
        tester,
      ) async {
        role = other;
        holding(_live(), attendees: [_person('att-g', guest: 'Grandpa')]);
        server.listing([checkInRow('b', name: 'Bea')]);
        await open(tester);

        expect(find.text('Bea'), findsOneWidget);
        expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsNothing);
        expect(find.text('Undo'), findsNothing);
      });
    }

    testWidgets('the people to check in say so while the roster is unread', (
      tester,
    ) async {
      holding(_live());
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));

      expect(
        find.text(
          "Who's coming hasn't loaded yet. Refresh this page, then try again.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('the people to check in say so when everybody is in', (
      tester,
    ) async {
      holding(_live(), attendees: [_person('att-b', name: 'Bea')]);
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));

      expect(
        find.text('Everyone else on this event is already checked in.'),
        findsOneWidget,
      );
    });

    testWidgets('a host alone on the event has nobody else to check in', (
      tester,
    ) async {
      holding(_live(), attendees: [me()!]);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));

      expect(
        find.text("There's nobody else on this event to check in."),
        findsOneWidget,
      );
    });

    testWidgets('someone with no name is checked in as Someone', (
      tester,
    ) async {
      holding(_live(), attendees: [_person('att-x')]);
      server.onCheckIn = (id) async => checkInRow('x', attendeeId: id);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));
      await tap(tester, find.byKey(EventDateScreen.personKey('att-x')));

      expect(inOutcome('Someone is checked in.'), findsOneWidget);
    });

    testWidgets('a dialog left open past the end sends nothing and says so', (
      tester,
    ) async {
      holding(_live(), attendees: [_person('att-g', guest: 'Grandpa')]);
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.undoKey('b')));
      clock = _endsAt;
      await tap(tester, find.byKey(EventDateScreen.undoConfirmKey));

      expect(server.writes, isEmpty);
      expect(inOutcome(_alreadyEnded), findsOneWidget);
    });

    testWidgets('people left open past the end send nothing and say so', (
      tester,
    ) async {
      holding(_live(), attendees: [_person('att-g', guest: 'Grandpa')]);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));
      clock = _endsAt;
      await tap(tester, find.byKey(EventDateScreen.personKey('att-g')));

      expect(server.writes, isEmpty);
      expect(inOutcome(_alreadyEnded), findsOneWidget);
    });

    testWidgets('an End left open past the end sends nothing and says so', (
      tester,
    ) async {
      holding(_live());
      await open(tester);

      await tap(tester, action(EventAction.endLiveDate));
      clock = _endsAt;
      await tap(tester, inDialog('End date'));

      expect(inOutcome(_alreadyEnded), findsOneWidget);
    });

    testWidgets('a role lost under the dialog is not told as an ended date', (
      tester,
    ) async {
      holding(_live());
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.undoKey('b')));
      role = EventRole.participant;
      store(seen(held));
      clock = _endsAt;
      await tap(tester, find.byKey(EventDateScreen.undoConfirmKey));

      expect(server.writes, isEmpty);
      expect(inOutcome(_undoRefused), findsOneWidget);
    });

    for (final (change, status, undo, other) in [
      ('a lost role', EventStatus.scheduled, _undoRefused, _otherRefused),
      (
        'a lost role and a cancelled event',
        EventStatus.cancelled,
        _changed,
        _changed,
      ),
    ]) {
      testWidgets('an undo dropped for $change says so (#722)', (tester) async {
        holding(_live());
        server.listing([checkInRow('b', name: 'Bea')]);
        await open(tester);

        await tap(tester, find.byKey(EventDateScreen.undoKey('b')));
        role = EventRole.guest;
        store(
          seen(held.copyWith(event: held.event.copyWith(status: status))),
        );
        await tap(tester, find.byKey(EventDateScreen.undoConfirmKey));

        expect(server.writes, isEmpty);
        expect(inOutcome(undo), findsOneWidget);
      });

      testWidgets("someone else's check-in dropped for $change says so "
          '(#722)', (tester) async {
        holding(_live(), attendees: [_person('b', name: 'Bea')]);
        await open(tester);

        await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));
        role = EventRole.guest;
        store(
          seen(held.copyWith(event: held.event.copyWith(status: status))),
        );
        await tap(tester, find.byKey(EventDateScreen.personKey('b')));

        expect(server.writes, isEmpty);
        expect(inOutcome(other), findsOneWidget);
      });
    }
  });

  group('the viewer', () {
    testWidgets(
      'an attendee checks themselves in, and the page says so to a screen '
      'reader',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final sent = Completer<EventCheckIn>();
        holding(_live());
        server.onCheckIn = (_) => sent.future;
        await open(tester);

        await tester.tap(find.byKey(EventDateScreen.checkInKey));
        await tester.pump();
        await tester.pump();
        expect(find.text('Checking you in\u{2026}'), findsOneWidget);

        final mine = checkInRow('m', attendeeId: 'att-me', at: _start);
        server.listing([mine]);
        sent.complete(mine);
        await tester.pumpAndSettle();

        expect(server.writes, ['checkIn(e-1, o-1, self)']);
        expect(
          find.text("You're checked in, since 7:00 PM"),
          findsOneWidget,
        );
        expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
        expect(
          tester.getSemantics(inOutcome("You're checked in.")),
          isSemantics(isLiveRegion: true),
        );
        semantics.dispose();
      },
    );

    testWidgets('a check-in that is too early says when it opens', (
      tester,
    ) async {
      final opensAt = DateTime(2026, 11, 10, 17);
      clock = DateTime(2026, 11, 10, 9);
      server.onCheckIn = (_) async => throw checkInRefused(
        EventWriteConflictException.checkInNotOpenYet,
        opensAt: opensAt,
      );
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInKey));

      final said = find.descendant(
        of: find.byKey(EventDateScreen.outcomeKey),
        matching: find.textContaining('Check-in to this date opens'),
      );
      expect(tester.widget<Text>(said).data, contains('5:00 PM'));
    });

    testWidgets('a check-in refused with no time waits for a host', (
      tester,
    ) async {
      server.onCheckIn = (_) async =>
          throw checkInRefused(EventWriteConflictException.checkInNotOpenYet);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInKey));

      expect(inOutcome(_waitsForHost), findsOneWidget);
    });

    testWidgets('a check-in that is too late says when it closed', (
      tester,
    ) async {
      server.onCheckIn = (_) async => throw checkInRefused(
        EventWriteConflictException.checkInTooLate,
        closesAt: DateTime(2026, 11, 11, 11),
      );
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInKey));

      final said = find.descendant(
        of: find.byKey(EventDateScreen.outcomeKey),
        matching: find.textContaining('Check-in to this date closed'),
      );
      expect(tester.widget<Text>(said).data, contains('11:00 AM'));
    });

    testWidgets('a check-in too late with no time says only that', (
      tester,
    ) async {
      server.onCheckIn = (_) async =>
          throw checkInRefused(EventWriteConflictException.checkInTooLate);
      await open(tester);

      await tap(tester, find.byKey(EventDateScreen.checkInKey));

      expect(inOutcome(_tooLate), findsOneWidget);
    });

    testWidgets(
      'someone not attending is told to change their answer, not offered '
      'the button',
      (tester) async {
        answer = EventParticipationStatus.notAttending;
        holding(_live());
        await open(tester);

        expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
        expect(find.text(_notGoing), findsOneWidget);
      },
    );

    testWidgets('a date with no time waits for a host to open it', (
      tester,
    ) async {
      holding(_date().copyWith(startDate: null, endDate: null));
      await open(tester);

      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.text(_waitsForHost), findsOneWidget);
    });

    testWidgets('long before the date, check-in is not open yet', (
      tester,
    ) async {
      clock = DateTime(2026, 11);
      await open(tester);

      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.text("Check-in isn't open yet."), findsOneWidget);
    });

    testWidgets('long after a date nobody opened, it is too late', (
      tester,
    ) async {
      clock = DateTime(2026, 11, 20);
      await open(tester);

      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.text(_tooLate), findsOneWidget);
    });

    testWidgets('a viewer not on the event is offered nothing', (tester) async {
      role = null;
      holding(_live());
      await open(tester);

      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.byKey(EventDateScreen.checkInNoteKey), findsNothing);
    });

    testWidgets(
      "before the whole list is read, the page doesn't say whether you're "
      'checked in',
      (tester) async {
        final second = Completer<PaginatedResult<EventCheckIn>>();
        holding(_live());
        final mine = checkInRow('m', attendeeId: 'att-me', at: _start);
        server.onFetch = (page) => page == 1
            ? Future.value(
                checkInPage([checkInRow('b', name: 'Bea')], pages: 2, total: 2),
              )
            : second.future;
        await tester.pumpWidget(harness());
        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.text('Finals'), findsOneWidget);
        expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
        expect(find.byKey(EventDateScreen.checkInNoteKey), findsNothing);
        expect(find.text("Who's here"), findsOneWidget);

        second.complete(checkInPage([mine], page: 2, pages: 2, total: 2));
        await tester.pumpAndSettle();
        expect(
          find.text("You're checked in, since 7:00 PM"),
          findsOneWidget,
        );
      },
    );

    testWidgets('the first check-in makes the date live on the page', (
      tester,
    ) async {
      server.onCheckIn = (_) async {
        final mine = checkInRow('m', attendeeId: 'att-me', at: _start);
        held = EventSnapshot(event: _event, occurrences: [_live()]);
        server.listing([mine]);
        return mine;
      };
      await open(tester);
      expect(find.textContaining('Live now'), findsNothing);

      await tap(tester, find.byKey(EventDateScreen.checkInKey));

      expect(find.textContaining('Live now'), findsOneWidget);
    });

    testWidgets(
      'a check-in left behind that fails is said over the next page',
      (
        tester,
      ) async {
        final sent = Completer<EventCheckIn>();
        server.onCheckIn = (_) => sent.future;
        await open(tester);
        await tester.tap(find.byKey(EventDateScreen.checkInKey));
        await tester.pump();

        Navigator.of(tester.element(find.text('Finals'))).pop();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        sent.completeError(const EventRemoteTransientException('lost'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(
              'A check-in change may not have been saved. Open the date to '
              'look.',
            ),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('changed while the session was checked (#1502)', () {
    /// Holds each session check open while a test sets it.
    Completer<bool>? heldCheck;

    setUp(() => heldCheck = null);

    Future<bool> checkSession() => heldCheck?.future ?? Future.value(true);

    /// Presses [button], has a sync cancel the event while the session is
    /// checked for it, and then says yes.
    Future<void> cancelMidCheck(WidgetTester tester, Finder button) async {
      await reveal(tester, button);
      await tester.pumpAndSettle();
      final check = heldCheck = Completer<bool>();
      await tester.tap(button);
      // Not pumpAndSettle: a write that is out shows a spinner.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      store(
        seen(
          held.copyWith(
            event: held.event.copyWith(status: EventStatus.cancelled),
          ),
        ),
      );
      await tester.pump();
      heldCheck = null;
      check.complete(true);
      await tester.pumpAndSettle();
    }

    testWidgets('a check-in is not sent for an event cancelled meanwhile, and '
        'the banner says so', (tester) async {
      holding(_live());
      await open(
        tester,
        confirmSession: checkSession,
      );
      final reads = server.reads.length;

      await cancelMidCheck(tester, find.byKey(EventDateScreen.checkInKey));

      expect(server.writes, isEmpty);
      expect(inOutcome(_changed), findsOneWidget);
      expect(server.reads, hasLength(reads));
    });

    testWidgets('a reopen is not sent for an event cancelled meanwhile, and '
        'the banner says so', (tester) async {
      role = EventRole.host;
      holding(endedAt(_date(), clock));
      final remote = events(written: (_) => _live());
      await open(
        tester,
        remote: remote,
        confirmSession: checkSession,
      );

      await cancelMidCheck(tester, action(EventAction.reopenDate));

      expect(remote.dateRequests, isEmpty);
      expect(inOutcome(_dateChanged), findsOneWidget);
    });
  });

  group('a page that was left', () {
    Future<void> leave(WidgetTester tester) async {
      Navigator.of(tester.element(find.text('Finals'))).pop();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    Finder said(String text) => find.descendant(
      of: find.byType(SnackBar),
      matching: find.textContaining(text),
    );

    testWidgets('a check-in made as the user leaves still goes, once the '
        'session is confirmed (#1502)', (tester) async {
      Completer<bool>? heldCheck;
      server.onCheckIn = (_) async => checkInRow('m', attendeeId: 'att-me');
      await open(
        tester,
        confirmSession: () => heldCheck?.future ?? Future.value(true),
      );
      final check = heldCheck = Completer<bool>();
      await tester.tap(find.byKey(EventDateScreen.checkInKey));
      await tester.pump();

      await leave(tester);
      expect(find.byType(EventDateScreen), findsNothing);
      expect(server.writes, isEmpty);
      heldCheck = null;
      check.complete(true);
      await tester.pumpAndSettle();

      expect(server.writes, ['checkIn(e-1, o-1, self)']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a first check-in that lands late still reads the event', (
      tester,
    ) async {
      final sent = Completer<EventCheckIn>();
      server.onCheckIn = (_) => sent.future;
      final remote = events();
      await open(tester, remote: remote);
      await tester.tap(find.byKey(EventDateScreen.checkInKey));
      await tester.pump();

      await leave(tester);
      expect(remote.detailRequests, hasLength(1));
      held = EventSnapshot(event: _event, occurrences: [_live()]);
      sent.complete(checkInRow('m', attendeeId: 'att-me'));
      await tester.pumpAndSettle();

      expect(remote.detailRequests, hasLength(2));
      // What it read reached the cache, which the event's screen shows.
      expect(cached!.snapshot.occurrences.single, _live());
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a check-in that lands late, with a read still running, reads '
        'the event after it', (tester) async {
      final sent = Completer<EventCheckIn>();
      server.onCheckIn = (_) => sent.future;
      Completer<EventSnapshot>? running;
      final remote = FakeEventRemote.detail((_) => running?.future ?? held);
      await open(tester, remote: remote);
      await tester.tap(find.byKey(EventDateScreen.checkInKey));
      await tester.pump();
      running = Completer();
      await tester.tap(find.byKey(EventDateScreen.refreshKey));
      await tester.pump();
      expect(remote.detailRequests, hasLength(2));

      await leave(tester);
      sent.complete(checkInRow('m', attendeeId: 'att-me'));
      await tester.pump();
      running.complete(held);
      running = null;
      await tester.pumpAndSettle();

      expect(remote.detailRequests, hasLength(3));
    });

    for (final (moment, gone) in [
      ('the page has gone', true),
      ('the page is still leaving', false),
    ]) {
      testWidgets(
        'a date write whose answer is lost once $moment has the event '
        'read again',
        (tester) async {
          role = EventRole.host;
          holding(_live());
          final sent = Completer<EventOccurrence>();
          final remote = FakeEventRemote.detail(
            (_) => held,
            dateWritten: (_) => sent.future,
          );
          await open(tester, remote: remote);
          await tap(tester, action(EventAction.endLiveDate));
          await tester.tap(inDialog('End date'));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          expect(remote.dateRequests, hasLength(1));

          if (gone) {
            await leave(tester);
          } else {
            Navigator.of(tester.element(find.text('Finals'))).pop();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(remote.detailRequests, hasLength(1));
          // It ended all the same.
          final ended = endedAt(_date(), clock);
          held = EventSnapshot(event: _event, occurrences: [ended]);
          sent.completeError(const EventRemoteTransientException('lost'));
          await tester.pumpAndSettle();

          expect(remote.detailRequests, hasLength(2));
          // Which the event's screen shows.
          expect(cached!.snapshot.occurrences.single, ended);
        },
      );
    }

    testWidgets('a late failure is said even when another write lands after '
        'it', (tester) async {
      role = EventRole.host;
      holding(_live());
      server.listing([
        checkInRow('b', name: 'Bea'),
        checkInRow('c', name: 'Cy'),
      ]);
      final undos = {'b': Completer<void>(), 'c': Completer<void>()};
      server.onUndo = (id) => undos[id]!.future;
      await open(tester);
      for (final id in ['b', 'c']) {
        final undo = find.byKey(EventDateScreen.undoKey(id));
        await reveal(tester, undo);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(undo);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byKey(EventDateScreen.undoConfirmKey));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      // One goes at a time: Cy's waits for Bea's.
      await leave(tester);
      undos['b']!.completeError(const EventRemoteTransientException('lost'));
      await tester.pump();
      undos['c']!.complete();
      await tester.pumpAndSettle();

      expect(server.writes, hasLength(2));

      expect(said('may not have been saved'), findsOneWidget);
    });

    testWidgets('a refusal while the page is still leaving keeps its reason', (
      tester,
    ) async {
      final sent = Completer<EventCheckIn>();
      server.onCheckIn = (_) => sent.future;
      await open(tester);
      await tester.tap(find.byKey(EventDateScreen.checkInKey));
      await tester.pump();

      Navigator.of(tester.element(find.text('Finals'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      sent.completeError(
        checkInRefused(
          EventWriteConflictException.checkInTooLate,
          closesAt: DateTime(2026, 11, 11, 11),
        ),
      );
      await tester.pumpAndSettle();

      expect(said('Check-in to this date closed'), findsOneWidget);
      expect(said('11:00 AM'), findsOneWidget);
    });

    testWidgets('a lost answer while the page is still leaving says only that '
        'it may not have been saved', (tester) async {
      final sent = Completer<EventCheckIn>();
      server.onCheckIn = (_) => sent.future;
      await open(tester);
      await tester.tap(find.byKey(EventDateScreen.checkInKey));
      await tester.pump();

      Navigator.of(tester.element(find.text('Finals'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      sent.completeError(const EventRemoteTransientException('lost'));
      await tester.pumpAndSettle();

      expect(said('may not have been saved'), findsOneWidget);
    });
  });

  group("who's here", () {
    testWidgets('the page counts its people for a screen reader', (
      tester,
    ) async {
      server.listing([
        checkInRow('b', name: 'Bea'),
        checkInRow('c', name: 'Cy'),
      ]);
      await open(tester);

      expect(
        tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .semanticChildCount,
        2,
      );
      expect(
        find.descendant(
          of: find.byType(BgeKeyedSliverList<EventCheckIn>),
          matching: find.text('Cy'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      "an account's row opens nothing and a person with no name reads "
      '"Someone"',
      (tester) async {
        // Neither is on the event's roster any more.
        server.listing([
          checkInRow('b', name: 'Bea', at: DateTime(2026, 11, 10, 18, 30)),
          checkInRow('x'),
        ]);
        await open(tester);

        expect(find.text('Bea'), findsOneWidget);
        expect(find.text('Arrived 6:30 PM'), findsOneWidget);
        expect(find.text('Someone'), findsOneWidget);
        final row = find.byKey(EventDateScreen.checkInRowKey('att-b'));
        expect(
          find.descendant(of: row, matching: find.byType(InkWell)),
          findsNothing,
        );
        expect(
          tester.getSemantics(find.text('Bea')),
          isNot(isSemantics(hasTapAction: true)),
        );
      },
    );

    testWidgets('nobody here says so', (tester) async {
      await open(tester);

      expect(find.text("Who's here (0)"), findsOneWidget);
      expect(find.text('Nobody has checked in yet.'), findsOneWidget);
    });

    testWidgets('no permission shows a note and no list', (tester) async {
      role = EventRole.host;
      holding(_live());
      server.onFetch = (_) async =>
          throw const EventRemoteForbiddenException('no');
      await open(tester);

      expect(find.text("You can't see who's here."), findsOneWidget);
      expect(find.text("Who's here"), findsOneWidget);
      expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsNothing);
      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.byKey(EventDateScreen.whosHereRetryKey), findsNothing);
    });

    testWidgets('a failed read has a retry', (tester) async {
      server.onFetch = (_) async =>
          throw const EventRemoteTransientException('offline');
      await open(tester);
      expect(find.text("Couldn't load who's here."), findsOneWidget);

      server.listing([checkInRow('b', name: 'Bea')]);
      final retry = find.byKey(EventDateScreen.whosHereRetryKey);
      await tester.ensureVisible(retry);
      focusOn(tester, retry);
      await tester.pump();
      await tester.tap(retry);
      await tester.pumpAndSettle();

      expect(find.text('Bea'), findsOneWidget);
      expect(retry, findsNothing);
      expect(titleFocused(), isTrue);
    });

    testWidgets('a later read that fails keeps the people', (tester) async {
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);

      server.onFetch = (_) async =>
          throw const EventRemoteTransientException('offline');
      await tap(tester, find.byKey(EventDateScreen.refreshKey));

      expect(find.text('Bea'), findsOneWidget);
      expect(
        find.text("Who's here may be out of date: we couldn't refresh it."),
        findsOneWidget,
      );
    });
  });

  group('reading again', () {
    testWidgets('the refresh reads the event and the list', (tester) async {
      final remote = events();
      await open(tester, remote: remote);
      expect(remote.detailRequests, hasLength(1));
      expect(server.reads, hasLength(1));

      server.listing([checkInRow('b', name: 'Bea')]);
      await tap(tester, find.byKey(EventDateScreen.refreshKey));

      expect(remote.detailRequests, hasLength(2));
      expect(server.reads, hasLength(2));
      expect(find.text('Bea'), findsOneWidget);
    });

    testWidgets('the read after a write is not narrated, and moves nobody in '
        'the list', (tester) async {
      role = EventRole.host;
      holding(_live());
      server
        ..listing([
          for (var i = 10; i < 50; i++) checkInRow('$i', name: 'Person $i'),
        ])
        ..onUndo = (_) async {};
      Completer<EventSnapshot>? running;
      final remote = FakeEventRemote.detail((_) => running?.future ?? held);
      await open(tester, remote: remote);
      final undo = find.byKey(EventDateScreen.undoKey('40'));
      await reveal(tester, undo);
      await tester.pumpAndSettle();
      running = Completer();
      await tester.tap(undo);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EventDateScreen.undoConfirmKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(remote.detailRequests, hasLength(2));

      expect(find.text('Refreshing…', skipOffstage: false), findsNothing);
      final row = find.byKey(EventDateScreen.checkInRowKey('att-41'));
      final reading = tester.getTopLeft(row);
      running.complete(held);
      running = null;
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(row), reading);
    });

    testWidgets('a refresh the viewer asks for is narrated', (tester) async {
      Completer<EventSnapshot>? running;
      await open(
        tester,
        remote: FakeEventRemote.detail((_) => running?.future ?? held),
      );
      running = Completer();
      await tester.tap(find.byKey(EventDateScreen.refreshKey));
      await tester.pump();
      await tester.pump();

      expect(find.byType(BgeRefreshBanner), findsOneWidget);
      running.complete(held);
      await tester.pumpAndSettle();
      expect(find.byType(BgeRefreshBanner), findsNothing);
    });

    testWidgets('a refresh pressed while a refused date write is out ends', (
      tester,
    ) async {
      final sent = Completer<EventOccurrence>();
      role = EventRole.host;
      holding(_live());
      final remote = FakeEventRemote.detail(
        (_) => held,
        dateWritten: (_) => sent.future,
      );
      await open(tester, remote: remote);
      await tap(tester, action(EventAction.endLiveDate));
      await tester.tap(inDialog('End date'));
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byKey(EventDateScreen.refreshKey));
      await tester.pump(const Duration(milliseconds: 500));
      final ended = endedAt(_date(), clock);
      held = EventSnapshot(event: _event, occurrences: [ended]);
      sent.completeError(
        const EventWriteConflictException(
          'refused',
          code: EventWriteConflictException.occurrenceEnded,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<BgeRefreshButton>(find.byType(BgeRefreshButton))
            .refreshing,
        isFalse,
      );
      expect(action(EventAction.reopenDate), findsOneWidget);
    });

    testWidgets('a refresh pressed while the list is being read ends with its '
        'own read', (tester) async {
      final reads = [
        for (var i = 0; i < 2; i++) Completer<PaginatedResult<EventCheckIn>>(),
      ];
      var sent = 0;
      server.onFetch = (_) => reads[sent++].future;
      await tester.pumpWidget(harness());
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      bool refreshing() => tester
          .widget<BgeRefreshButton>(find.byType(BgeRefreshButton))
          .refreshing;

      await tester.tap(find.byKey(EventDateScreen.refreshKey));
      await tester.pump();
      reads[0].complete(checkInPage([checkInRow('b', name: 'Bea')]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(sent, 2);
      expect(refreshing(), isTrue);

      reads[1].complete(checkInPage([checkInRow('c', name: 'Cy')]));
      await tester.pumpAndSettle();
      expect(refreshing(), isFalse);
      expect(find.text('Cy'), findsOneWidget);
    });

    testWidgets('a live date moved to an end already past reads both again, '
        'once', (tester) async {
      holding(_live());
      final remote = events();
      await open(tester, remote: remote);
      expect(remote.detailRequests, hasLength(1));

      server.listing([checkInRow('b', name: 'Bea')]);
      final moved = EventSnapshot(
        event: _event,
        occurrences: [
          liveUntil(_date(), clock.subtract(const Duration(minutes: 1))),
        ],
      );
      // The server's clock is behind this one's, so it still says live.
      held = moved;
      store(seen(moved));
      await tester.pumpAndSettle();
      store(seen(moved));
      await tester.pumpAndSettle();

      expect(remote.detailRequests, hasLength(2));
      expect(server.reads, hasLength(2));
      expect(find.text('Bea'), findsOneWidget);
    });

    testWidgets('a live date whose end is past as the page opens is read '
        'once', (tester) async {
      holding(liveUntil(_date(), clock.subtract(const Duration(minutes: 1))));
      final remote = events();
      await open(tester, remote: remote);
      store(cached);
      await tester.pumpAndSettle();

      expect(remote.detailRequests, hasLength(1));
      expect(server.reads, hasLength(1));
    });

    testWidgets('a pull reads both again', (tester) async {
      final remote = events();
      await open(tester, remote: remote);

      await tester.fling(find.text('Finals'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(remote.detailRequests, hasLength(2));
      expect(server.reads, hasLength(2));
    });

    testWidgets(
      'the page reads again when the date ends, and the controls go',
      (tester) async {
        role = EventRole.host;
        holding(_live(), attendees: [_person('att-g', guest: 'Grandpa')]);
        server.listing([checkInRow('b', name: 'Bea')]);
        final remote = events();
        await open(tester, remote: remote);
        expect(find.byKey(EventDateScreen.checkInKey), findsOneWidget);
        expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsOneWidget);
        expect(find.byKey(EventDateScreen.undoKey('b')), findsOneWidget);

        held = EventSnapshot(
          event: _event,
          occurrences: [endedAt(_date(), _endsAt)],
        );
        final wait = _endsAt.difference(clock);
        clock = _endsAt;
        await tester.pump(wait);
        await tester.pumpAndSettle();

        expect(remote.detailRequests, hasLength(2));
        expect(server.reads, hasLength(2));
        expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
        expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsNothing);
        expect(find.byKey(EventDateScreen.undoKey('b')), findsNothing);
        expect(action(EventAction.endLiveDate), findsNothing);
        expect(find.textContaining('Ended'), findsOneWidget);
      },
    );

    testWidgets('a server whose clock is behind is asked once', (tester) async {
      // Its own end comes after the live one, and wakes the page again.
      holding(_live().copyWith(endDate: DateTime(2026, 11, 11, 2, 5)));
      final remote = events();
      await open(tester, remote: remote);

      final wait = _endsAt.difference(clock);
      clock = _endsAt;
      await tester.pump(wait);
      await tester.pumpAndSettle();
      clock = _endsAt.add(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();

      expect(remote.detailRequests, hasLength(2));
      expect(server.reads, hasLength(2));
    });
  });

  group('gone', () {
    testWidgets('a date that is gone says so', (tester) async {
      holding(null);
      await open(tester);

      expect(find.byKey(EventDateScreen.goneKey), findsOneWidget);
      expect(find.text(_gone), findsOneWidget);
      await tap(tester, find.text('Back to the event'));
      expect(leaves, 1);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('a date the list no longer finds takes nothing more', (
      tester,
    ) async {
      role = EventRole.host;
      holding(_live());
      server.onFetch = (_) async => throw const EventRemoteNotFoundException(
        'gone',
      );
      await open(tester);

      expect(find.text(_gone), findsOneWidget);
      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsNothing);
    });

    testWidgets('a date a later list read no longer finds loses its controls', (
      tester,
    ) async {
      role = EventRole.host;
      holding(_live());
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);
      expect(find.byKey(EventDateScreen.checkInKey), findsOneWidget);

      server.onFetch = (_) async => throw const EventRemoteNotFoundException(
        'gone',
      );
      await tap(tester, find.byKey(EventDateScreen.refreshKey));

      expect(find.text(_gone), findsOneWidget);
      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsNothing);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('a date not on this device yet waits for the read, and for the '
        'cache to answer it', (tester) async {
      cached = seen(EventSnapshot(event: _event, occurrences: const []));
      // The watch the read's settling starts takes a moment to read the cache
      // back, as Drift's does.
      var watches = 0;
      when(() => repository.watchEvent(any())).thenAnswer((_) async* {
        if (watches++ > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        yield cached;
        yield* cache.stream;
      });
      when(
        () => repository.cacheEvent(
          any(),
          source: any(named: 'source'),
          ticket: any(named: 'ticket'),
        ),
      ).thenAnswer((invocation) async {
        cached = seen(invocation.positionalArguments.first as EventSnapshot);
        return true;
      });
      final read = Completer<EventSnapshot>();
      await tester.pumpWidget(
        harness(remote: FakeEventRemote.detail((_) => read.future)),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(EventDateScreen.goneKey), findsNothing);
      expect(find.byType(BgeLoadingState), findsOneWidget);

      read.complete(held);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.byKey(EventDateScreen.goneKey), findsNothing);
      expect(find.byType(BgeLoadingState), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('Finals'), findsOneWidget);
    });

    testWidgets('an event not on the server yet reads no check-ins, and keeps '
        'its date', (tester) async {
      role = EventRole.host;
      holding(
        _date(),
        event: _event.copyWith(isLocalOnly: true, isDirty: true),
      );
      server.onFetch = (_) async => throw const EventRemoteNotFoundException(
        'gone',
      );
      await open(tester);

      expect(server.calls, isEmpty);
      expect(find.text('Finals'), findsOneWidget);
      expect(find.text(_gone), findsNothing);
      expect(
        find.text(
          "This event isn't on the server yet. People can check in once it is.",
        ),
        findsOneWidget,
      );
      expect(find.byType(BgeSpinner), findsNothing);
      expect(find.byKey(EventDateScreen.refreshKey), findsNothing);
      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
    });

    testWidgets('a read that fails before the date is known has a retry', (
      tester,
    ) async {
      cached = seen(EventSnapshot(event: _event, occurrences: const []));
      var fail = true;
      await open(
        tester,
        remote: FakeEventRemote.detail(
          (_) => fail
              ? throw const EventRemoteTransientException('offline')
              : held,
        ),
      );
      expect(find.byKey(EventDateScreen.goneKey), findsNothing);

      fail = false;
      await tap(tester, find.byKey(EventDateScreen.retryKey));
      expect(find.text('Finals'), findsOneWidget);
    });

    testWidgets('an event that is gone says so', (tester) async {
      cached = null;
      await open(
        tester,
        remote: FakeEventRemote.detail(
          (_) => throw const EventRemoteNotFoundException('gone'),
        ),
      );

      expect(find.byKey(EventDateScreen.notFoundKey), findsOneWidget);
    });

    testWidgets('a cancelled event takes no check-in', (tester) async {
      role = EventRole.host;
      holding(
        _live(),
        event: _event.copyWith(status: EventStatus.cancelled),
      );
      server.listing([checkInRow('b', name: 'Bea')]);
      await open(tester);

      expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
      expect(find.byKey(EventDateScreen.checkInSomeoneKey), findsNothing);
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Bea'), findsOneWidget);
    });
  });

  testWidgets("offline, the controls stay in place and can't be pressed", (
    tester,
  ) async {
    role = EventRole.host;
    holding(_live(), attendees: [_person('att-g', guest: 'Grandpa')]);
    server.listing([checkInRow('b', name: 'Bea')]);
    await open(tester);
    final controls = [
      EventDateScreen.actionKey(EventAction.endLiveDate),
      EventDateScreen.checkInKey,
      EventDateScreen.checkInSomeoneKey,
      EventDateScreen.undoKey('b'),
    ];
    for (final control in controls) {
      expect(enabled(tester, control), isTrue, reason: '$control');
    }

    offline.value = true;
    await tester.pumpAndSettle();

    for (final control in controls) {
      expect(enabled(tester, control), isFalse, reason: '$control');
    }
    expect(find.text(_onlineOnlyCopy), findsWidgets);
  });

  group(
    'focus stays on the control, or moves to the outcome when it leaves',
    () {
      testWidgets('a refused check-in keeps it on the button', (tester) async {
        server.onCheckIn = (_) async =>
            throw checkInRefused(EventWriteConflictException.checkInTooLate);
        await open(tester);

        final button = find.byKey(EventDateScreen.checkInKey);
        focusOn(tester, button);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(inOutcome(_tooLate), findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(button).focusNode!.hasFocus,
          isTrue,
        );
      });

      testWidgets(
        'a stale list that catches up keeps it on the button under its '
        'banner',
        (tester) async {
          role = EventRole.host;
          holding(
            _live(),
            attendees: [
              _person('att-g', guest: 'Grandpa'),
              _person('att-h', guest: 'Hal'),
            ],
          );
          // Empty, so the banner over the button and the note under it both go.
          await open(tester);
          server.onFetch = (_) async =>
              throw const EventRemoteTransientException('offline');
          await tap(tester, find.byKey(EventDateScreen.refreshKey));
          expect(find.byKey(EventDateScreen.whosHereRetryKey), findsOneWidget);

          final button = find.byKey(EventDateScreen.checkInSomeoneKey);
          await tester.ensureVisible(button);
          focusOn(tester, button);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          final before = tester.element(button);
          server
            ..listing([
              checkInRow('g', guest: 'Grandpa'),
            ])
            ..onCheckIn = (_) async => throw checkInRefused(
              EventWriteConflictException.checkInAlreadyExists,
              status: 409,
            );
          await tester.tap(find.byKey(EventDateScreen.personKey('att-g')));
          await tester.pumpAndSettle();

          expect(find.byKey(EventDateScreen.whosHereRetryKey), findsNothing);
          expect(find.text('Grandpa'), findsOneWidget);
          expect(tester.element(button), same(before));
          expect(
            tester.widget<ButtonStyleButton>(button).focusNode!.hasFocus,
            isTrue,
          );
        },
      );

      testWidgets('a check-in that lands moves it to Dismiss, then the title', (
        tester,
      ) async {
        server.onCheckIn = (_) async {
          final mine = checkInRow('m', attendeeId: 'att-me');
          server.listing([mine]);
          return mine;
        };
        await open(tester);

        focusOn(tester, find.byKey(EventDateScreen.checkInKey));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
        expect(dismissFocused(tester), isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(EventDateScreen.outcomeKey), findsNothing);
        expect(titleFocused(), isTrue);
      });

      testWidgets('an undone row moves it to Dismiss', (tester) async {
        role = EventRole.host;
        holding(_live());
        server
          ..listing([checkInRow('b', name: 'Bea')])
          ..onUndo = (_) async => server.listing(const []);
        await open(tester);

        focusOn(tester, find.byKey(EventDateScreen.undoKey('b')));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EventDateScreen.undoConfirmKey));
        await tester.pumpAndSettle();

        expect(find.text('Bea'), findsNothing);
        expect(dismissFocused(tester), isTrue);
      });

      testWidgets('a date opened moves it to Dismiss', (tester) async {
        role = EventRole.host;
        await open(tester, remote: events(written: (_) => _live()));

        focusOn(tester, action(EventAction.openDate));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(inDialog('Open date'));
        await tester.pumpAndSettle();

        expect(action(EventAction.openDate), findsNothing);
        expect(dismissFocused(tester), isTrue);
      });

      testWidgets('a control gone before its outcome is in still gets there', (
        tester,
      ) async {
        role = EventRole.host;
        final cached = Completer<void>();
        when(() => repository.cacheOccurrence(any())).thenAnswer((_) async {
          store(seen(held));
          await cached.future;
          return true;
        });
        await open(tester, remote: events(written: (_) => _live()));

        focusOn(tester, action(EventAction.openDate));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(inDialog('Open date'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(action(EventAction.openDate), findsNothing);
        expect(titleFocused(), isTrue);

        cached.complete();
        await tester.pumpAndSettle();
        expect(dismissFocused(tester), isTrue);
      });

      testWidgets('a control the clock takes moves it to the title', (
        tester,
      ) async {
        holding(_live());
        await open(tester);
        focusOn(tester, find.byKey(EventDateScreen.checkInKey));
        await tester.pump();

        final wait = _endsAt.difference(clock);
        clock = _endsAt;
        await tester.pump(wait);
        await tester.pumpAndSettle();

        expect(find.byKey(EventDateScreen.checkInKey), findsNothing);
        expect(titleFocused(), isTrue);
      });
    },
  );

  for (final (name, drop) in <(String, void Function(BuildContext))>[
    (
      'a date write',
      (context) => context.read<EventActionsBloc>().add(
        const EventWriteDropped(EventAction.endLiveDate),
      ),
    ),
    (
      'a check-in',
      (context) => context.read<EventCheckInsBloc>().add(
        const CheckInDropped(CheckInWrite.checkIn, name: 'Bea'),
      ),
    ),
  ]) {
    testWidgets('$name: the same outcome again is a new banner, and Dismiss '
        'keeps its focus (#723)', (tester) async {
      holding(_live());
      await open(tester);
      final context = tester.element(find.text('Finals'));
      final outcome = find.byKey(EventDateScreen.outcomeKey);

      drop(context);
      await tester.pumpAndSettle();
      focusOn(tester, find.byKey(EventDateScreen.dismissKey));
      await tester.pump();
      final before = tester.state(outcome);

      drop(context);
      await tester.pumpAndSettle();

      expect(tester.state(outcome), isNot(same(before)));
      expect(dismissFocused(tester), isTrue);
    });
  }

  group('the outcome words', () {
    Future<String> say(WidgetTester tester, CheckInOutcome outcome) async {
      late String said;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: EventsLocalizations.localizationsDelegates,
          supportedLocales: EventsLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              said = checkInOutcomeMessage(context, outcome, now: _start);
              return const SizedBox();
            },
          ),
        ),
      );
      return said;
    }

    final refusals = <(String, String?, String)>[
      (
        EventWriteConflictException.checkInAttendeeRemoved,
        null,
        "You're no longer on this event.",
      ),
      (
        EventWriteConflictException.checkInAttendeeRemoved,
        'Bea',
        'Bea is no longer on this event.',
      ),
      (
        EventWriteConflictException.checkInNotOpenYet,
        'Bea',
        "It's too early to check in to this date.",
      ),
      (EventWriteConflictException.checkInNotAttending, null, _notGoing),
      (EventWriteConflictException.occurrenceEnded, 'Bea', _alreadyEnded),
      (
        EventWriteConflictException.occurrenceNotConfirmed,
        null,
        'Only a confirmed date takes check-ins.',
      ),
      (
        EventWriteConflictException.eventArchived,
        null,
        "This event is archived, so its check-ins can't change.",
      ),
      ('SOMETHING_NEW', null, _changed),
    ];
    for (final (code, name, words) in refusals) {
      testWidgets('$code for ${name ?? 'the viewer'}', (tester) async {
        final said = await say(
          tester,
          CheckInOutcome(
            write: CheckInWrite.checkIn,
            result: EventActionResult.changed,
            name: name,
            error: checkInRefused(code),
          ),
        );
        expect(said, words);
      });
    }

    testWidgets('a refusal says what the user may not do', (tester) async {
      const no = EventWriteRefusedException('no', statusCode: 403);
      expect(
        await say(
          tester,
          const CheckInOutcome(
            write: CheckInWrite.checkIn,
            result: EventActionResult.refused,
            error: no,
          ),
        ),
        "You can't check in to this date.",
      );
      expect(
        await say(
          tester,
          const CheckInOutcome(
            write: CheckInWrite.checkIn,
            result: EventActionResult.refused,
            name: 'Bea',
            error: no,
          ),
        ),
        "You can't check other people in to this date.",
      );
      expect(
        await say(
          tester,
          const CheckInOutcome(
            write: CheckInWrite.undo,
            result: EventActionResult.refused,
            name: 'Bea',
            error: no,
          ),
        ),
        "You can't undo check-ins on this date.",
      );
    });

    testWidgets('a failure points at the list, never that nothing landed', (
      tester,
    ) async {
      expect(
        await say(
          tester,
          const CheckInOutcome(
            write: CheckInWrite.checkIn,
            result: EventActionResult.failed,
            error: EventRemoteTransientException('lost'),
          ),
        ),
        "Couldn't reach the server. Look at who's here before you try again.",
      );
    });
  });

  testWidgets('fits 320 by 568 at twice the text size', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    role = EventRole.host;
    holding(
      _live().copyWith(label: 'The long-awaited championship finals'),
      attendees: [_person('att-g', guest: 'Bartholomew Featherstonehaugh')],
    );
    server
      ..listing([checkInRow('b', name: 'Wilhelmina Featherstonehaugh')])
      ..onUndo = (_) async => throw const EventRemoteTransientException('lost');
    await open(tester, textScaler: const TextScaler.linear(2));

    await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tap(tester, find.byKey(EventDateScreen.undoKey('b')));
    await tap(tester, find.byKey(EventDateScreen.undoConfirmKey));
    expect(find.byKey(EventDateScreen.outcomeKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('accessibility audit', () {
    Widget Function(ThemeData theme) page() =>
        (theme) => harness(theme: theme);

    Future<void> show(WidgetTester tester) async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    group('a host of a live date', () {
      setUp(() {
        role = EventRole.host;
        holding(
          _live(),
          attendees: [
            _person('att-g', guest: 'Grandpa'),
            _person('att-x'),
          ],
        );
        server
          ..listing([checkInRow('b', name: 'Bea'), checkInRow('y')])
          ..onUndo = (_) async =>
              throw const EventRemoteTransientException('lost');
      });

      auditScreen('live, host', build: page(), arrange: show);

      auditScreen(
        'live, host, whole page',
        build: page(),
        arrange: (tester) async {
          await useWholePage(tester);
          await show(tester);
          expectWholePage(tester);
        },
      );

      auditScreen(
        'the people to check in',
        build: page(),
        arrange: (tester) async {
          await show(tester);
          await tap(tester, find.byKey(EventDateScreen.checkInSomeoneKey));
          expect(
            find.byKey(EventDateScreen.personKey('att-g')),
            findsOneWidget,
          );
        },
      );

      auditScreen(
        'an undo that failed',
        build: page(),
        arrange: (tester) async {
          await show(tester);
          await tap(tester, find.byKey(EventDateScreen.undoKey('b')));
          await tap(tester, find.byKey(EventDateScreen.undoConfirmKey));
          expect(find.byKey(EventDateScreen.outcomeKey), findsOneWidget);
        },
      );

      // The button spins while the answer is held, so this never settles.
      auditScreen(
        'checking in',
        build: page(),
        arrange: (tester) async {
          server.onCheckIn = (_) => Completer<EventCheckIn>().future;
          await show(tester);
          await tester.ensureVisible(find.byKey(EventDateScreen.checkInKey));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(EventDateScreen.checkInKey));
          await tester.pump();
          await tester.pump();
          expect(find.text('Checking you in\u{2026}'), findsOneWidget);
        },
        settle: false,
      );
    });

    group('a venue that wraps', () {
      setUp(
        () => holding(
          _date().copyWith(
            location:
                'The back room of the board game café on Privet Drive, up the '
                'stairs and through the second door',
          ),
        ),
      );

      auditScreen('a long venue', build: page(), arrange: show);
    });

    group('an attendee who is here', () {
      setUp(() {
        holding(_live());
        server.listing([checkInRow('m', attendeeId: 'att-me', name: 'Me')]);
      });

      auditScreen('checked in', build: page(), arrange: show);
    });

    group('a list that failed', () {
      setUp(() {
        server.onFetch = (_) async =>
            throw const EventRemoteTransientException('offline');
      });

      auditScreen("who's here failed", build: page(), arrange: show);
    });

    group('a date that is gone', () {
      setUp(() => holding(null));

      auditScreen('gone', build: page(), arrange: show);
    });
  });
}
