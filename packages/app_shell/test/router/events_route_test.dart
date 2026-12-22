import 'dart:async';

import 'package:app_shell/app_shell.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:events/events.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _MockAppBootstrapCubit extends MockCubit<AppBootstrapState>
    implements AppBootstrapCubit {}

/// Markers the builders return, so the test can tell each screen from the
/// [NotYetAvailableScreen] fallback.
const _overviewKey = Key('events_route.overview');
Key _groupKey(String segment) => Key('events_route.group_$segment');
Key _detailKey(String eventId) => Key('events_route.detail_$eventId');
Key _availabilityKey(String eventId) =>
    Key('events_route.availability_$eventId');
Key _chatKey(String eventId, String? date) =>
    Key('events_route.chat_${eventId}_$date');
Key _editKey(String eventId) => Key('events_route.edit_$eventId');
Key _dateKey(String eventId, String occurrenceId) =>
    Key('events_route.date_${eventId}_$occurrenceId');
Key _dateRulesKey(String eventId, String occurrenceId) =>
    Key('events_route.date_rules_${eventId}_$occurrenceId');

/// The create form's marker, naming the household its builder was handed,
/// if any.
Key _createKey([String? householdId]) => Key(
  householdId == null
      ? 'events_route.create'
      : 'events_route.create_$householdId',
);

/// The #497 routes: the overview, with a page per group beneath it, #498's
/// event detail beneath that, #499's create form beside the groups, and
/// #507's who answered and #500's edit page beneath the detail.
void main() {
  late _MockAppBootstrapCubit cubit;

  /// The tab and the date each build of the detail was handed (#856, #1042).
  late List<({String? tab, String? date})> detailBuilds;

  setUp(() {
    cubit = _MockAppBootstrapCubit();
    detailBuilds = [];
  });

  Future<GoRouter> pumpRouter(
    WidgetTester tester, {
    bool withBuilders = true,
    bool withDetailBuilder = true,
    bool withAvailabilityBuilder = true,
    bool withChatBuilder = true,
    bool withEditBuilder = true,
    bool withDateBuilder = true,
    bool withDateRulesBuilder = true,
  }) async {
    whenListen(
      cubit,
      const Stream<AppBootstrapState>.empty(),
      initialState: const AppBootstrapReady(),
    );
    final listenable = BootstrapStreamListenable(cubit.stream);
    final router = buildAppRouter(
      bootstrapCubit: cubit,
      refreshListenable: listenable,
      eventOverviewBuilder: withBuilders
          ? (_) => const Scaffold(body: SizedBox(key: _overviewKey))
          : null,
      eventGroupBuilder: withBuilders
          ? (_, segment) => Scaffold(body: SizedBox(key: _groupKey(segment)))
          : null,
      eventCreateBuilder: withBuilders
          ? (_, householdId) =>
                Scaffold(body: SizedBox(key: _createKey(householdId)))
          : null,
      eventDetailBuilder: withBuilders && withDetailBuilder
          ? (_, eventId, tab, date) {
              detailBuilds.add((tab: tab, date: date));
              return Scaffold(body: SizedBox(key: _detailKey(eventId)));
            }
          : null,
      eventAvailabilityBuilder: withBuilders && withAvailabilityBuilder
          ? (_, eventId) =>
                Scaffold(body: SizedBox(key: _availabilityKey(eventId)))
          : null,
      eventChatBuilder: withBuilders && withChatBuilder
          ? (_, eventId, date) =>
                Scaffold(body: SizedBox(key: _chatKey(eventId, date)))
          : null,
      eventEditBuilder: withBuilders && withEditBuilder
          ? (_, eventId) => Scaffold(body: SizedBox(key: _editKey(eventId)))
          : null,
      eventDateBuilder: withBuilders && withDateBuilder
          ? (_, eventId, occurrenceId) => Scaffold(
              body: SizedBox(key: _dateKey(eventId, occurrenceId)),
            )
          : null,
      eventDateRulesBuilder: withBuilders && withDateRulesBuilder
          ? (_, eventId, occurrenceId) => Scaffold(
              body: SizedBox(key: _dateRulesKey(eventId, occurrenceId)),
            )
          : null,
    );
    addTearDown(() {
      router.dispose();
      listenable.dispose();
    });
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: ShellLocalizations.localizationsDelegates,
        supportedLocales: ShellLocalizations.supportedLocales,
      ),
    );
    await tester.pump();
    return router;
  }

  group('buildAppRouter — event routes (#497, #498, #499, #500, #507)', () {
    testWidgets('resolves the overview builder', (tester) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.events);
      await tester.pumpAndSettle();

      // Also proves a ready app is not bounced off it: it is not a
      // bootstrap location.
      expect(find.byKey(_overviewKey), findsOneWidget);
    });

    testWidgets('resolves each group segment to the group builder with that '
        'segment', (tester) async {
      final router = await pumpRouter(tester);

      for (final segment in AppRoutes.eventGroupSegments) {
        router.go(AppRoutes.eventGroupOf(segment));
        await tester.pumpAndSettle();

        expect(find.byKey(_groupKey(segment)), findsOneWidget, reason: segment);
      }
    });

    testWidgets('a go straight to a group builds the overview beneath it', (
      tester,
    ) async {
      // So a cold entry at a group's page has somewhere to go back to, as
      // the household children have (#308).
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventGroupOf('past'));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();

      expect(find.byKey(_overviewKey), findsOneWidget);
    });

    testWidgets('resolves an event id to the detail builder with that id', (
      tester,
    ) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventDetailOf('e-1'));
      await tester.pumpAndSettle();

      expect(find.byKey(_detailKey('e-1')), findsOneWidget);
    });

    testWidgets('the group pages still win over the detail', (tester) async {
      // `upcoming` is a legal event id. The detail is declared after the
      // group pages, so each segment must reach its group and never the
      // detail.
      final router = await pumpRouter(tester);

      for (final segment in AppRoutes.eventGroupSegments) {
        router.go(AppRoutes.eventGroupOf(segment));
        await tester.pumpAndSettle();

        expect(find.byKey(_groupKey(segment)), findsOneWidget, reason: segment);
        expect(find.byKey(_detailKey(segment)), findsNothing, reason: segment);
      }
    });

    testWidgets('a go straight to an event builds the overview beneath it', (
      tester,
    ) async {
      // So a cold entry at an event has somewhere to go back to, as the
      // group pages have.
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventDetailOf('e-1'));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();

      expect(find.byKey(_overviewKey), findsOneWidget);
      expect(find.byKey(_detailKey('e-1')), findsNothing);
    });

    testWidgets('an id with a slash is encoded', (tester) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventDetailOf('a/b'));
      await tester.pumpAndSettle();

      expect(find.byKey(_detailKey('a/b')), findsOneWidget);
    });

    testWidgets('eventDetailOf puts the date beside the tab, encoded, and '
        'the builder gets both', (tester) async {
      final router = await pumpRouter(tester);

      // Unencoded, `&` and `#` would end the value early, and `+` would read
      // back as a space.
      const date = 'a b&c=d#e+f';
      router.go(AppRoutes.eventDetailOf('e-1', tab: 'pool', date: date));
      await tester.pumpAndSettle();

      expect(find.byKey(_detailKey('e-1')), findsOneWidget);
      expect(detailBuilds.last, (tab: 'pool', date: date));
      // Either one alone, and neither.
      expect(
        AppRoutes.eventDetailOf('e-1', date: 'occ-2'),
        '/events/e-1?${AppRoutes.eventDateParam}=occ-2',
      );
      expect(
        AppRoutes.eventDetailOf('e-1', tab: 'pool'),
        '/events/e-1?${AppRoutes.eventTabParam}=pool',
      );
      expect(AppRoutes.eventDetailOf('e-1'), '/events/e-1');
    });

    test('eventOfferGamesOf names the date', () {
      // So a restored history entry of the page still has it (#1064).
      expect(
        AppRoutes.eventOfferGamesOf('e-0', date: 'o-2'),
        '${AppRoutes.eventDetailOf('e-0')}/games/offer?'
        '${AppRoutes.eventDateParam}=o-2',
      );
      // Encoded as eventDetailOf's is.
      const date = 'a b&c=d#e+f';
      expect(
        Uri.parse(
          AppRoutes.eventOfferGamesOf('e-0', date: date),
        ).queryParameters,
        {AppRoutes.eventDateParam: date},
      );
      // Without one it is unchanged.
      expect(
        AppRoutes.eventOfferGamesOf('e-0'),
        '${AppRoutes.eventDetailOf('e-0')}/games/offer',
      );
    });

    /// Restores the Offer games page's own history entry, with [date] in
    /// its location, as a push over the servers page (#1064).
    ///
    /// Restored, the entry has no `extra`, so the route builds the page that
    /// leaves for the event. A restored entry built in the app always has
    /// the event beneath it, so that page pops. Here the base, the servers
    /// page, is outside the navigation shell the push goes into, which then
    /// holds the pushed page alone: nothing is beneath it to pop, and it
    /// leaves with a `go`.
    Future<void> restoreOfferOverServers(
      WidgetTester tester,
      GoRouter router, {
      String? date,
    }) async {
      router.go(AppRoutes.servers);
      await tester.pumpAndSettle();
      detailBuilds.clear();

      router.restore(
        router.configuration
            .findMatch(Uri.parse(AppRoutes.servers))
            .push(
              ImperativeRouteMatch(
                pageKey: const ValueKey<String>('restored-offer'),
                completer: Completer<Object?>(),
                matches: router.configuration.findMatch(
                  Uri.parse(AppRoutes.eventOfferGamesOf('e-0', date: date)),
                ),
              ),
            ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a restored Offer games entry with nothing beneath it goes '
        'to the event on its Pool and the date it names', (tester) async {
      final router = await pumpRouter(tester);

      await restoreOfferOverServers(tester, router, date: 'o-2');

      expect(
        router.state.uri.toString(),
        AppRoutes.eventDetailOf('e-0', tab: 'pool', date: 'o-2'),
      );
      expect(detailBuilds.last, (tab: 'pool', date: 'o-2'));
    });

    testWidgets('a restored Offer games entry that names no date goes to the '
        'event on its Pool with none', (tester) async {
      final router = await pumpRouter(tester);

      await restoreOfferOverServers(tester, router);

      expect(
        router.state.uri.toString(),
        AppRoutes.eventDetailOf('e-0', tab: 'pool'),
      );
      expect(detailBuilds.last, (tab: 'pool', date: null));
    });

    testWidgets('/events/create is the form, not an event called create', (
      tester,
    ) async {
      // `create` is a legal event id. The form is declared before the
      // detail, so the path must reach the form and never the detail.
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventCreate);
      await tester.pumpAndSettle();

      expect(find.byKey(_createKey()), findsOneWidget);
      expect(find.byKey(_detailKey('create')), findsNothing);
    });

    testWidgets('/events/create?household=h1 prefills the household', (
      tester,
    ) async {
      final router = await pumpRouter(tester);

      router.go('/events/create?household=h1');
      await tester.pumpAndSettle();

      expect(find.byKey(_createKey('h1')), findsOneWidget);
    });

    testWidgets('an empty household is none', (tester) async {
      final router = await pumpRouter(tester);

      router.go('/events/create?household=');
      await tester.pumpAndSettle();

      expect(find.byKey(_createKey()), findsOneWidget);
    });

    testWidgets('eventCreateOf encodes the household id', (tester) async {
      final router = await pumpRouter(tester);

      // Unencoded, `&` and `#` would end the value early, and `+` would read
      // back as a space.
      const id = 'a b&c=d#e+f';
      router.go(AppRoutes.eventCreateOf(householdId: id));
      await tester.pumpAndSettle();

      expect(find.byKey(_createKey(id)), findsOneWidget);
      // Without one it is the form's own location.
      expect(AppRoutes.eventCreateOf(), AppRoutes.eventCreate);
    });

    testWidgets('a go straight to the form builds the overview beneath it', (
      tester,
    ) async {
      // So back from the form, or from the event that replaces it, is the
      // overview.
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventCreate);
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();

      expect(find.byKey(_overviewKey), findsOneWidget);
      expect(find.byKey(_createKey()), findsNothing);
    });

    testWidgets('falls back to NotYetAvailable without builders', (
      tester,
    ) async {
      final router = await pumpRouter(tester, withBuilders: false);

      for (final location in [
        AppRoutes.events,
        AppRoutes.eventGroupOf('upcoming'),
        AppRoutes.eventCreate,
      ]) {
        router.go(location);
        await tester.pumpAndSettle();

        expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      }
    });

    testWidgets('falls back to NotYetAvailable without a detail builder', (
      tester,
    ) async {
      // The other builders are supplied, so only the detail is missing.
      final router = await pumpRouter(tester, withDetailBuilder: false);

      router.go(AppRoutes.eventDetailOf('e-1'));
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      expect(find.byKey(_detailKey('e-1')), findsNothing);
    });

    testWidgets('/events/e1/availability resolves to the availability '
        'builder, and /events/e1 still to the detail', (tester) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventAvailabilityOf('e1'));
      await tester.pumpAndSettle();

      expect(AppRoutes.eventAvailabilityOf('e1'), '/events/e1/availability');
      expect(find.byKey(_availabilityKey('e1')), findsOneWidget);

      // A go straight here builds the event beneath, which back returns to:
      // the page is the detail's child, as the household's are (#308).
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(_detailKey('e1')), findsOneWidget);
      expect(find.byKey(_availabilityKey('e1')), findsNothing);

      router.go(AppRoutes.eventDetailOf('e1'));
      await tester.pumpAndSettle();
      expect(find.byKey(_detailKey('e1')), findsOneWidget);
      expect(find.byKey(_availabilityKey('e1')), findsNothing);

      // An id with a slash stays one id.
      router.go(AppRoutes.eventAvailabilityOf('a/b'));
      await tester.pumpAndSettle();
      expect(find.byKey(_availabilityKey('a/b')), findsOneWidget);
    });

    testWidgets('falls back to NotYetAvailable without an availability '
        'builder', (tester) async {
      final router = await pumpRouter(tester, withAvailabilityBuilder: false);

      router.go(AppRoutes.eventAvailabilityOf('e1'));
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      expect(find.byKey(_availabilityKey('e1')), findsNothing);
    });

    testWidgets('/events/e1/chat builds the chat over the detail, on the date '
        'it names (#1128)', (tester) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventChatOf('e1'));
      await tester.pumpAndSettle();
      expect(AppRoutes.eventChatOf('e1'), '/events/e1/chat');
      expect(find.byKey(_chatKey('e1', null)), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(_detailKey('e1')), findsOneWidget);
      expect(find.byKey(_chatKey('e1', null)), findsNothing);

      router.go(AppRoutes.eventChatOf('e1', date: 'o1'));
      await tester.pumpAndSettle();
      expect(
        AppRoutes.eventChatOf('e1', date: 'o1'),
        '/events/e1/chat?date=o1',
      );
      expect(find.byKey(_chatKey('e1', 'o1')), findsOneWidget);

      // Encoded, so neither id can be read as more of the location.
      router.go(AppRoutes.eventChatOf('a/b', date: 'c&d'));
      await tester.pumpAndSettle();
      expect(find.byKey(_chatKey('a/b', 'c&d')), findsOneWidget);
    });

    testWidgets('the chat falls back without a builder', (tester) async {
      final router = await pumpRouter(tester, withChatBuilder: false);

      router.go(AppRoutes.eventChatOf('e1'));
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
    });

    testWidgets('/events/e1/edit builds the edit page', (tester) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventEditOf('e1'));
      await tester.pumpAndSettle();

      expect(AppRoutes.eventEditOf('e1'), '/events/e1/edit');
      expect(find.byKey(_editKey('e1')), findsOneWidget);

      // A go straight here builds the event beneath, which a save's pop
      // and back return to, as the household's edit form has its household
      // beneath it (#308).
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(_detailKey('e1')), findsOneWidget);
      expect(find.byKey(_editKey('e1')), findsNothing);

      // An id with a slash stays one id.
      router.go(AppRoutes.eventEditOf('a/b'));
      await tester.pumpAndSettle();
      expect(find.byKey(_editKey('a/b')), findsOneWidget);
    });

    testWidgets('falls back without a builder', (tester) async {
      final router = await pumpRouter(tester, withEditBuilder: false);

      router.go(AppRoutes.eventEditOf('e1'));
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      expect(find.byKey(_editKey('e1')), findsNothing);
    });

    testWidgets("a link straight to a date's page works, and so does one to "
        'its rules page', (tester) async {
      // The rules page needs no date builder: neither is the other's parent.
      for (final withDateBuilder in [true, false]) {
        final router = await pumpRouter(
          tester,
          withDateBuilder: withDateBuilder,
        );

        expect(AppRoutes.eventDateOf('e1', 'o1'), '/events/e1/dates/o1');
        router.go(AppRoutes.eventDateOf('e1', 'o1'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(_dateKey('e1', 'o1')),
          withDateBuilder ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(NotYetAvailableScreen),
          withDateBuilder ? findsNothing : findsOneWidget,
        );
        router.pop();
        await tester.pumpAndSettle();
        expect(find.byKey(_detailKey('e1')), findsOneWidget);

        router.go(AppRoutes.eventDateRulesOf('e1', 'o1'));
        await tester.pumpAndSettle();
        expect(find.byKey(_dateRulesKey('e1', 'o1')), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.byKey(_detailKey('e1')), findsOneWidget);
        expect(find.byKey(_dateKey('e1', 'o1')), findsNothing);
      }

      // An id with a slash stays one id.
      final router = await pumpRouter(tester);
      router.go(AppRoutes.eventDateOf('a/b', 'c/d'));
      await tester.pumpAndSettle();
      expect(find.byKey(_dateKey('a/b', 'c/d')), findsOneWidget);
    });

    testWidgets('/events/e1/dates/o1/rules builds the date rules page', (
      tester,
    ) async {
      final router = await pumpRouter(tester);

      router.go(AppRoutes.eventDateRulesOf('e1', 'o1'));
      await tester.pumpAndSettle();

      expect(
        AppRoutes.eventDateRulesOf('e1', 'o1'),
        '/events/e1/dates/o1/rules',
      );
      expect(find.byKey(_dateRulesKey('e1', 'o1')), findsOneWidget);

      // A go straight here builds the event beneath, which a save's pop and
      // back return to.
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(_detailKey('e1')), findsOneWidget);
      expect(find.byKey(_dateRulesKey('e1', 'o1')), findsNothing);

      // An id with a slash stays one id.
      router.go(AppRoutes.eventDateRulesOf('a/b', 'c/d'));
      await tester.pumpAndSettle();
      expect(find.byKey(_dateRulesKey('a/b', 'c/d')), findsOneWidget);
    });

    testWidgets('the date rules page falls back without a builder', (
      tester,
    ) async {
      final router = await pumpRouter(tester, withDateRulesBuilder: false);

      router.go(AppRoutes.eventDateRulesOf('e1', 'o1'));
      await tester.pumpAndSettle();

      expect(find.byType(NotYetAvailableScreen), findsOneWidget);
      expect(find.byKey(_dateRulesKey('e1', 'o1')), findsNothing);
    });

    test('the segments are the EventGroup names', () {
      // The shell maps a segment back to its group by name, so the two
      // lists must not drift apart.
      expect(
        AppRoutes.eventGroupSegments,
        EventGroup.values.map((g) => g.name).toList(),
      );
      expect(AppRoutes.eventGroupOf('planning'), '/events/planning');
    });
  });
}
