import 'package:bge_test_support/widgets.dart';
import 'package:events/events.dart';
import 'package:events/l10n/events_localizations.dart';
import 'package:events/src/widgets/nomination_vote_groups.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:ui_tokens/ui_tokens.dart';

import '../support/event_list_items.dart';

EventNominationVote _vote(
  String attendeeId,
  VoteType type, {
  bool eligible = true,
  String? comment,
}) => EventNominationVote(
  id: 'v-$attendeeId',
  attendeeId: attendeeId,
  voteType: type,
  eligible: eligible,
  comment: comment,
);

EventNomination _nomination(List<EventNominationVote> votes) => EventNomination(
  id: 'n-1',
  eventId: 'e-1',
  platformGameId: 'pg-1',
  gameId: 'g-1',
  title: 'Catan',
  platformName: 'Tabletop',
  status: NominationStatus.open,
  nominatedById: 'att-bo',
  suppliedFromId: 'o-1',
  votes: votes,
  createdAt: kItemInstant,
);

/// Who voted on a nomination, grouped by vote, in its quick look (#1283).
void main() {
  group('voteGroupsOf', () {
    List<VoteGroupKind> kinds(List<VoteGroup> groups) => [
      for (final group in groups) group.kind,
    ];
    List<String> voters(VoteGroup group) => [
      for (final vote in group.shown) vote.attendeeId,
    ];

    test("groups For, Interested, Against, Unknown, then Don't count, "
        'leaving empty ones out', () {
      final groups = voteGroupsOf(
        _nomination([
          _vote('a', VoteType.against),
          _vote('b', VoteType.unknown),
          _vote('c', VoteType.forGame, eligible: false),
          _vote('d', VoteType.forGame),
        ]),
      );

      expect(kinds(groups), [
        VoteGroupKind.forGame,
        VoteGroupKind.against,
        VoteGroupKind.unknown,
        VoteGroupKind.notCounting,
      ]);
    });

    test("counting groups hold only votes that count; a vote that doesn't "
        'is in the last group, whatever its vote', () {
      final groups = voteGroupsOf(
        _nomination([
          _vote('a', VoteType.forGame),
          _vote('b', VoteType.forGame, eligible: false),
          _vote('c', VoteType.interested, eligible: false),
        ]),
      );

      expect(voters(groups.first), ['a']);
      expect(groups.last.kind, VoteGroupKind.notCounting);
      expect(voters(groups.last), ['b', 'c']);
    });

    test('a group of four names all four; of five, three and 2 more', () {
      final four = voteGroupsOf(
        _nomination([
          for (final id in ['a', 'b', 'c', 'd']) _vote(id, VoteType.forGame),
        ]),
      ).single;
      expect(voters(four), ['a', 'b', 'c', 'd']);
      expect(four.hidden, 0);

      final five = voteGroupsOf(
        _nomination([
          for (final id in ['a', 'b', 'c', 'd', 'e'])
            _vote(id, VoteType.forGame),
        ]),
      ).single;
      expect(voters(five), ['a', 'b', 'c']);
      expect(five.hidden, 2);
    });

    test('the viewer comes first in their group, the rest in the order '
        'served', () {
      final groups = voteGroupsOf(
        _nomination([
          _vote('a', VoteType.forGame),
          _vote('b', VoteType.forGame),
          _vote('me', VoteType.forGame),
          _vote('c', VoteType.against, eligible: false),
          _vote('me2', VoteType.against),
        ]),
        viewerId: 'me',
      );
      expect(voters(groups.first), ['me', 'a', 'b']);

      final notCounting = voteGroupsOf(
        _nomination([
          _vote('c', VoteType.against, eligible: false),
          _vote('me', VoteType.forGame, eligible: false),
        ]),
        viewerId: 'me',
      ).single;
      expect(voters(notCounting), ['me', 'c']);
    });

    test('View all is offered where a group leaves names out or a vote has '
        'a note, and not otherwise', () {
      bool offered(List<EventNominationVote> votes) {
        final nomination = _nomination(votes);
        return offersViewAll(nomination, voteGroupsOf(nomination));
      }

      expect(
        offered([
          for (final id in ['a', 'b', 'c', 'd']) _vote(id, VoteType.forGame),
        ]),
        isFalse,
      );
      expect(
        offered([
          for (final id in ['a', 'b', 'c', 'd', 'e'])
            _vote(id, VoteType.forGame),
        ]),
        isTrue,
      );
      expect(
        offered([_vote('a', VoteType.forGame, comment: 'A classic')]),
        isTrue,
      );
      expect(offered([_vote('a', VoteType.forGame, comment: '')]), isFalse);
    });
  });

  group('NominationVoteGroups', () {
    const names = {'att-ada': 'Ada', 'att-bo': 'Bo', 'att-cy': 'Cy'};

    Future<void> show(
      WidgetTester tester,
      List<EventNominationVote> votes, {
      bool rosterShown = true,
      Size size = const Size(400, 800),
      double textScale = 1,
    }) async {
      useViewSize(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: BgeTheme.light(),
          locale: const Locale('en', 'US'),
          localizationsDelegates: EventsLocalizations.localizationsDelegates,
          supportedLocales: EventsLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: NominationVoteGroups(
                nomination: _nomination(votes),
                names: names,
                rosterShown: rosterShown,
                viewerId: 'att-me',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Finder groupOf(VoteGroupKind kind) =>
        find.byKey(EventDetailScreen.quickLookVoteGroupKey(kind));
    final viewAll = find.byKey(EventDetailScreen.quickLookVotersKey);

    testWidgets('each group shows its vote, its count and its names', (
      tester,
    ) async {
      await show(tester, [
        _vote('att-ada', VoteType.forGame),
        _vote('att-me', VoteType.forGame),
        _vote('att-bo', VoteType.against),
        _vote('att-nn', VoteType.interested),
        _vote('att-zz', VoteType.against, eligible: false),
      ]);

      for (final text in [
        'For (2)',
        'You and Ada',
        'Interested (1)',
        'This person',
        'Against (1)',
        'Bo',
        "Don't count (1)",
        'This person (Against)',
        "Their voter has left, or this event doesn't count them yet.",
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      // Interested comes between For and Against.
      expect(
        tester.getTopLeft(groupOf(VoteGroupKind.interested)).dy,
        allOf(
          greaterThan(tester.getTopLeft(groupOf(VoteGroupKind.forGame)).dy),
          lessThan(tester.getTopLeft(groupOf(VoteGroupKind.against)).dy),
        ),
      );
      // No note, and every name shown.
      expect(viewAll, findsNothing);
    });

    testWidgets('a name after another one that the roster lacks is "this '
        'person"', (tester) async {
      await show(tester, [
        _vote('att-ada', VoteType.forGame),
        _vote('att-nn', VoteType.forGame),
      ]);

      expect(find.text('Ada and this person'), findsOneWidget);
    });

    testWidgets('each group reads as one item: its vote, how many, and the '
        'names', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, [
        for (final id in ['att-ada', 'att-bo', 'att-cy', 'att-dd', 'att-ee'])
          _vote(id, VoteType.forGame),
        _vote('att-me', VoteType.against, eligible: false),
      ]);

      expect(
        tester.getSemantics(groupOf(VoteGroupKind.forGame)),
        isSemantics(label: 'For, 5 votes: Ada, Bo, Cy and 2 more'),
      );
      expect(
        tester.getSemantics(groupOf(VoteGroupKind.notCounting)),
        isSemantics(
          label:
              "1 vote doesn't count: You (Against)\nTheir voter has left, "
              "or this event doesn't count them yet.",
        ),
      );
      handle.dispose();
    });

    testWidgets("with only votes that don't count, one group: Don't count", (
      tester,
    ) async {
      await show(tester, [
        _vote('att-ada', VoteType.forGame, eligible: false),
        _vote('att-me', VoteType.against, eligible: false),
      ]);

      expect(find.text("Don't count (2)"), findsOneWidget);
      expect(find.text('You (Against) and Ada (For)'), findsOneWidget);
      for (final kind in [
        VoteGroupKind.forGame,
        VoteGroupKind.interested,
        VoteGroupKind.against,
        VoteGroupKind.unknown,
      ]) {
        expect(groupOf(kind), findsNothing, reason: kind.name);
      }
    });

    testWidgets('View all shows for a note, even with one voter, and is '
        'named for the nomination', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, [
        _vote('att-ada', VoteType.forGame, comment: 'A classic'),
      ]);

      expect(viewAll, findsOneWidget);
      expect(find.text('View all'), findsOneWidget);
      expect(
        tester.getSemantics(viewAll),
        isSemantics(label: 'View all votes on Catan', isButton: true),
      );
      // The note is the full list's, not the group's.
      expect(find.text('A classic'), findsNothing);
      handle.dispose();
    });

    testWidgets('View all shows where a group leaves names out', (
      tester,
    ) async {
      await show(tester, [
        for (final id in ['att-ada', 'att-bo', 'att-cy', 'att-dd', 'att-ee'])
          _vote(id, VoteType.interested),
      ]);

      expect(find.text('Ada, Bo, Cy and 2 more'), findsOneWidget);
      expect(viewAll, findsOneWidget);
    });

    testWidgets("where who voted isn't shown, it says so, and some don't "
        'count, and offers no View all', (tester) async {
      await show(tester, rosterShown: false, [
        _vote('att-ada', VoteType.forGame, comment: 'A classic'),
        _vote('att-bo', VoteType.against, eligible: false),
      ]);

      expect(find.text("Who voted isn't shown to you."), findsOneWidget);
      expect(
        find.text(
          "Some votes don't count: their voter has left, or this event "
          "doesn't count them yet.",
        ),
        findsOneWidget,
      );
      expect(find.text('Ada'), findsNothing);
      expect(groupOf(VoteGroupKind.forGame), findsNothing);
      expect(viewAll, findsNothing);
    });

    testWidgets("where who voted isn't shown and every vote counts, it says "
        'so alone', (tester) async {
      await show(tester, rosterShown: false, [
        _vote('att-ada', VoteType.forGame),
      ]);

      expect(find.text("Who voted isn't shown to you."), findsOneWidget);
      expect(find.textContaining("don't count"), findsNothing);
    });

    testWidgets('with no votes, one line says so, and nothing more', (
      tester,
    ) async {
      await show(tester, const []);

      expect(find.text('No votes yet.'), findsOneWidget);
      expect(viewAll, findsNothing);
      expect(find.byType(Text), findsOneWidget);
    });

    testWidgets('at 320dp and 200% text, a group of four names all four, '
        'whole, with nothing clipped', (tester) async {
      await show(
        tester,
        size: const Size(320, 640),
        textScale: BgeTextScale.maxScaleFactor,
        [
          for (final id in ['att-ada', 'att-bo', 'att-cy', 'att-me'])
            _vote(id, VoteType.forGame),
        ],
      );

      expect(tester.takeException(), isNull);
      final names = find.text('You, Ada, Bo and Cy');
      expect(names, findsOneWidget);
      expect(find.textContaining('more'), findsNothing);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: names, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph.size.height,
        paragraph.getMaxIntrinsicHeight(paragraph.size.width),
      );
      expect(tester.getRect(names).right, lessThanOrEqualTo(320));
    });
  });
}
