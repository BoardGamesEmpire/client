import 'dart:async';

import 'package:bge_test_support/analytics.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invites/invites.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_party_invite_remote.dart';

PartyInvite _received(
  String id, {
  HouseholdInviteStatus status = HouseholdInviteStatus.pending,
}) => householdInvite(id, status: status);

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late FakePartyInviteRemote remote;
  late List<InviteAcceptance> accepted;
  late RecordedAnalytics analytics;

  setUp(() {
    remote = FakePartyInviteRemote();
    accepted = [];
    analytics = RecordedAnalytics();
  });

  InviteInboxBloc build({int pageSize = 25}) => InviteInboxBloc(
    remote: remote,
    onAccepted: (acceptance) async => accepted.add(acceptance),
    pageSize: pageSize,
    analytics: analytics.recorder,
  );

  InviteInboxReady ready(InviteInboxBloc bloc) =>
      bloc.state as InviteInboxReady;

  void listing(List<PartyInvite> rows) => remote.listing(rows);

  blocTest<InviteInboxBloc, InviteInboxState>(
    'loads the invites sent to you, each naming what it is to',
    setUp: () => listing([_received('i_1'), eventInvite('i_2')]),
    build: build,
    act: (bloc) => bloc.add(const InviteInboxLoadRequested()),
    expect: () => [
      const InviteInboxLoading(),
      InviteInboxReady(
        invites: [_received('i_1'), eventInvite('i_2')],
        hasMore: false,
        loadingMore: false,
      ),
    ],
    verify: (_) {
      expect(remote.calls, ['fetchInbox(1, 25)']);
    },
  );

  blocTest<InviteInboxBloc, InviteInboxState>(
    'a failed read can be tried again',
    setUp: () => remote.onFetchInbox = (_, _) async => throw offline(),
    build: build,
    act: (bloc) async {
      bloc.add(const InviteInboxLoadRequested());
      await _settle();
      listing(const []);
      bloc.add(const InviteInboxLoadRequested());
    },
    expect: () => [
      const InviteInboxLoading(),
      const InviteInboxFailed(),
      const InviteInboxLoading(),
      const InviteInboxReady(invites: [], hasMore: false, loadingMore: false),
    ],
  );

  test('a reload reads as many rows as More had shown (#835)', () async {
    final rows = [for (var i = 0; i < 30; i++) _received('i_$i')];
    remote.onFetchInbox = (page, limit) async => pageOf(
      rows.skip((page - 1) * limit).take(limit).toList(),
      page: page,
      limit: limit,
      hasMore: page * limit < rows.length,
    );
    final bloc = build()..add(const InviteInboxLoadRequested());
    addTearDown(bloc.close);
    await _settle();
    bloc.add(const InviteInboxMoreRequested());
    await _settle();
    expect(ready(bloc).invites, rows);

    bloc.add(const InviteInboxLoadRequested());
    await _settle();

    expect(remote.calls.last, 'fetchInbox(1, 50)');
    expect(ready(bloc).invites, rows);
  });

  group('the read as the inbox is uncovered (#1229):', () {
    const uncovered = InviteInboxLoadRequested(keepsRows: true);
    final rows = [_received('i_1'), eventInvite('i_2')];

    /// An inbox showing [rows], with more to load, and the banner of an
    /// accept of `i_0`.
    Future<InviteInboxBloc> shown() async {
      remote
        ..onFetchInbox = ((_, limit) async => pageOf(
          [_received('i_0'), ...rows],
          limit: limit,
          hasMore: true,
        ))
        ..onAccept = (id) async => acceptanceOf(_received(id));
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();
      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_0'));
      await _settle();
      expect(ready(bloc).invites, rows);
      return bloc;
    }

    /// Scripts the next inbox read to answer when the test says, and every
    /// later one with [then].
    Completer<PaginatedResult<PartyInvite>> holdNextRead([
      Future<PaginatedResult<PartyInvite>> Function()? then,
    ]) {
      final held = Completer<PaginatedResult<PartyInvite>>();
      var reads = 0;
      remote.onFetchInbox = (_, _) => ++reads == 1 ? held.future : then!();
      return held;
    }

    for (final (name, failure) in [
      ('gets no answer', offline()),
      (
        'is throttled',
        const InviteTransientException('throttled', statusCode: 429),
      ),
      (
        'finds the server down',
        const InviteTransientException('down', statusCode: 500),
      ),
    ]) {
      test('keeps the rows, the banner and Load more when it $name', () async {
        final bloc = await shown();
        final before = ready(bloc);
        remote.onFetchInbox = (_, _) async => throw failure;

        bloc.add(uncovered);
        await _settle();

        expect(bloc.state, before);
        expect(before.outcome, isNotNull);
        expect(before.hasMore, isTrue);
      });
    }

    for (final (name, failure) in [
      ('a refusal', refused(403)),
      (
        "an answer it can't read",
        const InvitePermanentException('unreadable', statusCode: 200),
      ),
    ]) {
      test('still clears the list on $name', () async {
        final bloc = await shown();
        remote.onFetchInbox = (_, _) async => throw failure;

        bloc.add(uncovered);
        await _settle();

        expect(bloc.state, const InviteInboxFailed());
      });
    }

    test('any other read that gets no answer still clears the list', () async {
      final bloc = await shown();
      remote.onFetchInbox = (_, _) async => throw offline();

      bloc.add(const InviteInboxLoadRequested());
      await _settle();

      expect(bloc.state, const InviteInboxFailed());
    });

    test('with no rows to keep it fails as any read does', () async {
      remote.onFetchInbox = (_, _) async => throw offline();
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(uncovered);
      await _settle();

      expect(bloc.state, const InviteInboxFailed());
    });

    test('a More asked for meanwhile is sent once it has failed', () async {
      final bloc = await shown();
      final read = holdNextRead(
        () async => pageOf([_received('i_3')], page: 2),
      );
      bloc.add(uncovered);
      await _settle();
      bloc.add(const InviteInboxMoreRequested());
      await _settle();
      expect(ready(bloc).loadingMore, isTrue);

      read.completeError(offline());
      await _settle();

      expect(ready(bloc).loadingMore, isFalse);
      expect(ready(bloc).invites, [...rows, _received('i_3')]);
    });

    test(
      'a More out as it began leaves Load more to be pressed again',
      () async {
        final bloc = await shown();
        final more = holdNextRead(() async => throw offline());
        bloc.add(const InviteInboxMoreRequested());
        await _settle();
        expect(ready(bloc).loadingMore, isTrue);

        bloc.add(uncovered);
        await _settle();
        more.complete(pageOf([_received('i_3')], page: 2));
        await _settle();

        expect(ready(bloc).loadingMore, isFalse);
        expect(ready(bloc).hasMore, isTrue);
        expect(ready(bloc).invites, rows);
      },
    );

    test('overtaking another read, it keeps the rows for both', () async {
      final bloc = await shown();
      final first = holdNextRead(() async => throw offline());
      bloc.add(const InviteInboxLoadRequested());
      await _settle();

      bloc.add(uncovered);
      await _settle();
      first.completeError(offline());
      await _settle();

      expect(ready(bloc).invites, rows);
    });

    test('overtaken by another read, that one decides', () async {
      final bloc = await shown();
      final first = holdNextRead(() async => throw offline());
      bloc.add(uncovered);
      await _settle();

      bloc.add(const InviteInboxLoadRequested());
      await _settle();
      first.completeError(offline());
      await _settle();

      expect(bloc.state, const InviteInboxFailed());
    });
  });

  group('analytics (#976):', () {
    /// Gives [answer] to [invite], once the inbox lists it.
    Future<InviteInboxBloc> answered(
      PartyInvite invite, {
      InviteAnswer answer = InviteAnswer.accept,
    }) async {
      listing([invite]);
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();
      bloc.add(InviteInboxAnswerRequested(answer, invite.id));
      await _settle();
      return bloc;
    }

    PartyInvite withRole(HouseholdRole? role) => partyInvite(
      'i_1',
      context: HouseholdInviteContext(householdId: 'hh_9', role: role),
    );

    test('accepting a household invite is recorded with its role', () async {
      remote.onAccept = (id) async => acceptanceOf(_received(id));
      await answered(_received('i_1'));

      expect(analytics.recorded, [
        {'name': 'household.invite_accepted', 'role': 'householdMember'},
      ]);
    });

    test('the role is the one the answer names, or else the inbox', () async {
      remote.onAccept = (_) async =>
          acceptanceOf(withRole(HouseholdRole.householdAdmin));
      await answered(_received('i_1'));
      remote.onAccept = (_) async => acceptanceOf(withRole(null));
      await answered(_received('i_1'));

      expect(analytics.recorded.map((event) => event['role']), [
        'householdAdmin',
        'householdMember',
      ]);
    });

    test('a role the server left out is recorded as unknown', () async {
      remote.onAccept = (_) async => acceptanceOf(withRole(null));
      await answered(withRole(null));

      expect(analytics.recorded, [
        {'name': 'household.invite_accepted', 'role': 'unknown'},
      ]);
    });

    test('an event invite is not recorded', () async {
      remote.onAccept = (id) async => acceptanceOf(eventInvite(id));
      final bloc = await answered(eventInvite('i_1'));

      expect(ready(bloc).outcome!.result, InviteAnswerResult.done);
      expect(analytics.recorded, isEmpty);
    });

    test('an invite already accepted is not recorded', () async {
      remote.onAccept = (_) async => throw refused(
        409,
        code: 'INVITE_NOT_OUTSTANDING',
        state: 'Accepted',
      );
      await answered(_received('i_1'));

      expect(accepted, hasLength(1));
      expect(analytics.recorded, isEmpty);
    });

    test('an accept with no answer is not recorded', () async {
      remote.onAccept = (_) async => throw offline();
      await answered(_received('i_1'));

      expect(analytics.recorded, isEmpty);
    });

    test('a decline is not recorded', () async {
      remote.onDecline = (id) async => _received(id);
      final bloc = await answered(
        _received('i_1'),
        answer: InviteAnswer.decline,
      );

      expect(ready(bloc).outcome!.result, InviteAnswerResult.done);
      expect(analytics.recorded, isEmpty);
    });

    test('an accept that lands after the inbox is left is recorded', () async {
      final accept = Completer<InviteAcceptance>();
      remote.onAccept = (_) => accept.future;
      final bloc = await answered(_received('i_1'));
      final closed = bloc.close();
      await _settle();
      expect(analytics.recorded, isEmpty);

      accept.complete(acceptanceOf(_received('i_1')));
      await closed;
      await _settle();

      expect(analytics.recorded, hasLength(1));
    });
  });

  group('accept', () {
    test('joins, removes the row, and reports the household joined', () async {
      listing([_received('i_1'), _received('i_2')]);
      remote.onAccept = (id) async => acceptanceOf(_received(id));
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(remote.calls.last, 'accept(i_1)');
      expect(ready(bloc).invites, [_received('i_2')]);
      final joined = acceptanceOf(_received('i_1'));
      expect(accepted, [joined]);
      expect(
        ready(bloc).outcome,
        InviteAnswerOutcome(
          action: InviteAnswer.accept,
          result: InviteAnswerResult.done,
          context: _received('i_1').context,
          accepted: joined,
        ),
      );
    });

    test('accepting an event invite removes the row and reports '
        'JoinedEvent', () async {
      listing([eventInvite('i_1'), _received('i_2')]);
      remote.onAccept = (id) async => acceptanceOf(eventInvite(id));
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(ready(bloc).invites, [_received('i_2')]);
      final outcome = ready(bloc).outcome!;
      expect(outcome.result, InviteAnswerResult.done);
      expect(outcome.context, eventInvite('i_1').context);
      expect(
        outcome.accepted,
        isA<JoinedEvent>().having((j) => j.eventId, 'eventId', 'e1'),
      );
      expect(accepted, hasLength(1));
      expect(accepted.single, outcome.accepted);
    });

    test('a double tap accepts once', () async {
      final answer = Completer<InviteAcceptance>();
      listing([_received('i_1')]);
      remote.onAccept = (_) => answer.future;
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      const accept = InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1');
      bloc
        ..add(accept)
        ..add(accept);
      await _settle();

      expect(ready(bloc).busy, {'i_1'});
      expect(remote.calls.where((c) => c.startsWith('accept')), hasLength(1));
      answer.complete(acceptanceOf(_received('i_1')));
      await _settle();
      expect(accepted, [acceptanceOf(_received('i_1'))]);
    });

    test('a 409 says why and reads the inbox again', () async {
      listing([_received('i_1')]);
      remote.onAccept = (_) async => throw refused(409);
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(ready(bloc).outcome?.result, InviteAnswerResult.refused);
      expect(ready(bloc).outcome?.error, isA<InviteRefusedException>());
      expect(
        remote.calls.where((c) => c.startsWith('fetchInbox')),
        hasLength(2),
      );
      expect(accepted, hasLength(1), reason: 'it may have gone through (#560)');
    });

    test('a 410 is refused and reads the inbox again', () async {
      listing([_received('i_1')]);
      remote.onAccept = (_) async => throw refused(410);
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(ready(bloc).outcome?.result, InviteAnswerResult.refused);
      expect(
        remote.calls.where((c) => c.startsWith('fetchInbox')),
        hasLength(2),
      );
    });

    test('a 404 on accepting an event invite removes nothing, reports '
        'refused, and reads the inbox again', () async {
      // The event was deleted after the inbox was read. The server no
      // longer lists the invite, so the read again is what takes the row.
      final reread = Completer<PaginatedResult<PartyInvite>>();
      var reads = 0;
      remote
        ..onFetchInbox = ((_, limit) => ++reads == 1
            ? Future.value(
                pageOf([eventInvite('i_1'), _received('i_2')], limit: limit),
              )
            : reread.future)
        ..onAccept = (_) async => throw refused(404);
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(ready(bloc).invites, [eventInvite('i_1'), _received('i_2')]);
      final outcome = ready(bloc).outcome!;
      expect(outcome.result, InviteAnswerResult.refused);
      expect(outcome.context, eventInvite('i_1').context);
      expect(outcome.accepted, isNull);
      expect(
        outcome.error,
        isA<InviteRefusedException>().having(
          (e) => e.statusCode,
          'statusCode',
          404,
        ),
      );
      expect(remote.calls.where((c) => c.startsWith('fetchInbox')), [
        'fetchInbox(1, 25)',
        'fetchInbox(1, 25)',
      ]);
      expect(accepted, isEmpty);

      reread.complete(pageOf([_received('i_2')]));
      await _settle();

      expect(ready(bloc).invites, [_received('i_2')]);
      expect(
        ready(bloc).outcome?.result,
        InviteAnswerResult.refused,
        reason: 'the banner outlives the read that takes the row',
      );
    });

    test('a failure keeps the row', () async {
      listing([_received('i_1')]);
      remote.onAccept = (_) async => throw offline();
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(ready(bloc).invites, [_received('i_1')]);
      expect(ready(bloc).outcome?.result, InviteAnswerResult.failed);
    });

    test('an accept refused as already accepted reads as joined, for a '
        'household and for an event (#560)', () async {
      for (final (invite, joined) in [
        (_received('i_1'), isA<JoinedHousehold>()),
        (eventInvite('i_1'), isA<JoinedEvent>()),
      ]) {
        remote = FakePartyInviteRemote();
        accepted = [];
        listing([invite, _received('i_2')]);
        remote.onAccept = (_) async => throw refused(
          409,
          code: 'INVITE_NOT_OUTSTANDING',
          state: 'Accepted',
        );
        final bloc = build()..add(const InviteInboxLoadRequested());
        addTearDown(bloc.close);
        await _settle();
        // Accepted on the server since the inbox was read.
        listing([_received('i_2')]);

        bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
        await _settle();

        final outcome = ready(bloc).outcome!;
        expect(outcome.result, InviteAnswerResult.done);
        expect(outcome.error, isNull);
        expect(outcome.accepted, joined);
        expect(outcome.accepted, acceptanceOf(invite));
        expect(ready(bloc).invites.map((i) => i.id), ['i_2']);
        expect(
          remote.calls.where((c) => c.startsWith('fetchInbox')),
          hasLength(2),
        );
        expect(accepted, [acceptanceOf(invite)]);
      }
    });

    test('an accept refused as already accepted reads the inbox again, so a '
        'More since the server took it skips no row (#560)', () async {
      // The server holds a, b, c, d. The first accept of a goes through but
      // its answer is lost, so a stays shown while the server drops it, and
      // the More then reads b, c, d's page 2: d alone, skipping c.
      var reads = 0;
      var accepts = 0;
      remote
        ..onFetchInbox = ((page, limit) async => switch (++reads) {
          1 => pageOf(
            [_received('i_a'), _received('i_b')],
            limit: limit,
            hasMore: true,
          ),
          2 => pageOf([_received('i_d')], page: 2, limit: limit),
          _ => pageOf(
            [_received('i_b'), _received('i_c')],
            limit: limit,
            hasMore: true,
          ),
        })
        ..onAccept = (_) async => throw ++accepts == 1
            ? offline()
            : refused(409, code: 'INVITE_NOT_OUTSTANDING', state: 'Accepted');
      final bloc = build(pageSize: 2)..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();
      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_a'));
      await _settle();
      bloc.add(const InviteInboxMoreRequested());
      await _settle();
      expect(ready(bloc).invites.map((i) => i.id), ['i_a', 'i_b', 'i_d']);

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_a'));
      await _settle();

      expect(ready(bloc).outcome?.result, InviteAnswerResult.done);
      expect(remote.calls.last, 'fetchInbox(1, 2)');
      expect(ready(bloc).invites.map((i) => i.id), ['i_b', 'i_c']);
      expect(ready(bloc).hasMore, isTrue);
    });

    test('an accept that got no answer runs the pass once and still reads '
        'as failed (#560)', () async {
      listing([_received('i_1')]);
      remote.onAccept = (_) async => throw offline();
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      final outcome = ready(bloc).outcome!;
      expect(outcome.result, InviteAnswerResult.failed);
      expect(outcome.accepted, isNull);
      expect(ready(bloc).invites, [_received('i_1')]);
      expect(accepted, [acceptanceOf(_received('i_1'))]);
    });

    test('any other accept 409 runs the pass, keeps its refusal and '
        'reloads (#560)', () async {
      for (final failure in [
        refused(409),
        refused(409, code: 'INVITE_NOT_OUTSTANDING', state: 'Revoked'),
        refused(409, code: 'INVITE_NOT_OUTSTANDING', state: 'Expired'),
      ]) {
        remote = FakePartyInviteRemote();
        accepted = [];
        listing([eventInvite('i_1')]);
        remote.onAccept = (_) async => throw failure;
        final bloc = build()..add(const InviteInboxLoadRequested());
        addTearDown(bloc.close);
        await _settle();

        bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
        await _settle();

        final outcome = ready(bloc).outcome!;
        expect(outcome.result, InviteAnswerResult.refused);
        expect(outcome.error, same(failure));
        expect(outcome.accepted, isNull);
        expect(accepted, hasLength(1), reason: '${failure.state}');
        expect(
          remote.calls.where((c) => c.startsWith('fetchInbox')),
          hasLength(2),
          reason: '${failure.state}',
        );
      }
    });

    test('an accept answered 2xx with a body it cannot read runs the pass '
        'once and still reads as failed (#560)', () async {
      listing([_received('i_1')]);
      remote.onAccept = (_) async => throw const InvitePermanentException(
        'unreadable',
        statusCode: 200,
      );
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      final outcome = ready(bloc).outcome!;
      expect(outcome.result, InviteAnswerResult.failed);
      expect(outcome.accepted, isNull);
      expect(ready(bloc).invites, [_received('i_1')]);
      expect(accepted, [acceptanceOf(_received('i_1'))]);
    });

    test('an accept that failed permanently with a non-2xx status, or none, '
        'runs no pass', () async {
      for (final failure in [
        const InvitePermanentException('p', statusCode: 422),
        const InvitePermanentException('p', statusCode: 400),
        const InvitePermanentException('p'),
      ]) {
        remote = FakePartyInviteRemote();
        accepted = [];
        listing([_received('i_1')]);
        remote.onAccept = (_) async => throw failure;
        final bloc = build()..add(const InviteInboxLoadRequested());
        addTearDown(bloc.close);
        await _settle();

        bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
        await _settle();

        expect(ready(bloc).outcome?.result, InviteAnswerResult.failed);
        expect(accepted, isEmpty, reason: '${failure.statusCode}');
      }
    });

    test('an accept refused 401, 402, 403 or 404 runs no pass', () async {
      for (final failure in [
        refused(401),
        refused(402),
        refused(403),
        refused(404),
        const InviteTransientException('expired session', statusCode: 401),
      ]) {
        remote = FakePartyInviteRemote();
        accepted = [];
        listing([_received('i_1')]);
        remote.onAccept = (_) async => throw failure;
        final bloc = build()..add(const InviteInboxLoadRequested());
        addTearDown(bloc.close);
        await _settle();

        bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
        await _settle();

        expect(accepted, isEmpty, reason: '$failure');
      }
    });

    test('an accept the server never processed runs no pass (#560)', () async {
      // Throttled, or stopped by something in front of the API. The pass reads
      // every page again, which a server that throttles has just refused.
      for (final status in [403, 404, 407, 408, 429]) {
        remote = FakePartyInviteRemote();
        accepted = [];
        listing([_received('i_1')]);
        remote.onAccept = (_) async =>
            throw InviteTransientException('not processed', statusCode: status);
        final bloc = build()..add(const InviteInboxLoadRequested());
        addTearDown(bloc.close);
        await _settle();

        bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
        await _settle();

        expect(ready(bloc).outcome?.result, InviteAnswerResult.failed);
        expect(accepted, isEmpty, reason: '$status');
      }
    });

    test('an accept that may have been processed runs the pass, whatever '
        'status says so (#560)', () async {
      for (final status in [null, 200, 302, 409, 500, 502, 503, 504]) {
        remote = FakePartyInviteRemote();
        accepted = [];
        listing([_received('i_1')]);
        remote.onAccept = (_) async =>
            throw InviteTransientException('no answer', statusCode: status);
        final bloc = build()..add(const InviteInboxLoadRequested());
        addTearDown(bloc.close);
        await _settle();

        bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
        await _settle();

        expect(accepted, hasLength(1), reason: '$status');
      }
    });

    test('an already accepted household invite with no household id stays '
        'refused (#560)', () async {
      final noId = partyInvite('i_1', context: const HouseholdInviteContext());
      listing([noId]);
      remote.onAccept = (_) async =>
          throw refused(409, code: 'INVITE_NOT_OUTSTANDING', state: 'Accepted');
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_1'));
      await _settle();

      expect(ready(bloc).outcome?.result, InviteAnswerResult.refused);
      expect(ready(bloc).outcome?.accepted, isNull);
      expect(accepted, isEmpty);
    });
  });

  test('a decline never runs the pass, whatever it is refused with', () async {
    for (final failure in [
      refused(409, code: 'INVITE_NOT_OUTSTANDING', state: 'Accepted'),
      refused(409),
      offline(),
      const InvitePermanentException('unreadable', statusCode: 200),
    ]) {
      remote = FakePartyInviteRemote();
      accepted = [];
      listing([_received('i_1')]);
      remote.onDecline = (_) async => throw failure;
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.decline, 'i_1'));
      await _settle();

      expect(
        ready(bloc).outcome?.result,
        failure is InviteRefusedException
            ? InviteAnswerResult.refused
            : InviteAnswerResult.failed,
      );
      expect(accepted, isEmpty, reason: '$failure');
    }
  });

  test('decline removes the row, telling the remote what it was to', () async {
    listing([_received('i_1')]);
    remote.onDecline = (id) async =>
        _received(id, status: HouseholdInviteStatus.declined);
    final bloc = build()..add(const InviteInboxLoadRequested());
    addTearDown(bloc.close);
    await _settle();

    bloc.add(const InviteInboxAnswerRequested(InviteAnswer.decline, 'i_1'));
    await _settle();

    expect(remote.calls.last, 'decline(i_1)');
    expect(remote.contexts, [_received('i_1').context]);
    expect(ready(bloc).invites, isEmpty);
    expect(ready(bloc).outcome?.result, InviteAnswerResult.done);
    expect(ready(bloc).outcome?.accepted, isNull);
    expect(accepted, isEmpty);
  });

  group('an unknown-type invite', () {
    test('can be declined but not accepted', () async {
      listing([unknownInvite('i_x'), _received('i_1')]);
      remote.onDecline = (id) async => unknownInvite(id);
      final bloc = build()..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();

      final states = <InviteInboxState>[];
      final sub = bloc.stream.listen(states.add);
      addTearDown(sub.cancel);
      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.accept, 'i_x'));
      await _settle();

      expect(states, isEmpty, reason: 'an accept on it emits nothing');
      expect(remote.calls.where((c) => c.startsWith('accept')), isEmpty);

      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.decline, 'i_x'));
      await _settle();

      expect(remote.calls.last, 'decline(i_x)');
      expect(remote.contexts, [const UnknownInviteContext(type: 'Campaign')]);
      expect(ready(bloc).invites, [_received('i_1')]);
      expect(ready(bloc).outcome?.result, InviteAnswerResult.done);
    });

    test('offers Decline only, and the others both answers', () {
      expect(inviteAnswersFor(unknownInvite('i_x').context), {
        InviteAnswer.decline,
      });
      for (final invite in [_received('i_1'), eventInvite('i_2')]) {
        expect(inviteAnswersFor(invite.context), {
          InviteAnswer.accept,
          InviteAnswer.decline,
        });
      }
    });
  });

  test('more appends the next page', () async {
    remote.onFetchInbox = (page, limit) async => page == 1
        ? pageOf(
            [_received('i_1'), _received('i_2')],
            limit: limit,
            hasMore: true,
          )
        : pageOf([eventInvite('i_3')], page: page, limit: limit);
    final bloc = build(pageSize: 2)..add(const InviteInboxLoadRequested());
    addTearDown(bloc.close);
    await _settle();

    bloc.add(const InviteInboxMoreRequested());
    await _settle();

    expect(remote.calls.last, 'fetchInbox(2, 2)');
    expect(ready(bloc).invites.map((i) => i.id), ['i_1', 'i_2', 'i_3']);
    expect(ready(bloc).hasMore, isFalse);
  });

  test('more during a reload waits for it, then reads the next page', () async {
    final firstPage = pageOf(
      [_received('i_1'), _received('i_2')],
      limit: 2,
      hasMore: true,
    );
    var reload = Completer<PaginatedResult<PartyInvite>>()..complete(firstPage);
    remote.onFetchInbox = (page, limit) => page == 1
        ? reload.future
        : Future.value(pageOf([_received('i_3')], page: page, limit: limit));
    final bloc = build(pageSize: 2)..add(const InviteInboxLoadRequested());
    addTearDown(bloc.close);
    await _settle();

    reload = Completer();
    bloc
      ..add(const InviteInboxLoadRequested())
      ..add(const InviteInboxMoreRequested());
    await _settle();
    expect(ready(bloc).loadingMore, isTrue);

    reload.complete(firstPage);
    await _settle();
    expect(remote.calls.last, 'fetchInbox(2, 2)');
    expect(ready(bloc).invites.map((i) => i.id), ['i_1', 'i_2', 'i_3']);
  });

  test('a page that answers after an answer settled one of its rows does not '
      'bring the row back', () async {
    final more = Completer<PaginatedResult<PartyInvite>>();
    var reads = 0;
    remote
      ..onFetchInbox = ((page, limit) => switch (++reads) {
        1 => Future.value(
          pageOf(
            [_received('i_a'), _received('i_b')],
            limit: limit,
            hasMore: true,
          ),
        ),
        2 => more.future,
        // The reload the second decline asks for, once both are gone.
        _ => Future.value(pageOf([_received('i_c')], limit: limit)),
      })
      ..onDecline = (id) async =>
          _received(id, status: HouseholdInviteStatus.declined);
    final bloc = build(pageSize: 2)..add(const InviteInboxLoadRequested());
    addTearDown(bloc.close);
    await _settle();
    bloc.add(const InviteInboxAnswerRequested(InviteAnswer.decline, 'i_a'));
    await _settle();
    bloc.add(const InviteInboxMoreRequested());
    await _settle();
    expect(remote.calls.last, 'fetchInbox(1, 2)');

    bloc.add(const InviteInboxAnswerRequested(InviteAnswer.decline, 'i_b'));
    await _settle();
    // Read before i_b was declined, so it still lists i_b as pending.
    more.complete(pageOf([_received('i_b'), _received('i_c')], limit: 2));
    await _settle();

    expect(ready(bloc).invites.map((i) => i.id), ['i_c']);
  });

  for (final declineFirst in [true, false]) {
    test('a row answered while More is out reads the inbox again, so the page '
        'cannot skip a row (the decline answers '
        '${declineFirst ? 'first' : 'last'})', () async {
      // The server holds a, b, c, d. Declining a before the server reads
      // page 2 moves c onto page 1, so page 2 is d alone.
      final more = Completer<PaginatedResult<PartyInvite>>();
      final decline = Completer<PartyInvite>();
      var reads = 0;
      remote
        ..onFetchInbox = ((page, limit) => switch (++reads) {
          1 => Future.value(
            pageOf(
              [_received('i_a'), _received('i_b')],
              limit: limit,
              hasMore: true,
            ),
          ),
          2 => more.future,
          _ => Future.value(
            pageOf(
              [_received('i_b'), _received('i_c')],
              limit: limit,
              hasMore: true,
            ),
          ),
        })
        ..onDecline = (_) => decline.future;
      final bloc = build(pageSize: 2)..add(const InviteInboxLoadRequested());
      addTearDown(bloc.close);
      await _settle();
      bloc.add(const InviteInboxMoreRequested());
      await _settle();
      bloc.add(const InviteInboxAnswerRequested(InviteAnswer.decline, 'i_a'));
      await _settle();

      final declined = _received('i_a', status: HouseholdInviteStatus.declined);
      final page2 = pageOf([_received('i_d')], page: 2, limit: 2);
      if (declineFirst) {
        decline.complete(declined);
        await _settle();
        more.complete(page2);
      } else {
        more.complete(page2);
        await _settle();
        decline.complete(declined);
      }
      await _settle();

      expect(remote.calls.last, 'fetchInbox(1, 2)');
      expect(ready(bloc).invites.map((i) => i.id), ['i_b', 'i_c']);
      expect(ready(bloc).hasMore, isTrue);
    });
  }
}
