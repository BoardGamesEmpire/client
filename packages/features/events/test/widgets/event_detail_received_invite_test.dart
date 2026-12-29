import 'dart:async';

import 'package:bge_test_support/analytics.dart';
import 'package:bge_test_support/session.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/widgets/event_received_invite_card.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show ReadContext;
import 'package:flutter_test/flutter_test.dart';
import 'package:game_filters/game_filters.dart' show GameFiltersLocalizations;
import 'package:interfaces/repositories.dart';
import 'package:invites/invites.dart' show InvitesLocalizations;
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';
import '../support/fake_event_invite_server.dart';
import '../support/fake_event_remote.dart';

class _MockEventRepository extends Mock implements EventRepository {}

const _onlineOnlyCopy = "Available when you're online";
const _attendingCopy = "You're attending Game night.";
const _changedCopy =
    'This event changed before your answer went through. Check it below '
    'before trying again.';
const _declinedCopy = 'Invite declined.';
const _settledCopy = 'This invite was already settled.';
const _message = 'Bring dice';

/// The one page of event invites each lookup asks for.
const _lookup = 'fetchInbox(event, 1, 100)';

const _gone = EventRemoteNotFoundException('gone', statusCode: 404);

/// The viewer's own row on the event, a participant who is going.
final EventAttendee _me = attendance(EventParticipationStatus.attending)
    .copyWith(
      eventId: inviteEventId,
      displayName: 'Me',
      role: EventRole.participant,
    );

/// The event of the invites, Game night, with a date ahead of the test's
/// clock: as someone invited reads it, or as the viewer does once they
/// attend, when [attending].
EventDetail _viewed({
  bool attending = false,
  EventStatus status = EventStatus.scheduled,
}) => EventDetail(
  snapshot: EventSnapshot(
    event: item(inviteEventId).event.copyWith(status: status),
    occurrences: [
      confirmed(
        'o-1',
        DateTime(2026, 12, 18, 19),
      ).copyWith(eventId: inviteEventId),
    ],
    attendees: attending ? [_me] : const [],
  ),
  attendance: attending ? _me : null,
);

/// Ada's open invite to the viewer.
final PartyInvite _invite =
    eventInviteRow(
      'i_1',
      inviterId: 'u_ada',
    ).copyWith(
      inviter: const UserSummary(
        id: 'u_ada',
        username: 'ada',
        displayName: 'Ada',
      ),
      message: _message,
    );

final InviteAcceptance _joined = JoinedEvent(
  _invite.copyWith(status: HouseholdInviteStatus.accepted),
  inviteEventId,
);

/// The viewer's own invite on the event's screen (#1229): when it is looked
/// for and shown, and what follows each answer to it.
void main() {
  // Local, as the device's clock reads it.
  final now = DateTime(2026, 12, 4, 18);

  late _MockEventRepository repository;
  late StreamController<EventDetail?> cache;
  late FakeSessionLease lease;
  late FakeEventInviteServer server;

  /// What the cache holds.
  late EventDetail cached;

  /// What the server answers an event read with.
  late FutureOr<EventSnapshot> Function() reads;
  late FakeEventRemote remote;

  /// How often the screen asked to leave, and to bring the event over.
  late int backs;
  late int accepted;

  /// The server's inbox holds [rows].
  void inbox(List<PartyInvite> rows) =>
      server.onFetchInbox = (_, page, limit) async =>
          invitePageOf(rows, page: page, limit: limit);

  setUpAll(() {
    registerFallbackValue(_viewed().snapshot);
    registerFallbackValue(EventAccessSource.read);
  });

  setUp(() {
    repository = _MockEventRepository();
    cache = StreamController<EventDetail?>.broadcast();
    lease = FakeSessionLease();
    server = FakeEventInviteServer();
    inbox([_invite]);
    cached = _viewed();
    reads = () => cached.snapshot;
    remote = FakeEventRemote.detail(
      (_) => reads(),
      summary: (_) => const AvailabilitySummary(occurrences: []),
      pool: (_) => const [],
      nominations: (_) => const [],
    );
    backs = 0;
    accepted = 0;
    when(() => repository.readTicket()).thenReturn(1);
    when(() => repository.watchEvent(any())).thenAnswer((_) => cache.stream);
    // A read's answer reaches the screen through the cache, as it does in
    // the app. It keeps the attendance the cache had: a test of an accept
    // sets [cached] to the attending detail first.
    when(
      () => repository.cacheEvent(
        any(),
        source: any(named: 'source'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((invocation) async {
      final snapshot = invocation.positionalArguments.first as EventSnapshot;
      cached = EventDetail(snapshot: snapshot, attendance: cached.attendance);
      if (!cache.isClosed) cache.add(cached);
      return true;
    });
    when(() => repository.lastWrite(any())).thenAnswer((_) async => 7);
    when(
      () => repository.forgetEvent(
        any(),
        lastWrite: any(named: 'lastWrite'),
        ticket: any(named: 'ticket'),
      ),
    ).thenAnswer((_) async => true);
  });

  tearDown(() {
    unawaited(cache.close());
  });

  /// The screen. [onBack] stands in for one that only records the call, so
  /// that the page stays up for the test to look at.
  Widget screen({
    bool inviteRemote = true,
    bool partyInvites = true,
    Future<bool> Function()? confirmSession,
    void Function(BuildContext context)? onBack,
  }) => EventDetailScreen(
    eventId: inviteEventId,
    repository: repository,
    session: lease,
    remote: remote,
    confirmSession: confirmSession,
    inviteRemote: inviteRemote ? server : null,
    partyInvites: partyInvites ? server : null,
    viewerUserId: () => 'user-me',
    onBack: (context) {
      backs++;
      onBack?.call(context);
    },
    onInviteAccepted: () async => accepted++,
    now: () => now,
    analytics: noAnalytics,
  );

  Widget app(
    Widget home, {
    ThemeData? theme,
    ValueListenable<bool>? offline,
    GlobalKey<NavigatorState>? navigator,
  }) => MaterialApp(
    navigatorKey: navigator,
    theme: theme ?? BgeTheme.light(),
    locale: const Locale('en', 'US'),
    localizationsDelegates: const [
      ...EventsLocalizations.localizationsDelegates,
      GameFiltersLocalizations.delegate,
      InvitesLocalizations.delegate,
    ],
    supportedLocales: EventsLocalizations.supportedLocales,
    builder: (context, child) {
      if (offline == null) return child!;
      return ValueListenableBuilder<bool>(
        valueListenable: offline,
        child: child,
        builder: (context, isOffline, app) => BgeConnectivityScope(
          offline: isOffline,
          noticeShowing: isOffline,
          onlineOnlyReason: _onlineOnlyCopy,
          child: app!,
        ),
      );
    },
    home: home,
  );

  /// Lets a bloc's state reach the screen.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  /// Fixed pumps, not pumpAndSettle: the card's spinner never settles. Long
  /// enough for a dialog, a route or a banner's reveal to finish moving.
  Future<void> animate(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }

  /// Shows [detail] as the cache's answer, and lets the reads it starts end.
  Future<void> show(
    WidgetTester tester, {
    EventDetail? detail,
    bool partyInvites = true,
    Future<bool> Function()? confirmSession,
    ValueListenable<bool>? offline,
  }) async {
    cached = detail ?? _viewed();
    await tester.pumpWidget(
      app(
        screen(partyInvites: partyInvites, confirmSession: confirmSession),
        offline: offline,
      ),
    );
    cache.add(cached);
    await animate(tester);
  }

  /// Opens the screen over another page, which [EventDetailScreen.onBack]
  /// pops back to as the app's does.
  Future<GlobalKey<NavigatorState>> push(
    WidgetTester tester, {
    Future<bool> Function()? confirmSession,
  }) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      app(const Scaffold(body: Text('Home')), navigator: navigator),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => screen(
          confirmSession: confirmSession,
          onBack: (context) => Navigator.of(context).pop(),
        ),
      ),
    );
    await animate(tester);
    cache.add(cached);
    await animate(tester);
    expect(find.byKey(EventDetailScreen.receivedInviteKey), findsOneWidget);
    return navigator;
  }

  final card = find.byKey(EventDetailScreen.receivedInviteKey);
  final accept = find.byKey(EventDetailScreen.receivedInviteAcceptKey);
  final decline = find.byKey(EventDetailScreen.receivedInviteDeclineKey);
  final confirm = find.byKey(EventDetailScreen.receivedInviteDeclineConfirmKey);
  final notFound = find.byKey(EventDetailScreen.notFoundKey);

  // The banner sits in the page's header, which `find` counts as offstage
  // until its reveal has scrolled it into view.
  final outcome = find.byKey(
    EventDetailScreen.receivedInviteOutcomeKey,
    skipOffstage: false,
  );
  final dismiss = find.byKey(
    EventDetailScreen.receivedInviteOutcomeDismissKey,
    skipOffstage: false,
  );
  final busy = find.descendant(
    of: card,
    matching: find.byType(CircularProgressIndicator),
  );
  Finder inCard(String text) =>
      find.descendant(of: card, matching: find.text(text));
  Finder inOutcome(String text) => find.descendant(
    of: outcome,
    matching: find.text(text, skipOffstage: false),
    skipOffstage: false,
  );
  Finder inSnackBar(String text) =>
      find.descendant(of: find.byType(SnackBar), matching: find.text(text));
  BgeBannerTone toneOf(WidgetTester tester) =>
      tester.widget<BgeInlineBanner>(outcome).tone;

  /// The live regions saying [text], found in the semantics tree: what a
  /// screen reader hears, whether or not a banner is on screen yet.
  SemanticsFinder liveRegionSaying(String text) =>
      find.semantics.byPredicate((node) {
        final data = node.getSemanticsData();
        return data.flagsCollection.isLiveRegion && data.label.contains(text);
      }, describeMatch: (_) => 'a live region saying "$text"');

  bool offered(WidgetTester tester, Finder button) =>
      tester.widget<ButtonStyleButton>(button).enabled;

  /// Presses [finder], scrolled into view first, and lets what it starts
  /// land.
  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await animate(tester);
  }

  /// Declines the invite and confirms it.
  Future<void> declineIt(WidgetTester tester) async {
    await press(tester, decline);
    await press(tester, confirm);
  }

  /// From here the server serves the event with the viewer on its roster.
  void joins() {
    server.onAccept = (_) async {
      cached = _viewed(attending: true);
      inbox(const []);
      return _joined;
    };
  }

  /// From here a decline goes through.
  void declines() {
    server.onDecline = (_) async {
      inbox(const []);
      return _invite.copyWith(status: HouseholdInviteStatus.declined);
    };
  }

  group('finding it', () {
    testWidgets("a cached event the viewer doesn't attend shows their invite "
        'once the read has ended', (tester) async {
      final read = Completer<EventSnapshot>();
      reads = () => read.future;
      await show(tester);

      expect(find.text('Game night'), findsOneWidget);
      expect(server.lookups, isEmpty);

      read.complete(cached.snapshot);
      await animate(tester);

      expect(server.lookups, [_lookup]);
      expect(inCard("You're invited"), findsOneWidget);
      expect(inCard('Participant'), findsOneWidget);
      expect(inCard('Invited by Ada'), findsOneWidget);
      expect(inCard(_message), findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.textContaining('Expires')),
        findsOneWidget,
      );
      expect(offered(tester, accept), isTrue);
      expect(offered(tester, decline), isTrue);
      // Over the event itself.
      expect(
        tester.getBottomLeft(card).dy,
        lessThan(tester.getTopLeft(find.text('Game night')).dy),
      );
    });

    testWidgets('an event with nothing cached shows it too', (tester) async {
      await tester.pumpWidget(app(screen()));
      cache.add(null);
      await animate(tester);

      expect(server.lookups, [_lookup]);
      expect(card, findsOneWidget);
    });

    testWidgets('no lookup for one who attends, for an event only on this '
        'device, after a failed read, or without the client', (tester) async {
      Future<void> none(String why, {EventDetail? detail, bool party = true}) {
        return () async {
          await show(tester, detail: detail, partyInvites: party);
          expect(server.lookups, isEmpty, reason: why);
          expect(card, findsNothing, reason: why);
          await tester.pumpWidget(const SizedBox.shrink());
          await settle(tester);
        }();
      }

      await none('attends', detail: _viewed(attending: true));
      final viewed = _viewed();
      await none(
        'local-only',
        detail: EventDetail(
          snapshot: viewed.snapshot.copyWith(
            event: viewed.snapshot.event.copyWith(isLocalOnly: true),
          ),
        ),
      );
      await none('no client', party: false);
      reads = () => throw const EventRemoteTransientException('offline');
      await none('failed read');
    });

    testWidgets('the invite clients that come once the event shows look for '
        'it then', (tester) async {
      await tester.pumpWidget(
        app(screen(inviteRemote: false, partyInvites: false)),
      );
      cache.add(cached);
      await animate(tester);
      expect(find.text('Game night'), findsOneWidget);
      expect(server.lookups, isEmpty);

      await tester.pumpWidget(app(screen()));
      await animate(tester);

      expect(server.lookups, [_lookup]);
      expect(card, findsOneWidget);
    });

    testWidgets('and look for none for one who attends', (tester) async {
      cached = _viewed(attending: true);
      await tester.pumpWidget(
        app(screen(inviteRemote: false, partyInvites: false)),
      );
      cache.add(cached);
      await animate(tester);
      await tester.pumpWidget(app(screen()));
      await animate(tester);

      expect(server.lookups, isEmpty);
    });

    testWidgets('a failed lookup shows no card and no banner', (tester) async {
      server.onFetchInbox = (_, _, _) async => throw inviteOffline();
      await show(tester);

      expect(server.lookups, [_lookup]);
      expect(card, findsNothing);
      expect(find.byType(BgeInlineBanner), findsNothing);
    });

    testWidgets('an invite to another event shows nothing', (tester) async {
      inbox([
        _invite.copyWith(
          context: const EventInviteContext(
            eventId: 'e2',
            eventTitle: 'Other night',
            role: EventRole.participant,
          ),
        ),
      ]);
      await show(tester);

      expect(server.lookups, [_lookup]);
      expect(card, findsNothing);
    });

    testWidgets('a cancelled or archived event offers Decline alone', (
      tester,
    ) async {
      for (final status in [EventStatus.cancelled, EventStatus.archived]) {
        await show(tester, detail: _viewed(status: status));

        expect(accept, findsNothing, reason: status.name);
        expect(offered(tester, decline), isTrue, reason: status.name);
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
      }
    });

    testWidgets('attendance that arrives and goes again waits for a new '
        'lookup', (tester) async {
      await show(tester);
      expect(card, findsOneWidget);

      cache.add(_viewed(attending: true));
      await settle(tester);
      expect(card, findsNothing);

      final again = Completer<PaginatedResult<PartyInvite>>();
      server.onFetchInbox = (_, _, _) => again.future;
      cache.add(_viewed());
      await settle(tester);
      expect(server.lookups, hasLength(2));
      expect(card, findsNothing);

      again.complete(invitePageOf([_invite]));
      await settle(tester);
      expect(card, findsOneWidget);
    });
  });

  group('accepting', () {
    testWidgets("says it, brings the event over, and shows the viewer's own "
        'row', (tester) async {
      joins();
      await show(tester);
      await press(tester, accept);

      expect(server.writes, ['accept(i_1)']);
      expect(accepted, 1);
      expect(inOutcome(_attendingCopy), findsOneWidget);
      expect(toneOf(tester), BgeBannerTone.success);
      expect(remote.detailRequests, hasLength(2));
      expect(card, findsNothing);
      expect(
        find.byKey(
          EventDetailScreen.rsvpAnswerKey(EventParticipationStatus.attending),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(backs, 0);
    });

    testWidgets('while it is out the card is busy, and neither button sends', (
      tester,
    ) async {
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      await show(tester);
      await press(tester, accept);

      expect(busy, findsOneWidget);
      // Its own press keeps it enabled, and inert.
      expect(offered(tester, accept), isTrue);
      expect(offered(tester, decline), isFalse);
      await press(tester, accept);
      expect(server.writes, ['accept(i_1)']);

      answer.completeError(inviteOffline());
      await animate(tester);

      expect(busy, findsNothing);
      expect(card, findsOneWidget);
      expect(toneOf(tester), BgeBannerTone.error);
      expect(offered(tester, decline), isTrue);
    });

    testWidgets('refused by a bare 409 warns, reads the event again, and '
        'loses the card once the lookup finds none', (tester) async {
      server.onAccept = (_) async {
        inbox(const []);
        throw inviteRefused(409);
      };
      await show(tester);
      await press(tester, accept);

      expect(toneOf(tester), BgeBannerTone.warning);
      expect(remote.detailRequests, hasLength(2));
      expect(server.lookups, hasLength(2));
      expect(card, findsNothing);
    });

    testWidgets('sends nothing once the session is another user', (
      tester,
    ) async {
      var mine = true;
      await show(tester, confirmSession: () async => mine);
      mine = false;
      await press(tester, accept);

      expect(server.writes, isEmpty);
      expect(accepted, 0);
      expect(toneOf(tester), BgeBannerTone.error);
      expect(card, findsOneWidget);
    });

    testWidgets('is not sent once a sync calls the event off while the '
        'session is checked', (tester) async {
      for (final status in [EventStatus.cancelled, EventStatus.archived]) {
        Completer<bool>? check;
        await show(
          tester,
          confirmSession: () => check?.future ?? Future.value(true),
        );
        check = Completer<bool>();
        await press(tester, accept);

        cached = _viewed(status: status);
        cache.add(cached);
        await settle(tester);
        check.complete(true);
        await animate(tester);

        expect(server.writes, isEmpty, reason: status.name);
        expect(accepted, 0, reason: status.name);
        expect(inOutcome(_changedCopy), findsOneWidget, reason: status.name);
        expect(toneOf(tester), BgeBannerTone.warning, reason: status.name);
        expect(accept, findsNothing, reason: status.name);
        expect(offered(tester, decline), isTrue, reason: status.name);
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
      }
    });

    testWidgets('is sent still once the screen is left while the session is '
        'checked', (tester) async {
      joins();
      Completer<bool>? check;
      final navigator = await push(
        tester,
        confirmSession: () => check?.future ?? Future.value(true),
      );
      check = Completer<bool>();
      await press(tester, accept);

      navigator.currentState!.pop();
      await animate(tester);
      expect(find.byType(EventDetailScreen), findsNothing);
      check.complete(true);
      await animate(tester);

      expect(server.writes, ['accept(i_1)']);
      expect(inSnackBar(_attendingCopy), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one that failed is not said to have, once the viewer turns '
        'out to attend', (tester) async {
      // It went through, and its answer was lost.
      server.onAccept = (_) async {
        cached = _viewed(attending: true);
        inbox(const []);
        throw inviteOffline();
      };
      final read = Completer<void>();
      await show(tester);
      reads = () => read.future.then((_) => cached.snapshot);
      await press(tester, accept);
      expect(toneOf(tester), BgeBannerTone.error);
      expect(accepted, 1);

      read.complete();
      await animate(tester);

      expect(card, findsNothing);
      expect(
        find.byKey(
          EventDetailScreen.rsvpAnswerKey(EventParticipationStatus.attending),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(outcome, findsNothing);
    });

    testWidgets('one that fails after a sync showed the viewer attending '
        'says nothing', (tester) async {
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      await show(tester);
      await press(tester, accept);
      cached = _viewed(attending: true);
      cache.add(cached);
      await settle(tester);

      answer.completeError(inviteOffline());
      await animate(tester);

      expect(server.writes, ['accept(i_1)']);
      expect(outcome, findsNothing);
      expect(card, findsNothing);
    });

    testWidgets('one refused stays said once the viewer turns out to attend', (
      tester,
    ) async {
      server.onAccept = (_) async {
        cached = _viewed(attending: true);
        throw inviteRefused(409);
      };
      await show(tester);
      await press(tester, accept);

      expect(card, findsNothing);
      expect(toneOf(tester), BgeBannerTone.warning);
    });

    testWidgets('one that failed stays said while nothing says the viewer '
        'attends', (tester) async {
      server.onAccept = (_) async => throw inviteOffline();
      await show(tester);
      reads = () => throw const EventRemoteTransientException('offline');
      await press(tester, accept);

      expect(card, findsOneWidget);
      expect(toneOf(tester), BgeBannerTone.error);
    });

    testWidgets('Back while it is out: a snackbar says it, and the event is '
        'brought over', (tester) async {
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      final navigator = await push(tester);
      await press(tester, accept);

      navigator.currentState!.pop();
      await animate(tester);
      expect(find.byType(EventDetailScreen), findsNothing);

      answer.complete(_joined);
      await animate(tester);

      expect(inSnackBar(_attendingCopy), findsOneWidget);
      expect(accepted, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one that lands while the screen is on its way out is said '
        'in a snackbar', (tester) async {
      final handle = tester.ensureSemantics();
      final answer = Completer<InviteAcceptance>();
      server.onAccept = (_) => answer.future;
      final navigator = await push(tester);
      await press(tester, accept);
      final read = remote.detailRequests.length;

      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(EventDetailScreen), findsOneWidget, reason: 'exiting');
      answer.complete(_joined);
      // Said once in each frame of the exit: by the snackbar, not by a banner
      // on the page that is leaving as well.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(outcome, findsNothing, reason: 'frame $i');
        expect(
          liveRegionSaying(_attendingCopy).evaluate().length,
          lessThanOrEqualTo(1),
          reason: 'frame $i',
        );
      }
      expect(find.byType(EventDetailScreen), findsOneWidget, reason: 'exiting');
      await animate(tester);

      expect(inSnackBar(_attendingCopy), findsOneWidget);
      expect(accepted, 1);
      expect(remote.detailRequests, hasLength(read));
      expect(backs, 0);
      handle.dispose();
    });

    testWidgets('a banner already up stays up as the screen leaves', (
      tester,
    ) async {
      joins();
      final navigator = await push(tester);
      await press(tester, accept);
      expect(outcome, findsOneWidget);

      navigator.currentState!.pop();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(outcome, findsOneWidget, reason: 'frame $i');
      }
      await animate(tester);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('declining', () {
    testWidgets('asks first, and Cancel sends nothing', (tester) async {
      await show(tester);
      await press(tester, decline);

      expect(find.byType(AlertDialog), findsOneWidget);
      await press(tester, find.text('Cancel'));

      expect(server.writes, isEmpty);
      expect(card, findsOneWidget);
    });

    testWidgets('an event still readable: busy until it has been read again, '
        'then a banner, announced once', (tester) async {
      final handle = tester.ensureSemantics();
      declines();
      await show(tester);
      final read = Completer<EventSnapshot>();
      reads = () => read.future;
      await declineIt(tester);

      expect(server.writes, ['decline(i_1)']);
      expect(server.contexts, [_invite.context]);
      expect(busy, findsOneWidget);
      expect(outcome, findsNothing);

      read.complete(cached.snapshot);
      await animate(tester);

      expect(card, findsNothing);
      expect(inOutcome(_declinedCopy), findsOneWidget);
      expect(toneOf(tester), BgeBannerTone.success);
      expect(find.byType(SnackBar), findsNothing);
      expect(liveRegionSaying(_declinedCopy), findsOne);
      expect(backs, 0);
      expect(accepted, 0);
      handle.dispose();
    });

    testWidgets('an event no longer readable: says so and leaves, once, '
        'without showing not found', (tester) async {
      declines();
      await push(tester);
      reads = () => throw _gone;
      await press(tester, decline);
      await tester.tap(confirm);
      // Each frame of the read's end and of the exit.
      final said = <SnackBar>{};
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(notFound, findsNothing, reason: 'frame $i');
        said.addAll(tester.widgetList<SnackBar>(find.byType(SnackBar)));
      }
      await animate(tester);

      expect(backs, 1);
      expect(find.byType(EventDetailScreen), findsNothing);
      expect(find.text('Home'), findsOneWidget);
      expect(inSnackBar(_declinedCopy), findsOneWidget);

      // The one said as the screen left, not another from its dispose, which
      // would have taken its place.
      expect(said, hasLength(1));
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)),
        same(said.single),
      );
    });

    testWidgets('no longer readable, under another route: the screen stays '
        'and shows not found', (tester) async {
      declines();
      final navigator = await push(tester);
      final read = Completer<EventSnapshot>();
      reads = () => read.future;
      await declineIt(tester);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Over it')),
        ),
      );
      await animate(tester);
      read.completeError(_gone);
      await animate(tester);

      expect(backs, 0);
      expect(inSnackBar(_declinedCopy), findsOneWidget);
      navigator.currentState!.pop();
      await animate(tester);
      expect(notFound, findsOneWidget);
    });

    testWidgets('a read from before it settles nothing', (tester) async {
      declines();
      await push(tester);
      // A read the user asked for, still out as the decline goes through.
      final before = Completer<EventSnapshot>();
      reads = () => before.future;
      tester
          .element(card)
          .read<EventDetailBloc>()
          .add(const EventDetailRetryRequested());
      await settle(tester);
      await declineIt(tester);
      expect(server.writes, ['decline(i_1)']);

      reads = () => throw _gone;
      final sent = remote.detailRequests.length;
      before.complete(cached.snapshot);
      await animate(tester);
      await animate(tester);

      expect(remote.detailRequests, hasLength(sent + 1));
      expect(backs, 1);
      expect(find.byType(EventDetailScreen), findsNothing);
      expect(inSnackBar(_declinedCopy), findsOneWidget);
    });

    testWidgets('the cache ending before the read starts leaves the banner', (
      tester,
    ) async {
      final answer = Completer<PartyInvite>();
      server.onDecline = (_) => answer.future;
      await show(tester);
      await declineIt(tester);
      final sent = remote.detailRequests.length;

      await cache.close();
      await settle(tester);
      answer.complete(_invite);
      await animate(tester);

      expect(remote.detailRequests, hasLength(sent));
      expect(inOutcome(_declinedCopy), findsOneWidget);
      expect(card, findsNothing);
      expect(busy, findsNothing);
      expect(backs, 0);
    });

    testWidgets('a read that fails leaves the banner', (tester) async {
      declines();
      await show(tester);
      reads = () => throw const EventRemoteTransientException('offline');
      await declineIt(tester);

      expect(inOutcome(_declinedCopy), findsOneWidget);
      expect(card, findsNothing);
      expect(backs, 0);
    });

    testWidgets('Back while the event is read again: one snackbar', (
      tester,
    ) async {
      declines();
      final navigator = await push(tester);
      final read = Completer<EventSnapshot>();
      reads = () => read.future;
      await declineIt(tester);

      navigator.currentState!.pop();
      await animate(tester);
      expect(find.byType(EventDetailScreen), findsNothing);
      expect(inSnackBar(_declinedCopy), findsOneWidget);
      final said = tester.widget<SnackBar>(find.byType(SnackBar));

      read.completeError(_gone);
      await animate(tester);
      expect(tester.takeException(), isNull);
      expect(backs, 0);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)), same(said));
    });

    testWidgets('Back while the decline is out: a snackbar says it', (
      tester,
    ) async {
      final answer = Completer<PartyInvite>();
      server.onDecline = (_) => answer.future;
      final navigator = await push(tester);
      await declineIt(tester);
      navigator.currentState!.pop();
      await animate(tester);
      expect(find.byType(SnackBar), findsNothing);

      answer.complete(_invite);
      await animate(tester);

      expect(inSnackBar(_declinedCopy), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one already settled says so, without a list', (tester) async {
      server.onDecline = (_) async {
        inbox(const []);
        throw inviteRefused(
          409,
          code: 'INVITE_NOT_OUTSTANDING',
          state: 'Revoked',
        );
      };
      await show(tester);
      await declineIt(tester);

      expect(inOutcome(_settledCopy), findsOneWidget);
      expect(toneOf(tester), BgeBannerTone.warning);
      expect(card, findsNothing);
    });

    testWidgets('an invite that went while the dialog was open sends '
        'nothing, and says so once', (tester) async {
      final handle = tester.ensureSemantics();
      final ways = <String, void Function()>{
        'the viewer attends': () => cache.add(_viewed(attending: true)),
        'a lookup finds none': () {
          inbox(const []);
          tester
              .element(card)
              .read<EventDetailBloc>()
              .add(const EventDetailRetryRequested());
        },
      };
      for (final MapEntry(key: why, value: goes) in ways.entries) {
        inbox([_invite]);
        await show(tester);
        await press(tester, decline);
        goes();
        await animate(tester);
        expect(
          find.byKey(EventDetailScreen.receivedInviteKey, skipOffstage: false),
          findsNothing,
          reason: why,
        );

        await press(tester, confirm);

        expect(server.writes, isEmpty, reason: why);
        expect(tester.takeException(), isNull, reason: why);
        expect(inOutcome(_settledCopy), findsOneWidget, reason: why);
        expect(toneOf(tester), BgeBannerTone.warning, reason: why);
        expect(liveRegionSaying(_settledCopy), findsOne, reason: why);
        expect(find.byType(SnackBar), findsNothing, reason: why);
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
      }
      handle.dispose();
    });
  });

  group('refused, where the event is gone too', () {
    /// From here the host has revoked the invite, which was what let the
    /// viewer read the event.
    void revoked() {
      Never settled() {
        inbox(const []);
        reads = () => throw _gone;
        throw inviteRefused(
          409,
          code: 'INVITE_NOT_OUTSTANDING',
          state: 'Revoked',
        );
      }

      server
        ..onAccept = ((_) async => settled())
        ..onDecline = (_) async => settled();
    }

    /// Reads the event again, as a pull would, over whatever is on top.
    void reread(WidgetTester tester) => tester
        .element(
          find.byKey(EventDetailScreen.receivedInviteKey, skipOffstage: false),
        )
        .read<EventDetailBloc>()
        .add(const EventDetailRetryRequested());

    for (final answer in ['accept', 'decline']) {
      testWidgets('$answer: says why and leaves, once, showing neither a '
          'banner nor not found', (tester) async {
        final handle = tester.ensureSemantics();
        revoked();
        await push(tester);
        if (answer == 'accept') {
          await tester.ensureVisible(accept);
          await tester.pump();
          await tester.tap(accept);
        } else {
          await press(tester, decline);
          await tester.tap(confirm);
        }
        // Each frame of the read's end and of the exit.
        final said = <SnackBar>{};
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(notFound, findsNothing, reason: 'frame $i');
          expect(outcome, findsNothing, reason: 'frame $i');
          expect(
            liveRegionSaying(_settledCopy).evaluate().length,
            lessThanOrEqualTo(1),
            reason: 'frame $i',
          );
          said.addAll(tester.widgetList<SnackBar>(find.byType(SnackBar)));
        }
        await animate(tester);

        expect(server.writes, ['$answer(i_1)']);
        expect(backs, 1);
        expect(find.byType(EventDetailScreen), findsNothing);
        expect(find.text('Home'), findsOneWidget);
        expect(inSnackBar(_settledCopy), findsOneWidget);
        expect(said, hasLength(1));
        handle.dispose();
      });
    }

    testWidgets('the card stays busy until the event has been read again, '
        'and only then is a refusal said', (tester) async {
      server.onAccept = (_) async {
        inbox(const []);
        throw inviteRefused(410);
      };
      await show(tester);
      final read = Completer<EventSnapshot>();
      reads = () => read.future;
      await press(tester, accept);

      expect(busy, findsOneWidget);
      expect(outcome, findsNothing);

      read.complete(cached.snapshot);
      await animate(tester);

      expect(toneOf(tester), BgeBannerTone.warning);
      expect(card, findsNothing);
      expect(backs, 0);
    });

    testWidgets('a read that fails leaves the banner, and the card', (
      tester,
    ) async {
      revoked();
      await show(tester);
      server.onAccept = (_) async => throw inviteRefused(410);
      reads = () => throw const EventRemoteTransientException('offline');
      await press(tester, accept);

      expect(toneOf(tester), BgeBannerTone.warning);
      expect(card, findsOneWidget);
      expect(busy, findsNothing);
      expect(backs, 0);
    });

    testWidgets('under another route: said, and the screen stays on not '
        'found', (tester) async {
      revoked();
      final settled = server.onAccept!;
      final go = Completer<void>();
      server.onAccept = (id) => go.future.then((_) => settled(id));
      final navigator = await push(tester);
      await press(tester, accept);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Over it')),
        ),
      );
      await animate(tester);
      go.complete();
      await animate(tester);

      expect(backs, 0);
      expect(inSnackBar(_settledCopy), findsOneWidget);
      navigator.currentState!.pop();
      await animate(tester);
      expect(notFound, findsOneWidget);
    });

    testWidgets('under a dialog on the root navigator, over a nested one: '
        'said, and the dialog and the screen stay (#629)', (tester) async {
      revoked();
      final settled = server.onAccept!;
      final go = Completer<void>();
      server.onAccept = (id) => go.future.then((_) => settled(id));
      // As the app's shell holds its pages, which a dialog leaves current.
      await tester.pumpWidget(
        app(
          Navigator(
            onGenerateRoute: (_) =>
                MaterialPageRoute<void>(builder: (_) => screen()),
          ),
        ),
      );
      await animate(tester);
      cache.add(cached);
      await animate(tester);
      await press(tester, accept);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(EventDetailScreen)),
          builder: (_) => const AlertDialog(title: Text('Over')),
        ),
      );
      await animate(tester);
      go.complete();
      await animate(tester);

      expect(backs, 0);
      expect(inSnackBar(_settledCopy), findsOneWidget);
      expect(find.text('Over'), findsOneWidget);
      Navigator.of(tester.element(find.text('Over'))).pop();
      await animate(tester);
      expect(notFound, findsOneWidget);
    });

    testWidgets('Back while the event is read again: one snackbar', (
      tester,
    ) async {
      revoked();
      final settled = server.onAccept!;
      final read = Completer<EventSnapshot>();
      server.onAccept = (id) async {
        try {
          return await settled(id);
        } finally {
          reads = () => read.future;
        }
      };
      final navigator = await push(tester);
      await press(tester, accept);
      navigator.currentState!.pop();
      await animate(tester);

      expect(inSnackBar(_settledCopy), findsOneWidget);
      final said = tester.widget<SnackBar>(find.byType(SnackBar));
      read.completeError(_gone);
      await animate(tester);
      expect(tester.takeException(), isNull);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)), same(said));
    });

    testWidgets('a decline confirmed once the page shows not found sends '
        'nothing, says why and leaves', (tester) async {
      await push(tester);
      await press(tester, decline);
      reads = () => throw _gone;
      reread(tester);
      await animate(tester);
      expect(
        find.byKey(EventDetailScreen.notFoundKey, skipOffstage: false),
        findsOneWidget,
      );

      await press(tester, confirm);

      expect(server.writes, isEmpty);
      expect(inSnackBar(_settledCopy), findsOneWidget);
      expect(backs, 1);
      expect(find.byType(EventDetailScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an answer that fails once the page shows not found is said '
        'as the screen leaves', (tester) async {
      final answer = Completer<PartyInvite>();
      server.onDecline = (_) => answer.future;
      await push(tester);
      await declineIt(tester);
      reads = () => throw _gone;
      reread(tester);
      await animate(tester);
      expect(notFound, findsOneWidget);

      answer.completeError(inviteOffline());
      await animate(tester);

      expect(find.byType(SnackBar), findsOneWidget);
      expect(backs, 1);
      expect(find.byType(EventDetailScreen), findsNothing);
    });
  });

  testWidgets('a press that lands after the screen has gone does nothing', (
    tester,
  ) async {
    await show(tester);
    final pressed = tester.widget<EventReceivedInviteCard>(card);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);

    pressed.onAccept();
    pressed.onDecline();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(server.writes, isEmpty);
  });

  testWidgets('offline, both wait, and one note says why', (tester) async {
    final offline = ValueNotifier(true);
    addTearDown(offline.dispose);
    await show(tester, offline: offline);

    expect(offered(tester, accept), isFalse);
    expect(offered(tester, decline), isFalse);
    expect(inCard(_onlineOnlyCopy), findsOneWidget);

    offline.value = false;
    await settle(tester);
    expect(offered(tester, accept), isTrue);
    expect(inCard(_onlineOnlyCopy), findsNothing);
  });

  group('keyboard focus', () {
    /// The focus of the button [finder] finds.
    FocusNode focusOf(WidgetTester tester, Finder finder) => Focus.of(
      tester.element(
        find
            .descendant(
              of: finder,
              matching: find.byType(RichText, skipOffstage: false),
              skipOffstage: false,
            )
            .first,
      ),
    );

    /// Whether the page's own title, over the event's, has focus.
    bool onTitle(WidgetTester tester) {
      final node = FocusManager.instance.primaryFocus!;
      return node.skipTraversal &&
          find
              .descendant(
                of: find.byWidgetPredicate(
                  (widget) => widget is Focus && widget.focusNode == node,
                  skipOffstage: false,
                ),
                matching: find.text('Events', skipOffstage: false),
                skipOffstage: false,
              )
              .evaluate()
              .isNotEmpty;
    }

    Future<void> focus(WidgetTester tester, Finder finder) async {
      focusOf(tester, finder).requestFocus();
      await tester.pump();
      expect(focusOf(tester, finder).hasPrimaryFocus, isTrue);
    }

    Future<void> enter(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await animate(tester);
    }

    testWidgets('Accept keeps it while out, then Dismiss has it, then the '
        'title', (tester) async {
      joins();
      final joined = server.onAccept!;
      final go = Completer<void>();
      server.onAccept = (id) => go.future.then((_) => joined(id));
      await show(tester);
      await focus(tester, accept);
      await enter(tester);

      expect(focusOf(tester, accept).hasPrimaryFocus, isTrue);
      await enter(tester);
      expect(server.writes, ['accept(i_1)']);

      go.complete();
      await animate(tester);
      await animate(tester);
      expect(focusOf(tester, dismiss).hasPrimaryFocus, isTrue);

      await enter(tester);
      expect(outcome, findsNothing);
      expect(onTitle(tester), isTrue);
    });

    testWidgets('an accept that failed leaves it on Accept', (tester) async {
      server.onAccept = (_) async => throw inviteOffline();
      await show(tester);
      await focus(tester, accept);
      await enter(tester);

      expect(outcome, findsOneWidget);
      expect(focusOf(tester, accept).hasPrimaryFocus, isTrue);
    });

    testWidgets('Decline cancelled gives it back to Decline', (tester) async {
      await show(tester);
      await focus(tester, decline);
      await enter(tester);
      await press(tester, find.text('Cancel'));

      expect(focusOf(tester, decline).hasPrimaryFocus, isTrue);
    });

    testWidgets('a decline done puts it on Dismiss', (tester) async {
      declines();
      await show(tester);
      await focus(tester, decline);
      await enter(tester);
      await press(tester, confirm);
      await animate(tester);

      expect(focusOf(tester, dismiss).hasPrimaryFocus, isTrue);
    });

    testWidgets('a sync that brings attendance moves it from Accept to the '
        'title', (tester) async {
      await show(tester);
      await focus(tester, accept);
      cache.add(_viewed(attending: true));
      await animate(tester);

      expect(card, findsNothing);
      expect(onTitle(tester), isTrue);
    });

    testWidgets('an invite that went behind the dialog leaves it on the '
        'title', (tester) async {
      await show(tester);
      await focus(tester, decline);
      await enter(tester);
      cache.add(_viewed(attending: true));
      await animate(tester);
      await press(tester, find.text('Cancel'));

      expect(onTitle(tester), isTrue);
    });

    testWidgets('and a decline confirmed for it puts it on Dismiss', (
      tester,
    ) async {
      await show(tester);
      await focus(tester, decline);
      await enter(tester);
      cache.add(_viewed(attending: true));
      await animate(tester);
      await press(tester, confirm);

      expect(server.writes, isEmpty);
      expect(focusOf(tester, dismiss).hasPrimaryFocus, isTrue);
      await enter(tester);
      expect(outcome, findsNothing);
      expect(onTitle(tester), isTrue);
    });

    testWidgets('a failure retired under Dismiss moves it to the title', (
      tester,
    ) async {
      final read = Completer<void>();
      server.onAccept = (_) async {
        cached = _viewed(attending: true);
        throw inviteOffline();
      };
      await show(tester);
      reads = () => read.future.then((_) => cached.snapshot);
      await press(tester, accept);
      await focus(tester, dismiss);

      read.complete();
      await animate(tester);

      expect(outcome, findsNothing);
      expect(onTitle(tester), isTrue);
    });
  });

  group('accessibility audit', () {
    late ValueNotifier<bool> offline;

    setUp(() {
      offline = ValueNotifier(true);
      addTearDown(offline.dispose);
    });

    Widget Function(ThemeData) page({bool isOffline = false}) =>
        (theme) =>
            app(screen(), theme: theme, offline: isOffline ? offline : null);

    /// Shows [cached], and lets the read and the lookup end.
    Future<void> showing(WidgetTester tester) async {
      cache.add(cached);
      await animate(tester);
      expect(card, findsOneWidget);
    }

    auditScreen(
      'EventDetailScreen received invite, whole page',
      build: page(),
      arrange: (tester) async {
        await showing(tester);
        await useWholePage(tester);
        expect(accept, findsOneWidget);
        expect(decline, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'EventDetailScreen received invite offline, whole page',
      build: page(isOffline: true),
      arrange: (tester) async {
        await showing(tester);
        await useWholePage(tester);
        expect(inCard(_onlineOnlyCopy), findsOneWidget);
        expectWholePage(tester);
      },
    );

    // The spinner never settles.
    auditScreen(
      'EventDetailScreen received invite answering',
      build: page(),
      settle: false,
      arrange: (tester) async {
        final answer = Completer<InviteAcceptance>();
        addTearDown(() => answer.complete(_joined));
        server.onAccept = (_) => answer.future;
        await showing(tester);
        await press(tester, accept);
        // Tall enough for the whole page, as useWholePage has it.
        tester.view.physicalSize =
            Size(
              tester.view.physicalSize.width / tester.view.devicePixelRatio,
              6000,
            ) *
            tester.view.devicePixelRatio;
        await tester.pump();
        expect(busy, findsOneWidget);
      },
    );

    auditScreen(
      'EventDetailScreen received invite to a cancelled event, whole page',
      build: page(),
      arrange: (tester) async {
        cached = _viewed(status: EventStatus.cancelled);
        await showing(tester);
        await useWholePage(tester);
        expect(accept, findsNothing);
        expect(decline, findsOneWidget);
        expectWholePage(tester);
      },
    );

    auditScreen(
      'EventDetailScreen received invite decline dialog',
      build: page(),
      arrange: (tester) async {
        await showing(tester);
        await press(tester, decline);
        expect(confirm, findsOneWidget);
      },
    );

    // Each tone the outcome's banner has.
    for (final (tone, answers) in [
      (BgeBannerTone.success, joins),
      (
        BgeBannerTone.warning,
        () => server.onAccept = (_) async => throw inviteRefused(409),
      ),
      (
        BgeBannerTone.error,
        () => server.onAccept = (_) async => throw inviteOffline(),
      ),
    ]) {
      auditScreen(
        'EventDetailScreen received invite outcome, ${tone.name}, whole page',
        build: page(),
        arrange: (tester) async {
          answers();
          await showing(tester);
          await press(tester, accept);
          await useWholePage(tester);
          expect(toneOf(tester), tone);
          expectWholePage(tester);
        },
      );
    }
  });
}
