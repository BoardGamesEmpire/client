import 'dart:async';

import 'package:bge_test_support/session.dart';
import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/services.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';
import '../support/fake_connectivity.dart';
import '../support/fake_event_remote.dart';

class _MockEventRepository extends Mock implements EventRepository {}

const _onlineOnlyCopy = "Available when you're online";
const _savedCopy = 'Rules saved.';
const _failedTitle = "The rules weren't saved";
const _unsettledTitle = 'The rules may not have been saved';
const _offlineCopy =
    "Couldn't reach the server. Check your connection and try again.";
const _refusedCopy =
    "You can't change this date's rules any more. Your role on this event "
    'may have changed.';
const _invalidCopy =
    "The server didn't accept these rules. Check them and try again.";
const _overScopeCopy = "The event's own rules don't let a date change these.";
const _unknownReferenceCopy =
    "These rules name something the server doesn't know. Go back, refresh "
    'the event and try again.';
const _errorCopy = 'Something went wrong. Try again.';

final _at = DateTime.utc(2026, 11, 18);

/// The page's clock: before the date, which is on 20 December.
final _now = DateTime.utc(2026, 12);

Event _event({String? householdId}) => Event(
  id: 'ev_1',
  title: 'Game night',
  createdById: 'u_host',
  householdId: householdId,
  type: EventType.strategyNight,
  reach: Reach.friends,
  status: EventStatus.scheduled,
  schedulingMode: EventSchedulingMode.fixed,
  createdAt: _at,
  updatedAt: _at,
);

/// The date `o1`, a confirmed one in December called Saturday.
EventOccurrence _date({
  OccurrenceStatus status = OccurrenceStatus.confirmed,
  DateTime? start,
}) => confirmed(
  'o1',
  start ?? DateTime.utc(2026, 12, 20, 19),
).copyWith(label: 'Saturday', status: status);

/// `ev_1`'s rules: [mode], and the vote settings it stores, which a date
/// that doesn't vote on its own still names.
EventPolicy _policy({
  GameAdditionMode mode = GameAdditionMode.requiresVote,
  VoteThresholdType threshold = VoteThresholdType.supermajority,
  int? thresholdValue = 75,
  VoteQuorumType quorum = VoteQuorumType.percentOfAttendees,
  int? quorumValue = 40,
  int? window = 48,
}) => EventPolicy(
  id: 'p_1',
  eventId: 'ev_1',
  allowMemberInvites: true,
  allowGuestInvites: false,
  restrictToGameCategories: false,
  requireHostApprovalToJoin: false,
  allowSpectators: false,
  strictCapacity: false,
  gameAdditionMode: mode,
  restrictToAttendeePool: false,
  voteThresholdType: threshold,
  voteThresholdValue: thresholdValue,
  voteQuorumType: quorum,
  voteQuorumValue: quorumValue,
  votingWindowHours: window,
  voteEligibility: VoteEligibility.allAttendees,
  interestedWeight: InterestedWeight.asAbstain,
  createdAt: _at,
  updatedAt: _at,
);

/// The date's own rules: what is given, on an empty set.
EventOccurrencePolicy _own({
  GameAdditionMode? mode,
  VoteThresholdType? thresholdType,
  int? thresholdValue,
  VoteQuorumType? quorumType,
  int? quorumValue,
  int? window,
}) => occurrencePolicyOn('o1').copyWith(
  gameAdditionMode: mode,
  voteThresholdType: thresholdType,
  voteThresholdValue: thresholdValue,
  voteQuorumType: quorumType,
  voteQuorumValue: quorumValue,
  votingWindowHours: window,
);

/// `ev_1` as the cache holds it, seen by a viewer holding [role].
///
/// [own] is the date's rules as the read carried them: none for a date
/// that sets none, and null, with [read] false, for a read that carried
/// none at all.
EventDetail _detail({
  EventPolicy? policy,
  EventOccurrence? date,
  EventOccurrencePolicy? own,
  bool read = true,
  EventRole? role = EventRole.host,
  String? householdId,
}) => EventDetail(
  snapshot: EventSnapshot(
    event: _event(householdId: householdId),
    occurrences: [date ?? _date()],
    policy: policy ?? _policy(),
    occurrencePolicies: read ? [?own] : null,
  ),
  attendance: role == null
      ? null
      : attendance(EventParticipationStatus.attending).copyWith(role: role),
);

/// The page for a date's own rules (#1010) end to end, over a mocked cache
/// and a scripted server: what it opens with, who may change what, what Save
/// sends, and how each answer ends.
void main() {
  late _MockEventRepository repository;
  late FakeConnectivity connectivity;
  late Stream<ConnectivityState> connectivityStates;
  late FakeSessionLease lease;
  late int leaves;

  /// The page's clock, which a test moves on.
  late DateTime clock;

  setUpAll(() {
    registerFallbackValue(_own());
  });

  setUp(() {
    repository = _MockEventRepository();
    connectivity = FakeConnectivity();
    connectivityStates = connectivity.watch().asBroadcastStream();
    lease = FakeSessionLease();
    leaves = 0;
    clock = _now;
    when(
      () => repository.cacheOccurrencePolicy(
        eventId: any(named: 'eventId'),
        policy: any(named: 'policy'),
      ),
    ).thenAnswer((_) async => true);
  });

  tearDown(() => connectivity.close());

  /// The cache answering [detail] first.
  void cache(EventDetail? detail) {
    when(
      () => repository.watchEvent(any()),
    ).thenAnswer((_) => Stream.value(detail));
  }

  /// A server answering each edit with [answer], or with the date's rules
  /// with the window 6.
  FakeEventRemote serving({
    FutureOr<EventOccurrencePolicy?> Function(OccurrencePolicyEditRequest)?
    answer,
  }) => FakeEventRemote(
    (_) => throw UnimplementedError('the page reads no list'),
    occurrencePolicyEdited: answer ?? (_) => _own(window: 6),
  );

  Widget harness({
    required EventRemoteDataSource remote,
    Future<void> Function()? refreshHouseholds,
    TextScaler? textScaler,
    ThemeData? theme,
  }) => MaterialApp(
    theme: theme ?? BgeTheme.light(),
    localizationsDelegates: EventsLocalizations.localizationsDelegates,
    supportedLocales: EventsLocalizations.supportedLocales,
    // As the shell hosts it, above the navigator.
    builder: (context, child) => StreamBuilder<ConnectivityState>(
      stream: connectivityStates,
      initialData: connectivity.current,
      builder: (context, state) {
        final offline = state.data == ConnectivityState.offline;
        return BgeConnectivityScope(
          offline: offline,
          noticeShowing: offline,
          onlineOnlyReason: _onlineOnlyCopy,
          child: textScaler == null
              ? child!
              : MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                  child: child!,
                ),
        );
      },
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => EditDateRulesScreen(
                eventId: 'ev_1',
                occurrenceId: 'o1',
                repository: repository,
                remote: remote,
                session: lease,
                refreshHouseholds: refreshHouseholds,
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
    Future<void> Function()? refreshHouseholds,
    TextScaler? textScaler,
  }) async {
    await tester.pumpWidget(
      harness(
        remote: remote ?? serving(),
        refreshHouseholds: refreshHouseholds,
        textScaler: textScaler,
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enterText(WidgetTester tester, Key field, String text) async {
    await reveal(tester, find.byKey(field));
    await tester.enterText(find.byKey(field), text);
    await tester.pumpAndSettle();
  }

  /// Opens the menu [field] and picks [option] from it.
  Future<void> choose(WidgetTester tester, Key field, String option) async {
    await reveal(tester, find.byKey(field));
    await tester.tap(find.byKey(field));
    await tester.pumpAndSettle();
    // The menu's copy, above the field's own.
    await tester.tap(find.text(option).last);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    final button = find.byKey(EditDateRulesScreen.saveKey);
    await reveal(tester, button);
    await tester.tap(button);
    await tester.pump();
  }

  Finder inSnackBar(String copy) =>
      find.descendant(of: find.byType(SnackBar), matching: find.text(copy));

  Finder inFailure(String copy) => find.descendant(
    of: find.byKey(EditDateRulesScreen.failureKey),
    matching: find.text(copy),
  );

  /// [text] at or under the widget keyed [key].
  Finder shows(Key key, String text) => find.descendant(
    of: find.byKey(key),
    matching: find.text(text),
    matchRoot: true,
  );

  TextField textField(WidgetTester tester, Key field) =>
      tester.widget<TextField>(
        find.descendant(
          of: find.byKey(field),
          matching: find.byType(TextField),
        ),
      );

  BgeSubmitButton saveButton(WidgetTester tester) =>
      tester.widget<BgeSubmitButton>(find.byKey(EditDateRulesScreen.saveKey));

  group('opening', () {
    testWidgets("opens with the date's overrides, and the event's value "
        'elsewhere', (tester) async {
      cache(_detail(own: _own(window: 12)));
      await open(tester);

      expect(find.text('Rules for Saturday'), findsOneWidget);
      // The date sets only the window.
      expect(
        shows(
          EditDateRulesScreen.gameAdditionKey,
          "Event's (Attendees vote)",
        ),
        findsOneWidget,
      );
      expect(
        textField(tester, EditDateRulesScreen.windowKey).controller!.text,
        '12',
      );
      expect(
        shows(EditDateRulesScreen.thresholdKey, "Event's (A set share)"),
        findsOneWidget,
      );
      expect(
        shows(
          EditDateRulesScreen.quorumKey,
          "Event's (A share of attendees)",
        ),
        findsOneWidget,
      );
      // The type is the event's, so its number is hidden.
      expect(find.byKey(EditDateRulesScreen.thresholdValueKey), findsNothing);
      expect(find.byKey(EditDateRulesScreen.quorumValueKey), findsNothing);
      // And what the event's window is.
      expect(find.text('Event\u{2019}s: 48 hours'), findsNothing);
      expect(find.text("Event's: 48 hours"), findsOneWidget);
    });

    testWidgets("a date's own types show with their numbers", (tester) async {
      cache(
        _detail(
          own: _own(
            mode: GameAdditionMode.requiresVote,
            thresholdType: VoteThresholdType.fixedCount,
            thresholdValue: 3,
            quorumType: VoteQuorumType.none,
          ),
        ),
      );
      await open(tester);

      expect(
        shows(EditDateRulesScreen.gameAdditionKey, 'Attendees vote'),
        findsOneWidget,
      );
      expect(
        shows(EditDateRulesScreen.thresholdKey, 'A set number'),
        findsOneWidget,
      );
      expect(
        textField(
          tester,
          EditDateRulesScreen.thresholdValueKey,
        ).controller!.text,
        '3',
      );
      expect(shows(EditDateRulesScreen.quorumKey, 'None'), findsOneWidget);
      expect(find.byKey(EditDateRulesScreen.quorumValueKey), findsNothing);
      expect(
        textField(tester, EditDateRulesScreen.windowKey).controller!.text,
        isEmpty,
      );
    });

    for (final (name, window, hint) in [
      ('hours', 48, "Event's: 48 hours"),
      ('none', null, "Event's: none"),
    ]) {
      testWidgets("the event's window ($name) is heard with the field", (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        cache(_detail(policy: _policy(window: window)));
        await open(tester);

        // The hint is the field's own, read as it takes focus.
        expect(
          tester.getSemantics(
            find.descendant(
              of: find.byKey(EditDateRulesScreen.windowKey),
              matching: find.byType(TextField),
            ),
          ),
          isSemantics(isTextField: true, hint: hint),
        );
        // And the visible line isn't a node of its own to be read twice.
        expect(find.text(hint), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text(hint),
            matching: find.byType(ExcludeSemantics),
          ),
          findsWidgets,
        );
        handle.dispose();
      });
    }

    testWidgets('an event with no window says so', (tester) async {
      cache(_detail(policy: _policy(window: null)));
      await open(tester);

      expect(find.text("Event's: none"), findsOneWidget);
    });

    testWidgets("shows a note when the dates' rules weren't read", (
      tester,
    ) async {
      cache(_detail(read: false));
      await open(tester);

      expect(find.byKey(EditDateRulesScreen.notReadKey), findsOneWidget);
      expect(find.byKey(EditDateRulesScreen.saveKey), findsNothing);
      expect(find.byKey(EditDateRulesScreen.gameAdditionKey), findsNothing);
    });

    testWidgets('shows not allowed for a viewer without editRules', (
      tester,
    ) async {
      cache(_detail(role: EventRole.organizer));
      await open(tester);

      expect(find.byKey(EditDateRulesScreen.notAllowedKey), findsOneWidget);
      expect(find.byKey(EditDateRulesScreen.saveKey), findsNothing);
    });

    for (final (name, date) in [
      ('a declined date', _date(status: OccurrenceStatus.declined)),
      ('a cancelled date', _date(status: OccurrenceStatus.cancelled)),
      ('a date that has passed', _date(start: DateTime.utc(2026, 11, 20))),
    ]) {
      testWidgets('shows not allowed on $name', (tester) async {
        cache(_detail(date: date));
        await open(tester);

        expect(find.byKey(EditDateRulesScreen.notAllowedKey), findsOneWidget);
      });
    }

    testWidgets("shows not allowed for a viewer who can't read the rules", (
      tester,
    ) async {
      // A participant holds no editRules, and reads no policy either: the
      // refusal, not the note about unread rules.
      cache(
        EventDetail(
          snapshot: EventSnapshot(
            event: _event(),
            occurrences: [_date()],
            occurrencePolicies: const [],
          ),
          attendance: attendance(
            EventParticipationStatus.attending,
          ).copyWith(role: EventRole.participant),
        ),
      );
      await open(tester);

      expect(find.byKey(EditDateRulesScreen.notAllowedKey), findsOneWidget);
    });

    testWidgets("shows not-here for an event this device doesn't hold", (
      tester,
    ) async {
      cache(null);
      await open(tester);

      expect(find.byKey(EditDateRulesScreen.notCachedKey), findsOneWidget);
    });

    testWidgets("shows not-here for a date the event doesn't hold", (
      tester,
    ) async {
      cache(
        EventDetail(
          snapshot: EventSnapshot(
            event: _event(),
            occurrences: const [],
            policy: _policy(),
            occurrencePolicies: const [],
          ),
          attendance: attendance(
            EventParticipationStatus.attending,
          ).copyWith(role: EventRole.host),
        ),
      );
      await open(tester);

      expect(find.byKey(EditDateRulesScreen.notCachedKey), findsOneWidget);
    });

    testWidgets("a later cache change doesn't fill the form again", (
      tester,
    ) async {
      final changes = StreamController<EventDetail?>.broadcast();
      addTearDown(changes.close);
      when(
        () => repository.watchEvent(any()),
      ).thenAnswer((_) => changes.stream);
      await tester.pumpWidget(harness(remote: serving()));
      await tester.tap(find.text('open'));
      await tester.pump();
      changes.add(_detail(own: _own(window: 12)));
      await tester.pumpAndSettle();

      changes.add(_detail(own: _own(window: 20)));
      await tester.pumpAndSettle();

      expect(
        textField(tester, EditDateRulesScreen.windowKey).controller!.text,
        '12',
      );
    });
  });

  group('the voting controls', () {
    testWidgets('voting controls follow the effective mode', (tester) async {
      // The event doesn't vote, and stores a threshold of everyone, which
      // its "Event's" entry names.
      cache(
        _detail(
          policy: _policy(
            mode: GameAdditionMode.direct,
            threshold: VoteThresholdType.unanimous,
            thresholdValue: null,
            quorum: VoteQuorumType.none,
            quorumValue: null,
          ),
        ),
      );
      await open(tester);

      expect(
        shows(
          EditDateRulesScreen.gameAdditionKey,
          "Event's (Anyone attending adds them)",
        ),
        findsOneWidget,
      );
      expect(find.byKey(EditDateRulesScreen.thresholdKey), findsNothing);
      expect(find.byKey(EditDateRulesScreen.quorumKey), findsNothing);
      expect(find.byKey(EditDateRulesScreen.windowKey), findsNothing);

      await choose(
        tester,
        EditDateRulesScreen.gameAdditionKey,
        'Attendees vote',
      );

      expect(
        shows(EditDateRulesScreen.thresholdKey, "Event's (Everyone)"),
        findsOneWidget,
      );
      expect(
        shows(EditDateRulesScreen.quorumKey, "Event's (None)"),
        findsOneWidget,
      );
      expect(find.byKey(EditDateRulesScreen.windowKey), findsOneWidget);
    });

    testWidgets('an event that stores only the server defaults names them', (
      tester,
    ) async {
      // Direct, with the default vote settings, which are what the server
      // applies where an event sets none. The page names them through
      // `effectiveGamePolicy`: simple majority, no quorum, and no window.
      //
      // The model can't tell the page's lookup from a direct read of the
      // policy: an `EventPolicy` stores its threshold and quorum types
      // whole (they are required, so never null), and the page never opens
      // over a null policy. So this can't fail for reading
      // `snapshot.policy` directly; it pins the defaults' names, and that
      // the window's note says none.
      final defaults = effectiveGamePolicy(null, null);
      expect(defaults.voteThresholdType, VoteThresholdType.simpleMajority);
      expect(defaults.voteQuorumType, VoteQuorumType.none);
      expect(defaults.votingWindowHours, isNull);
      cache(
        _detail(
          policy: _policy(
            mode: GameAdditionMode.direct,
            threshold: defaults.voteThresholdType,
            thresholdValue: null,
            quorum: defaults.voteQuorumType,
            quorumValue: null,
            window: defaults.votingWindowHours,
          ),
        ),
      );
      await open(tester);
      expect(find.byKey(EditDateRulesScreen.thresholdKey), findsNothing);

      await choose(
        tester,
        EditDateRulesScreen.gameAdditionKey,
        'Attendees vote',
      );

      expect(
        shows(EditDateRulesScreen.thresholdKey, "Event's (More than half)"),
        findsOneWidget,
      );
      expect(
        shows(EditDateRulesScreen.quorumKey, "Event's (None)"),
        findsOneWidget,
      );
      expect(find.text("Event's: none"), findsOneWidget);
    });

    testWidgets('a type this app does not know keeps its number through a '
        'save of the window', (tester) async {
      final remote = serving();
      cache(
        _detail(
          own: _own(
            mode: GameAdditionMode.requiresVote,
            thresholdType: VoteThresholdType.unknown,
            thresholdValue: 5,
          ),
        ),
      );
      await open(tester, remote: remote);
      // Shown as none, not as the event's.
      expect(tester.takeException(), isNull);
      expect(
        shows(EditDateRulesScreen.thresholdKey, "Event's (A set share)"),
        findsNothing,
      );
      expect(find.byKey(EditDateRulesScreen.thresholdValueKey), findsNothing);

      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(votingWindowHours: 6),
      );
    });

    testWidgets('a date that stops voting hides them, and sends none', (
      tester,
    ) async {
      final remote = serving();
      cache(_detail());
      await open(tester, remote: remote);
      // A bad number typed under the vote the date then leaves.
      await choose(tester, EditDateRulesScreen.thresholdKey, 'A set share');
      await enterText(tester, EditDateRulesScreen.thresholdValueKey, '20');

      await choose(
        tester,
        EditDateRulesScreen.gameAdditionKey,
        'Only hosts add them',
      );
      expect(find.byKey(EditDateRulesScreen.thresholdKey), findsNothing);
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(
          gameAdditionMode: GameAdditionMode.hostOnly,
        ),
      );
      expect(leaves, 1);
    });

    testWidgets('a window cleared under a vote the date then leaves is '
        'still cleared', (tester) async {
      final remote = serving();
      cache(
        _detail(
          policy: _policy(mode: GameAdditionMode.direct),
          own: _own(mode: GameAdditionMode.requiresVote, window: 12),
        ),
      );
      await open(tester, remote: remote);

      await enterText(tester, EditDateRulesScreen.windowKey, '');
      await choose(
        tester,
        EditDateRulesScreen.gameAdditionKey,
        "Event's (Anyone attending adds them)",
      );
      expect(find.byKey(EditDateRulesScreen.windowKey), findsNothing);
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(
          clearGameAdditionMode: true,
          clearVotingWindowHours: true,
        ),
      );
    });

    testWidgets('choosing a type starts its number at the default', (
      tester,
    ) async {
      cache(_detail());
      await open(tester);

      await choose(tester, EditDateRulesScreen.thresholdKey, 'A set share');
      expect(
        textField(
          tester,
          EditDateRulesScreen.thresholdValueKey,
        ).controller!.text,
        '66',
      );

      await choose(tester, EditDateRulesScreen.quorumKey, 'A set number');
      expect(
        textField(tester, EditDateRulesScreen.quorumValueKey).controller!.text,
        '3',
      );

      // A type that takes none has no field.
      await choose(tester, EditDateRulesScreen.thresholdKey, 'Everyone');
      expect(find.byKey(EditDateRulesScreen.thresholdValueKey), findsNothing);
    });

    testWidgets('a number out of its range refuses the save', (tester) async {
      final remote = serving();
      cache(_detail());
      await open(tester, remote: remote);
      await choose(tester, EditDateRulesScreen.thresholdKey, 'A set share');
      await enterText(tester, EditDateRulesScreen.thresholdValueKey, '20');

      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, isEmpty);
      expect(find.text('Enter a whole number from 51 to 100.'), findsOneWidget);
      expect(leaves, 0);
    });
  });

  group('saving', () {
    testWidgets('saves and leaves', (tester) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);

      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, hasLength(1));
      final sent = remote.occurrencePolicyEdits.single;
      expect(sent.eventId, 'ev_1');
      expect(sent.occurrenceId, 'o1');
      // Only what changed.
      expect(sent.update, EventOccurrencePolicyUpdate(votingWindowHours: 6));
      verify(
        () => repository.cacheOccurrencePolicy(
          eventId: 'ev_1',
          policy: any(named: 'policy'),
        ),
      ).called(1);
      expect(leaves, 1);
      expect(inSnackBar(_savedCopy), findsOneWidget);
      expect(find.byType(EditDateRulesScreen), findsNothing);
    });

    testWidgets('Save with nothing changed leaves without a SnackBar', (
      tester,
    ) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);

      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, isEmpty);
      expect(leaves, 1);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets("a type the date sets with the event's number saves the rest", (
      tester,
    ) async {
      final remote = serving();
      // The event's threshold is a share of 75, which the date's lays under
      // its own type.
      cache(
        _detail(
          own: _own(
            mode: GameAdditionMode.requiresVote,
            thresholdType: VoteThresholdType.supermajority,
          ),
        ),
      );
      await open(tester, remote: remote);

      expect(
        textField(
          tester,
          EditDateRulesScreen.thresholdValueKey,
        ).controller!.text,
        isEmpty,
      );
      expect(find.text("Event's: 75"), findsOneWidget);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(votingWindowHours: 6),
      );
      expect(find.text('Enter a whole number from 51 to 100.'), findsNothing);
      expect(leaves, 1);
    });

    testWidgets("a number the date sets under the event's type is kept", (
      tester,
    ) async {
      final remote = serving();
      cache(
        _detail(
          own: _own(mode: GameAdditionMode.requiresVote, quorumValue: 4),
        ),
      );
      await open(tester, remote: remote);

      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(votingWindowHours: 6),
      );
    });

    testWidgets("a number under the event's type shows, and emptied is "
        'cleared', (tester) async {
      final remote = serving();
      cache(
        _detail(
          own: _own(mode: GameAdditionMode.requiresVote, quorumValue: 4),
        ),
      );
      await open(tester, remote: remote);

      final field = find.byKey(EditDateRulesScreen.quorumValueKey);
      expect(
        find.descendant(of: field, matching: find.text('4')),
        findsOneWidget,
      );
      await enterText(tester, EditDateRulesScreen.quorumValueKey, '');
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(clearVoteQuorumValue: true),
      );
    });

    testWidgets('going back to the event\u{2019}s type clears it and its '
        'number', (tester) async {
      final remote = serving();
      cache(
        _detail(
          own: _own(
            thresholdType: VoteThresholdType.supermajority,
            thresholdValue: 70,
          ),
        ),
      );
      await open(tester, remote: remote);

      await choose(
        tester,
        EditDateRulesScreen.thresholdKey,
        "Event's (A set share)",
      );
      expect(find.byKey(EditDateRulesScreen.thresholdValueKey), findsNothing);
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(
          clearVoteThresholdType: true,
          clearVoteThresholdValue: true,
        ),
      );
    });

    testWidgets('a type chosen carries its number', (tester) async {
      final remote = serving();
      cache(_detail());
      await open(tester, remote: remote);

      await choose(tester, EditDateRulesScreen.quorumKey, 'A set number');
      await enterText(tester, EditDateRulesScreen.quorumValueKey, '4');
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(
          voteQuorumType: VoteQuorumType.fixedCount,
          voteQuorumValue: 4,
        ),
      );
    });

    testWidgets('a window emptied is cleared', (tester) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);

      await enterText(tester, EditDateRulesScreen.windowKey, '');
      await save(tester);
      await tester.pumpAndSettle();

      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(clearVotingWindowHours: true),
      );
    });

    testWidgets('a null answer is saved, and nothing is cached', (
      tester,
    ) async {
      final remote = serving(answer: (_) => null);
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);

      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();

      expect(leaves, 1);
      expect(inSnackBar(_savedCopy), findsOneWidget);
      verifyNever(
        () => repository.cacheOccurrencePolicy(
          eventId: any(named: 'eventId'),
          policy: any(named: 'policy'),
        ),
      );
    });

    testWidgets('offline: Save is disabled and says why', (tester) async {
      connectivity.current = ConnectivityState.offline;
      cache(_detail());
      await open(tester);

      expect(saveButton(tester).onPressed, isNull);
      expect(find.text(_onlineOnlyCopy), findsOneWidget);
      // The page itself reads offline, from the cache.
      expect(
        textField(tester, EditDateRulesScreen.windowKey).readOnly,
        isFalse,
      );

      connectivity.change(ConnectivityState.online);
      await tester.pumpAndSettle();

      expect(saveButton(tester).onPressed, isNotNull);
      expect(find.text(_onlineOnlyCopy), findsNothing);
    });

    testWidgets('nothing takes an edit while a save is on its way', (
      tester,
    ) async {
      final answer = Completer<EventOccurrencePolicy?>();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: serving(answer: (_) => answer.future));

      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pump();

      expect(find.text('Saving\u{2026}'), findsOneWidget);
      expect(textField(tester, EditDateRulesScreen.windowKey).readOnly, isTrue);
      expect(
        tester
            .widget<BgeDropdownField<GameAdditionMode?>>(
              find.byKey(EditDateRulesScreen.gameAdditionKey),
            )
            .readOnly,
        isTrue,
      );

      answer.complete(_own(window: 6));
      await tester.pumpAndSettle();
      expect(leaves, 1);
    });
  });

  group('the date stops offering its rules while the page is open', () {
    testWidgets('nothing takes an edit while the date is checked', (
      tester,
    ) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');

      // The check's read, held. Only reads from here on are counted.
      clearInteractions(repository);
      final read = Completer<EventDetail?>();
      when(
        () => repository.watchEvent(any()),
      ).thenAnswer((_) => Stream.fromFuture(read.future));
      await save(tester);
      await tester.pump();

      expect(find.text('Saving\u{2026}'), findsOneWidget);
      expect(textField(tester, EditDateRulesScreen.windowKey).readOnly, isTrue);
      // A second press asks nothing more.
      await tester.tap(find.byKey(EditDateRulesScreen.saveKey));
      await tester.pump();
      verify(() => repository.watchEvent(any())).called(1);

      read.complete(_detail(own: _own(window: 12)));
      await tester.pumpAndSettle();
      expect(
        remote.occurrencePolicyEdits.single.update,
        EventOccurrencePolicyUpdate(votingWindowHours: 6),
      );
      expect(leaves, 1);
    });

    testWidgets('a date that passes sends nothing, and says so', (
      tester,
    ) async {
      final remote = serving();
      // At 7 PM on the 20th, with no end.
      cache(_detail(own: _own(window: 12)));
      clock = DateTime.utc(2026, 12, 20, 18, 55);
      await open(tester, remote: remote);
      expect(find.byKey(EditDateRulesScreen.saveKey), findsOneWidget);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');

      clock = DateTime.utc(2026, 12, 20, 19, 5);
      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, isEmpty);
      expect(find.byKey(EditDateRulesScreen.notAllowedKey), findsOneWidget);
      expect(find.byKey(EditDateRulesScreen.saveKey), findsNothing);
      expect(leaves, 0);
    });

    for (final status in [
      OccurrenceStatus.cancelled,
      OccurrenceStatus.declined,
    ]) {
      testWidgets('a date a co-host ${status.name} sends nothing', (
        tester,
      ) async {
        final remote = serving();
        cache(_detail(own: _own(window: 12)));
        await open(tester, remote: remote);
        await enterText(tester, EditDateRulesScreen.windowKey, '6');

        // The cache now holds the date as someone else left it.
        cache(
          _detail(
            date: _date(status: status),
            own: _own(window: 12),
          ),
        );
        await save(tester);
        await tester.pumpAndSettle();

        expect(remote.occurrencePolicyEdits, isEmpty);
        expect(find.byKey(EditDateRulesScreen.notAllowedKey), findsOneWidget);
      });
    }

    testWidgets('a date removed from the event sends nothing', (tester) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');

      cache(null);
      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, isEmpty);
      expect(find.byKey(EditDateRulesScreen.notAllowedKey), findsOneWidget);
    });

    testWidgets('a cache that can not be read does not stop the save', (
      tester,
    ) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      when(
        () => repository.watchEvent(any()),
      ).thenAnswer((_) => Stream<EventDetail?>.error(StateError('x')));

      // Still on offer: the server decides what the cache couldn't say.
      await save(tester);
      await tester.pumpAndSettle();
      expect(remote.occurrencePolicyEdits, hasLength(1));
    });

    testWidgets('a date still on offer is sent as before', (tester) async {
      final remote = serving();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');

      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, hasLength(1));
      expect(leaves, 1);
    });
  });

  group('a failure', () {
    Future<void> failWith(
      WidgetTester tester,
      EventRemoteException error,
    ) async {
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: serving(answer: (_) => throw error));
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();
    }

    for (final (name, error, title, message)
        in <(String, EventRemoteException, String, String)>[
          (
            'offline',
            const EventRemoteTransientException('offline'),
            _unsettledTitle,
            _offlineCopy,
          ),
          (
            'refused',
            const EventWriteRefusedException('no', statusCode: 403),
            _failedTitle,
            _refusedCopy,
          ),
          (
            'EVENT_POLICY_INVALID',
            const EventWriteConflictException(
              'bad',
              statusCode: 400,
              code: EventWriteConflictException.policyInvalid,
            ),
            _failedTitle,
            _invalidCopy,
          ),
          (
            'a 400 without a code',
            const EventRemotePermanentException('bad', statusCode: 400),
            _failedTitle,
            _invalidCopy,
          ),
          (
            'EVENT_OCCURRENCE_OVERRIDE_NOT_ALLOWED',
            const EventWriteConflictException(
              'bad',
              statusCode: 400,
              code: EventWriteConflictException.overrideNotAllowed,
            ),
            _failedTitle,
            _overScopeCopy,
          ),
          (
            'EVENT_POLICY_UNKNOWN_REFERENCE',
            const EventWriteConflictException(
              'bad',
              statusCode: 400,
              code: EventWriteConflictException.unknownReference,
            ),
            _failedTitle,
            _unknownReferenceCopy,
          ),
          (
            'unexpected',
            const EventRemotePermanentException('odd', statusCode: 418),
            _failedTitle,
            _errorCopy,
          ),
        ]) {
      testWidgets('$name shows its own copy above Save', (tester) async {
        await failWith(tester, error);

        expect(inFailure(title), findsOneWidget);
        expect(inFailure(message), findsOneWidget);
        expect(leaves, 0);
        // The form keeps what was typed.
        expect(
          textField(tester, EditDateRulesScreen.windowKey).controller!.text,
          '6',
        );
      });
    }

    for (final (name, householdId, refreshes) in [
      (
        "refused on a household's event reads the households again (#1559)",
        'h_1',
        1,
      ),
      (
        'refused on an event with no household reads none (#1559)',
        null,
        0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        var refreshed = 0;
        cache(_detail(own: _own(window: 12), householdId: householdId));
        await open(
          tester,
          refreshHouseholds: () async => refreshed++,
          remote: serving(
            answer: (_) =>
                throw const EventWriteRefusedException('no', statusCode: 403),
          ),
        );
        await enterText(tester, EditDateRulesScreen.windowKey, '6');
        await save(tester);
        await tester.pumpAndSettle();

        expect(refreshed, refreshes);
        expect(leaves, 0);
        expect(inFailure(_refusedCopy), findsOneWidget);
      });
    }

    testWidgets('an event or date that is gone leaves without a word', (
      tester,
    ) async {
      await failWith(
        tester,
        const EventRemoteNotFoundException('gone', statusCode: 404),
      );

      expect(leaves, 1);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('an edit takes the banner down', (tester) async {
      await failWith(
        tester,
        const EventWriteRefusedException('no', statusCode: 403),
      );
      expect(find.byKey(EditDateRulesScreen.failureKey), findsOneWidget);

      await enterText(tester, EditDateRulesScreen.windowKey, '7');

      expect(find.byKey(EditDateRulesScreen.failureKey), findsNothing);
    });

    testWidgets('a retry after a lost answer sends the same fields', (
      tester,
    ) async {
      var lost = true;
      final remote = serving(
        answer: (_) => lost
            ? throw const EventRemoteTransientException('offline')
            : _own(window: 6),
      );
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: remote);
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pumpAndSettle();
      expect(inFailure(_unsettledTitle), findsOneWidget);

      lost = false;
      await save(tester);
      await tester.pumpAndSettle();

      expect(remote.occurrencePolicyEdits, hasLength(2));
      expect(
        remote.occurrencePolicyEdits.last.update,
        remote.occurrencePolicyEdits.first.update,
      );
      expect(leaves, 1);
    });
  });

  group('leaving with a save on its way', () {
    testWidgets('the save is still said, and nothing more', (tester) async {
      final answer = Completer<EventOccurrencePolicy?>();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: serving(answer: (_) => answer.future));
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pump();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(EditDateRulesScreen), findsNothing);

      answer.complete(_own(window: 6));
      await tester.pumpAndSettle();

      expect(inSnackBar(_savedCopy), findsOneWidget);
      expect(leaves, 0);
    });

    testWidgets('a failure is said by its title', (tester) async {
      final answer = Completer<EventOccurrencePolicy?>();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: serving(answer: (_) => answer.future));
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();

      answer.completeError(const EventRemoteTransientException('offline'));
      await tester.pumpAndSettle();

      expect(inSnackBar(_unsettledTitle), findsOneWidget);
      expect(leaves, 0);
    });

    // Back while the date is checked, before anything went: whether the
    // check answers during the page's exit or after it has gone, nothing is
    // sent.
    for (final (name, duringExit) in [
      ('during its exit', true),
      ('once it has gone', false),
    ]) {
      testWidgets('left while the date is checked, nothing is sent ($name)', (
        tester,
      ) async {
        final remote = serving();
        cache(_detail(own: _own(window: 12)));
        await open(tester, remote: remote);
        await enterText(tester, EditDateRulesScreen.windowKey, '6');

        final read = Completer<EventDetail?>();
        when(
          () => repository.watchEvent(any()),
        ).thenAnswer((_) => Stream.fromFuture(read.future));
        await save(tester);
        await tester.pump();

        await tester.pageBack();
        if (duringExit) {
          // The pop has started; the page is mounted for its exit.
          await tester.pump();
          expect(find.byType(EditDateRulesScreen), findsOneWidget);
        } else {
          await tester.pumpAndSettle();
          expect(find.byType(EditDateRulesScreen), findsNothing);
        }

        read.complete(_detail(own: _own(window: 12)));
        await tester.pumpAndSettle();

        expect(remote.occurrencePolicyEdits, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
        expect(leaves, 0);
      });
    }

    testWidgets('nothing is said once the session has ended', (tester) async {
      final answer = Completer<EventOccurrencePolicy?>();
      cache(_detail(own: _own(window: 12)));
      await open(tester, remote: serving(answer: (_) => answer.future));
      await enterText(tester, EditDateRulesScreen.windowKey, '6');
      await save(tester);
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      lease.isLive = false;

      answer.complete(_own(window: 6));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(leaves, 0);
    });
  });

  testWidgets('fits at 320dp wide at 2.0 text, and no menu clips', (
    tester,
  ) async {
    useViewSize(tester, const Size(320, 900));
    cache(
      _detail(
        policy: _policy(
          mode: GameAdditionMode.direct,
        ),
        own: _own(mode: GameAdditionMode.requiresVote),
      ),
    );
    await open(
      tester,
      remote: serving(
        answer: (_) => throw const EventWriteRefusedException(
          'no',
          statusCode: 403,
        ),
      ),
      textScaler: const TextScaler.linear(BgeTextScale.maxScaleFactor),
    );
    expect(tester.takeException(), isNull);

    // Each menu's chosen entry lays out whole in the closed field, and each
    // entry of its open menu lies inside the panel: a menu clipped at the
    // screen's edge throws nothing.
    for (final (field, chosen) in [
      (EditDateRulesScreen.gameAdditionKey, 'Attendees vote'),
      (EditDateRulesScreen.thresholdKey, "Event's (A set share)"),
      (EditDateRulesScreen.quorumKey, "Event's (A share of attendees)"),
    ]) {
      await reveal(tester, find.byKey(field));
      final text = tester.renderObject<RenderParagraph>(shows(field, chosen));
      expect(
        text.size.height,
        greaterThanOrEqualTo(text.getMaxIntrinsicHeight(text.size.width)),
        reason: chosen,
      );

      await tester.tap(find.byKey(field));
      await tester.pumpAndSettle();
      final panel = tester.getRect(
        find
            .ancestor(
              of: find.byType(MenuItemButton).first,
              matching: find.byType(Material),
            )
            .first,
      );
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(panel.left, greaterThanOrEqualTo(0), reason: chosen);
      expect(panel.right, lessThanOrEqualTo(screen.width), reason: chosen);
      for (final item in tester.widgetList<MenuItemButton>(
        find.byType(MenuItemButton),
      )) {
        final label = find.descendant(
          of: find.byWidget(item),
          matching: find.byType(Text),
        );
        final box = tester.renderObject<RenderParagraph>(label.first);
        expect(
          box.size.height,
          greaterThanOrEqualTo(box.getMaxIntrinsicHeight(box.size.width)),
        );
        final rect = tester.getRect(label.first);
        expect(panel.contains(rect.topLeft), isTrue, reason: '$chosen item');
        expect(
          panel.contains(rect.bottomRight - const Offset(1, 1)),
          isTrue,
          reason: '$chosen item',
        );
      }
      expect(tester.takeException(), isNull);
      // Closed again.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    // A refusal above Save.
    await enterText(tester, EditDateRulesScreen.windowKey, '6');
    await save(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(EditDateRulesScreen.failureKey), findsOneWidget);

    // Offline, with the reason under Save.
    connectivity.change(ConnectivityState.offline);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(_onlineOnlyCopy), findsOneWidget);
  });

  group('accessibility audit', () {
    Widget Function(ThemeData theme) build({FakeEventRemote? remote}) =>
        (theme) => harness(remote: remote ?? serving(), theme: theme);

    // The harness shows the page from a button, so the page is open only
    // once that is tapped.
    Future<void> show(WidgetTester tester) async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(EditDateRulesScreen), findsOneWidget);
    }

    // The page runs more than a screen tall at 320dp × 2.0, so a state
    // reached by scrolling is audited in a view tall enough for the whole
    // page (`docs/design/ACCESSIBILITY_AUDIT.md` §3).
    Future<void> wholePage(
      WidgetTester tester,
      Future<void> Function(WidgetTester) reach,
    ) async {
      await useWholePage(tester);
      await reach(tester);
      await tester.pumpAndSettle();
      expectWholePage(tester);
    }

    group('a host', () {
      setUp(
        () => cache(
          _detail(
            own: _own(
              mode: GameAdditionMode.requiresVote,
              thresholdType: VoteThresholdType.fixedCount,
              thresholdValue: 3,
              window: 12,
            ),
          ),
        ),
      );

      auditScreen('ready', build: build(), arrange: show);

      auditScreen(
        'ready, whole page',
        build: build(),
        arrange: (tester) => wholePage(tester, show),
      );

      auditScreen(
        'a number out of range, whole page',
        build: build(),
        arrange: (tester) => wholePage(tester, (tester) async {
          await show(tester);
          await enterText(tester, EditDateRulesScreen.thresholdValueKey, '0');
          await save(tester);
          await tester.pumpAndSettle();
        }),
      );

      auditScreen(
        'refused, whole page',
        build: build(
          remote: serving(
            answer: (_) => throw const EventWriteRefusedException(
              'no',
              statusCode: 403,
            ),
          ),
        ),
        arrange: (tester) => wholePage(tester, (tester) async {
          await show(tester);
          await enterText(tester, EditDateRulesScreen.windowKey, '6');
          await save(tester);
          await tester.pumpAndSettle();
          expect(find.byKey(EditDateRulesScreen.failureKey), findsOneWidget);
        }),
      );

      // Save spins while the answer is held, so this never settles.
      auditScreen(
        'saving',
        build: build(
          remote: serving(
            answer: (_) => Completer<EventOccurrencePolicy?>().future,
          ),
        ),
        arrange: (tester) async {
          await show(tester);
          await enterText(tester, EditDateRulesScreen.windowKey, '6');
          await save(tester);
          await tester.pump();
          expect(find.text('Saving\u{2026}'), findsOneWidget);
        },
        settle: false,
      );
    });

    group('a viewer who may not', () {
      setUp(() => cache(_detail(role: EventRole.organizer)));

      auditScreen('not allowed', build: build(), arrange: show);
    });

    group('rules not read', () {
      setUp(() => cache(_detail(read: false)));

      auditScreen('not read', build: build(), arrange: show);
    });

    group('an event not on this device', () {
      setUp(() => cache(null));

      auditScreen('not cached', build: build(), arrange: show);
    });
  });
}
