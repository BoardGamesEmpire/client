import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:events/events.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/game_collection.dart';
import 'package:go_router/go_router.dart';
import 'package:household/household.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:sync_queue/sync_queue.dart';

import '../support/active_server_fakes.dart';
import '../support/navigation.dart';
import '../support/no_later_recoveries.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    with NoLaterRecoveries
    implements AppBootstrapCubit {}

class _MockStorage extends Mock implements Storage {}

class _MockQueue extends Mock implements SyncQueueRepository {}

class _MockGameCollectionRepository extends Mock
    implements GameCollectionRepository {}

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

class _MockEventRepository extends Mock implements EventRepository {}

class _MockDrain extends Mock implements SyncQueueDrain {}

class _MockSender extends Mock implements SyncOperationSender {}

class _MockUserRemote extends Mock implements UserRemoteDataSource {}

class _MockSharing extends Mock implements CollectionSharingRepository {}

class _MockExcludedGamesSync extends Mock implements ExcludedGamesSync {}

class _MockHomeLayouts extends Mock implements HomeLayoutRepository {}

/// A parked add for the game [_title] names.
final _stuckAdd = SyncQueueEntry(
  id: 'q1',
  payload: const AddToCollectionOperation(
    localId: 'gc-1',
    platformGameId: 'pg-1',
    medium: 'Physical',
  ).serialized,
  status: SyncStatus.failed,
  retryCount: SyncQueueEntry.maxRetries,
  createdAt: DateTime.utc(2026, 10),
);

/// A parked event create (#499).
final _stuckEventCreate = SyncQueueEntry(
  id: 'q2',
  payload: const CreateEventOperation(
    localId: 'ev-local',
    draft: EventDraft(title: 'Game night'),
  ).serialized,
  status: SyncStatus.failed,
  retryCount: SyncQueueEntry.maxRetries,
  createdAt: DateTime.utc(2026, 10),
);

/// A parked exclusion of an entry from the household [_householdId] (#493).
final _stuckExclusion = SyncQueueEntry(
  id: 'q3',
  payload: const ExcludeGameOperation(
    householdId: _householdId,
    collectionEntryId: 'gc-1',
  ).serialized,
  status: SyncStatus.failed,
  retryCount: SyncQueueEntry.maxRetries,
  createdAt: DateTime.utc(2026, 10),
);

/// A parked change to the home page (#1371).
final _stuckHomeLayout = SyncQueueEntry(
  id: 'q4',
  payload: SaveHomeLayoutOperation(
    HomeLayout(const [HomeLayoutEntry(HomeSectionIds.stats)]),
  ).serialized,
  status: SyncStatus.failed,
  retryCount: SyncQueueEntry.maxRetries,
  createdAt: DateTime.utc(2026, 10),
);

/// A parked event create the form takes as it stands, titled [title], under
/// the entry [id] (#590).
SyncQueueEntry _parkedCreate(String id, String title) => SyncQueueEntry(
  id: id,
  payload: CreateEventOperation(
    localId: 'ev-$id',
    draft: EventDraft(
      title: title,
      occurrences: [EventOccurrenceDraft(startDate: DateTime.utc(2027, 3, 6))],
    ),
  ).serialized,
  status: SyncStatus.failed,
  retryCount: SyncQueueEntry.maxRetries,
  refusal: const SyncRefusal(status: 400),
  createdAt: DateTime.utc(2026, 10),
);

/// The event [id] as the cache holds it.
Event _cachedEvent(String id, {bool isLocalOnly = false}) => Event(
  id: id,
  title: 'Game night',
  createdById: 'u1',
  type: EventType.casualGathering,
  reach: Reach.friends,
  status: EventStatus.scheduled,
  schedulingMode: EventSchedulingMode.fixed,
  isLocalOnly: isLocalOnly,
  createdAt: DateTime.utc(2026, 10),
  updatedAt: DateTime.utc(2026, 10),
);

const _householdId = 'h1';
const _title = 'Brass';
const _noticeCopy = "1 change couldn't be sent to the server.";

/// The #190 shell wiring through the real composition: the home notice and
/// its gate, the route it opens, and a discard reaching the session's
/// repository and its cache's refresher.
///
/// The screen's own behaviour is pinned in `sync_queue`. What only this file
/// can check is that the shell hands it what the session registered.
void main() {
  late _MockAppBootstrapCubit cubit;
  late _MockQueue queue;
  late _MockGameCollectionRepository collection;
  late _MockEventRepository events;
  late _MockHouseholdRepository households;
  late _MockDrain drain;
  late List<SyncQueueEntry> stuck;

  setUpAll(() {
    registerFallbackValue(const EventDraft(title: 'x'));
    registerFallbackValue(
      const CreateEventOperation(
        localId: 'x',
        draft: EventDraft(title: 'x'),
      ),
    );
  });

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any<dynamic>())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;

    stuck = [_stuckAdd];
    queue = _MockQueue();
    when(() => queue.watchStuckEntries())
        .thenAnswer((_) => Stream.value(stuck));
    // The navigation drawer's status line counts it (#47).
    when(() => queue.watchPendingCount()).thenAnswer((_) => Stream.value(0));
    when(() => queue.getEntry('q1')).thenAnswer((_) async => _stuckAdd);

    collection = _MockGameCollectionRepository();
    when(() => collection.titleOf('gc-1')).thenAnswer((_) async => _title);
    when(() => collection.discardQueuedOp('q1')).thenAnswer((_) async => true);
    // Home's stats card reads it.
    when(collection.watchCollectionListItems)
        .thenAnswer((_) => Stream.value(const []));

    events = _MockEventRepository();
    when(events.watchAttendingEventListItems)
        .thenAnswer((_) => Stream.value(const []));
    drain = _MockDrain();
    when(() => drain.drainAfterChange()).thenAnswer((_) async {});
    households = _MockHouseholdRepository();
    when(households.watchHouseholds).thenAnswer((_) => Stream.value(const []));
  });

  Future<void> pumpHome(
    WidgetTester tester, {
    bool withSession = true,
    bool withDrain = true,
    bool withQueue = true,
    SyncOperationSender? sender,
    UserRemoteDataSource? users,
    GameCollectionRefresher? refresher,
    EventRefresher? eventRefresher,
    CollectionSharingRepository? sharing,
    ExcludedGamesSync? excludedGamesSync,
    HomeLayoutRepository? homeLayouts,
    HomeLayoutRefresher? homeLayoutRefresher,
  }) async {
    when(() => cubit.activeServerScope).thenReturn(
      FakeActiveServerScope(
        buildActiveServer(
          FakeAuthRepository(initialSession: testAuthResponse()),
          syncQueueRepository: withSession && withQueue ? queue : null,
          syncOperationSender: sender,
          userRemoteDataSource: users,
          syncQueueDrain: withSession && withDrain ? drain : null,
          gameCollectionRepository: withSession ? collection : null,
          householdRepository: withSession ? households : null,
          eventRepository: withSession ? events : null,
          gameCollectionRefresher: refresher,
          eventRefresher: eventRefresher,
          collectionSharingRepository: sharing,
          excludedGamesSync: excludedGamesSync,
          homeLayoutRepository: homeLayouts,
          homeLayoutRefresher: homeLayoutRefresher,
        ),
      ),
    );
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    await tester.pumpWidget(BgeApp(bootstrapCubit: cubit));
    await tester.pumpAndSettle();
  }

  group('the home notice', () {
    testWidgets('shows while something is stuck', (tester) async {
      await pumpHome(tester);

      expect(find.text(_noticeCopy), findsOneWidget);
    });

    testWidgets('shows nothing while nothing is stuck', (tester) async {
      stuck = [];
      await pumpHome(tester);

      expect(find.byKey(StuckSyncOpsNotice.bannerKey), findsNothing);
    });

    testWidgets('is absent without a user session', (tester) async {
      await pumpHome(tester, withSession: false);

      expect(find.byKey(StuckSyncOpsNotice.bannerKey), findsNothing);
    });
  });

  testWidgets('review opens the screen, which lists the stuck op', (
    tester,
  ) async {
    await pumpHome(tester);

    await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
    await tester.pumpAndSettle();

    expect(find.byType(StuckSyncOpsScreen), findsOneWidget);
    expect(find.text('Add $_title to your collection'), findsOneWidget);
  });

  // #47: the drawer's status line counts what couldn't sync, and its
  // Review opens the screen home's notice opens.
  group("the drawer's Review", () {
    // When it runs, once the drawer has gone, is pinned in
    // `navigation_shell_test.dart`.
    testWidgets('closes the drawer and opens the stuck changes', (
      tester,
    ) async {
      await pumpHome(tester);
      await openMenu(tester);
      expect(find.text("1 change couldn't sync"), findsOneWidget);

      await tester.tap(find.byKey(SyncStatusLine.reviewKey));
      await tester.pumpAndSettle();

      expect(find.byKey(MenuDrawer.drawerKey), findsNothing);
      expect(find.byType(StuckSyncOpsScreen), findsOneWidget);
      expect(find.text('Add $_title to your collection'), findsOneWidget);
    });

    testWidgets('on the screen it opens, only closes the drawer', (
      tester,
    ) async {
      await pumpHome(tester);
      await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
      await tester.pumpAndSettle();
      await openMenu(tester);

      await tester.tap(find.byKey(SyncStatusLine.reviewKey));
      await tester.pumpAndSettle();

      expect(find.byKey(MenuDrawer.drawerKey), findsNothing);
      expect(
        find.byType(StuckSyncOpsScreen, skipOffstage: false),
        findsOneWidget,
        reason: 'a second copy would only add a step to Back',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
    });
  });

  testWidgets('without a drain registered, the stuck-changes route is not '
      'available', (tester) async {
    await pumpHome(tester, withDrain: false);
    expect(find.byKey(StuckSyncOpsNotice.bannerKey), findsNothing);

    GoRouter.of(tester.element(find.byType(HomeScreen)))
        .go(AppRoutes.stuckChanges);
    await tester.pumpAndSettle();

    expect(find.byType(NotYetAvailableScreen), findsOneWidget);
    expect(find.byType(StuckSyncOpsScreen), findsNothing);
  });

  testWidgets("a retry goes through the session's drain", (tester) async {
    when(() => queue.retry('q1')).thenAnswer((_) async => true);
    await pumpHome(tester);
    await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(StuckSyncOpsScreen.retryKey('q1')));
    await tester.pumpAndSettle();

    verify(() => drain.drainAfterChange()).called(1);
  });

  testWidgets("a discard undoes through the session's repository and "
      'refreshes the collection with a pass of its own', (tester) async {
    var joins = 0;
    var refreshes = 0;
    await pumpHome(
      tester,
      refresher: GameCollectionRefresher(
        () async => joins++,
        afterChange: () async => refreshes++,
      ),
    );
    await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(StuckSyncOpsScreen.discardConfirmKey));
    await tester.pumpAndSettle();

    verify(() => collection.discardQueuedOp('q1')).called(1);
    expect(refreshes, 1);
    expect(joins, 0, reason: 'a pass in flight may have passed the row');
  });

  testWidgets('a stuck event create can be discarded from the stuck changes '
      'screen', (tester) async {
    stuck = [_stuckEventCreate];
    when(() => queue.getEntry('q2')).thenAnswer((_) async => _stuckEventCreate);
    when(() => events.discardQueuedOp('q2')).thenAnswer((_) async => true);
    var refreshes = 0;
    await pumpHome(
      tester,
      eventRefresher: EventRefresher(() async => refreshes++),
    );
    await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
    await tester.pumpAndSettle();
    expect(find.text('Create the event “Game night”'), findsOneWidget);

    await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(StuckSyncOpsScreen.discardConfirmKey));
    await tester.pumpAndSettle();

    verify(() => events.discardQueuedOp('q2')).called(1);
    expect(refreshes, 1);
  });

  group('changing a stuck event create (#590)', () {
    late _MockSender sender;
    late _MockUserRemote users;

    /// A replace of the create parked under [entry], or of any.
    Future<EventCreateReplacement> anyReplace([String? entry]) =>
        events.replaceQueuedCreate(
          syncQueueId: any(
            named: 'syncQueueId',
            that: entry == null ? null : equals(entry),
          ),
          localId: any(named: 'localId'),
          draft: any(named: 'draft'),
          counted: any(named: 'counted'),
        );

    /// The create [call], a replace, puts in the parked one's place.
    EventCreateReplaced replacement(Invocation call) => EventCreateReplaced((
      event: _cachedEvent('ev_new', isLocalOnly: true),
      syncQueueId: 'q6',
      operation: CreateEventOperation(
        localId: 'ev_new',
        draft: call.namedArguments[#draft] as EventDraft,
      ),
    ));

    setUp(() {
      sender = _MockSender();
      users = _MockUserRemote();
      final first = _parkedCreate('q4', 'Parked night');
      final second = _parkedCreate('q5', 'Parked weekend');
      stuck = [first];
      when(() => queue.getEntry('q4')).thenAnswer((_) async => first);
      when(() => queue.getEntry('q5')).thenAnswer((_) async => second);
      when(anyReplace).thenAnswer((call) async => replacement(call));
      // Left open, as Drift's watch is.
      when(() => events.watchEvent(any())).thenAnswer(
        (call) => Stream.multi(
          (cache) => cache.add(
            EventDetail(
              snapshot: EventSnapshot(
                event: _cachedEvent(call.positionalArguments.first as String),
                occurrences: const [],
              ),
            ),
          ),
        ),
      );
      when(() => sender.deliver(any(), any()))
          .thenAnswer((_) async => const SyncDelivered(eventId: 'srv1'));
    });

    GoRouter routerOf(WidgetTester tester) =>
        GoRouter.of(tester.element(find.byType(Scaffold).last));

    Future<void> openTheList(WidgetTester tester) async {
      await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
      await tester.pumpAndSettle();
    }

    String titleShown(WidgetTester tester) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(CreateEventScreen.titleKey),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;

    /// Two parked creates, the queue losing whichever is replaced.
    void stuckTwice() {
      final changes = StreamController<List<SyncQueueEntry>>.broadcast();
      addTearDown(changes.close);
      stuck = [
        _parkedCreate('q4', 'Parked night'),
        _parkedCreate('q5', 'Parked weekend'),
      ];
      when(() => queue.watchStuckEntries()).thenAnswer(
        (_) => Stream.multi((watcher) {
          watcher.add(stuck);
          final following = changes.stream.listen(watcher.add);
          watcher.onCancel = following.cancel;
        }),
      );
      when(anyReplace).thenAnswer((call) async {
        final id = call.namedArguments[#syncQueueId];
        stuck = [...stuck.where((entry) => entry.id != id)];
        changes.add(stuck);
        return replacement(call);
      });
    }

    final change = find.byKey(StuckSyncOpsScreen.changeKey('q5'));

    Future<void> openTheSecondByKeyboard(WidgetTester tester) async {
      await tabToButton(tester, change);
      await pressKeyAndSettle(tester, LogicalKeyboardKey.enter);
      expect(titleShown(tester), 'Parked weekend');
    }

    testWidgets('a change submitted and gone back from leaves focus on the '
        'heading, not on another change', (tester) async {
      stuckTwice();
      await pumpHome(tester, sender: sender, users: users);
      await openTheList(tester);
      await openTheSecondByKeyboard(tester);

      await tester.ensureVisible(find.byKey(CreateEventScreen.submitKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CreateEventScreen.submitKey));
      await tester.pumpAndSettle();
      expect(find.byType(EventDetailScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byKey(StuckSyncOpsScreen.rowKey('q5')), findsNothing);
      expect(
        focusIsWithin(find.byKey(StuckSyncOpsScreen.headingKey)),
        isTrue,
        reason: '${FocusManager.instance.primaryFocus}',
      );
    });

    testWidgets('gone back from without a submit, focus is on its Change event '
        'again', (tester) async {
      stuckTwice();
      await pumpHome(tester, sender: sender, users: users);
      await openTheList(tester);
      await openTheSecondByKeyboard(tester);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(focusNodeOfButton(tester, change).hasPrimaryFocus, isTrue);
    });

    testWidgets('Change event opens the form filled in, and a submit leaves '
        'the event, with Back to the list', (tester) async {
      await pumpHome(tester, sender: sender, users: users);
      await openTheList(tester);

      await tester.tap(find.byKey(StuckSyncOpsScreen.changeKey('q4')));
      await tester.pumpAndSettle();

      expect(titleShown(tester), 'Parked night');

      await tester.ensureVisible(find.byKey(CreateEventScreen.submitKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CreateEventScreen.submitKey));
      await tester.pumpAndSettle();

      verify(() => anyReplace('q4')).called(1);
      expect(
        tester
            .widget<EventDetailScreen>(find.byType(EventDetailScreen))
            .eventId,
        'srv1',
      );

      // The spent form was replaced, so Back can't land on it (#162).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(StuckSyncOpsScreen), findsOneWidget);
      expect(find.byType(CreateEventScreen), findsNothing);
    });

    testWidgets('without a user search there is no Change event', (
      tester,
    ) async {
      await pumpHome(tester, sender: sender);
      await openTheList(tester);

      expect(find.byKey(StuckSyncOpsScreen.rowKey('q4')), findsOneWidget);
      expect(find.byKey(StuckSyncOpsScreen.changeKey('q4')), findsNothing);
    });

    testWidgets("going from one parked event's location to another's shows "
        'the second', (tester) async {
      await pumpHome(tester, sender: sender, users: users);
      routerOf(tester).go(AppRoutes.stuckEventCreateOf('q4'));
      await tester.pumpAndSettle();
      expect(titleShown(tester), 'Parked night');

      routerOf(tester).go(AppRoutes.stuckEventCreateOf('q5'));
      await tester.pumpAndSettle();

      expect(titleShown(tester), 'Parked weekend');

      // A location gone to straight has the list beneath it.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(StuckSyncOpsScreen), findsOneWidget);
    });

    testWidgets("without a queue, a parked event's location is not available", (
      tester,
    ) async {
      await pumpHome(tester, sender: sender, users: users, withQueue: false);

      routerOf(tester).go(AppRoutes.stuckEventCreateOf('q4'));
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      expect(find.byType(ParkedEventCreateScreen), findsNothing);
    });
  });

  group('a stuck exclusion (#493)', () {
    late _MockSharing sharing;
    late _MockExcludedGamesSync excludedGames;

    setUp(() {
      sharing = _MockSharing();
      excludedGames = _MockExcludedGamesSync();
      stuck = [_stuckExclusion];
      when(() => queue.getEntry('q3')).thenAnswer((_) async => _stuckExclusion);
      when(() => sharing.discardQueuedOp('q3')).thenAnswer((_) async => true);
      when(() => households.getHousehold(_householdId))
          .thenAnswer((_) async => null);
      when(() => excludedGames.refreshAfterChange(any()))
          .thenAnswer((_) async {});
    });

    Future<void> discard(WidgetTester tester) async {
      await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(StuckSyncOpsScreen.discardConfirmKey));
      await tester.pumpAndSettle();
    }

    testWidgets("a discard undoes through the session's sharing repository "
        "and refreshes that household's excluded games with a pass of its "
        'own', (tester) async {
      await pumpHome(
        tester,
        sharing: sharing,
        excludedGamesSync: excludedGames,
      );

      await discard(tester);

      verify(() => sharing.discardQueuedOp('q3')).called(1);
      verify(() => excludedGames.refreshAfterChange(_householdId)).called(1);
    });

    testWidgets('a discard without an excluded games sync still discards', (
      tester,
    ) async {
      await pumpHome(tester, sharing: sharing);

      await discard(tester);

      verify(() => sharing.discardQueuedOp('q3')).called(1);
    });
  });

  testWidgets("a discarded home page change undoes through the session's "
      "home layouts, and reads the server's with a pass of its own (#1371)", (
    tester,
  ) async {
    final homeLayouts = _MockHomeLayouts();
    stuck = [_stuckHomeLayout];
    when(() => queue.getEntry('q4')).thenAnswer((_) async => _stuckHomeLayout);
    when(homeLayouts.watch)
        .thenAnswer((_) => Stream.value(const HomeLayouts()));
    when(() => homeLayouts.discardQueuedOp('q4')).thenAnswer((_) async => true);
    final reads = <String>[];
    await pumpHome(
      tester,
      homeLayouts: homeLayouts,
      homeLayoutRefresher: HomeLayoutRefresher(
        () async => reads.add('joins a running one'),
        afterChange: () async => reads.add('its own'),
      ),
    );

    await tester.tap(find.byKey(StuckSyncOpsNotice.reviewKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(StuckSyncOpsScreen.discardKey('q4')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(StuckSyncOpsScreen.discardConfirmKey));
    await tester.pumpAndSettle();

    verify(() => homeLayouts.discardQueuedOp('q4')).called(1);
    expect(reads, ['its own']);
  });
}
