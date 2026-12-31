import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:events/src/bloc/edit_date_rules_bloc.dart';
import 'package:events/src/bloc/edit_date_rules_event.dart';
import 'package:events/src/bloc/edit_date_rules_state.dart';
import 'package:events/src/date_rules/date_rules_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

import '../support/event_list_items.dart';
import '../support/fake_event_remote.dart';

class _MockEventRepository extends Mock implements EventRepository {}

class _MockBgeLogger extends Mock implements BgeLogger {}

/// The date's rules as the page opened with them: its games under a vote.
final EventOccurrencePolicy _original = occurrencePolicyOn(
  'o1',
  mode: GameAdditionMode.requiresVote,
).copyWith(votingWindowHours: 12);

/// What the server answers with once the window is 6.
final EventOccurrencePolicy _answer = _original.copyWith(votingWindowHours: 6);

/// The rules as [_original] has them.
const DateRulesDraft _same = (
  gameAdditionMode: GameAdditionMode.requiresVote,
  voteThresholdType: null,
  voteThresholdValue: null,
  voteQuorumType: null,
  voteQuorumValue: null,
  votingWindowHours: 12,
);

/// The window changed to 6, nothing else.
const DateRulesDraft _window6 = (
  gameAdditionMode: GameAdditionMode.requiresVote,
  voteThresholdType: null,
  voteThresholdValue: null,
  voteQuorumType: null,
  voteQuorumValue: null,
  votingWindowHours: 6,
);

const _refused = EventWriteRefusedException('no', statusCode: 403);

void main() {
  late _MockEventRepository repository;
  late _MockBgeLogger logger;

  setUp(() {
    repository = _MockEventRepository();
    logger = _MockBgeLogger();
    registerFallbackValue(_answer);
    when(
      () => repository.cacheOccurrencePolicy(
        eventId: any(named: 'eventId'),
        policy: any(named: 'policy'),
      ),
    ).thenAnswer((_) async => true);
  });

  /// A server answering each edit as [answer] does.
  FakeEventRemote serving({
    FutureOr<EventOccurrencePolicy?> Function(OccurrencePolicyEditRequest)?
    answer,
  }) => FakeEventRemote(
    (_) => throw UnimplementedError('the edit reads nothing'),
    occurrencePolicyEdited: answer ?? (_) => _answer,
  );

  EditDateRulesBloc build(
    FakeEventRemote remote, {
    bool unread = false,
    Future<bool> Function()? confirmSession,
    void Function()? onRefused,
  }) => EditDateRulesBloc(
    eventId: 'ev_1',
    occurrenceId: 'o1',
    original: unread ? null : _original,
    remote: remote,
    repository: repository,
    confirmSession: confirmSession,
    onRefused: onRefused,
    logger: logger,
  );

  /// A server answering with [error].
  FakeEventRemote failing(EventRemoteException error) =>
      serving(answer: (_) => throw error);

  late FakeEventRemote remote;

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'sends what changed and caches the answer',
    build: () => build(remote = serving()),
    act: (bloc) => bloc.add(const EditDateRulesSubmitted(_window6)),
    expect: () => [const EditDateRulesSaving(), const EditDateRulesSaved()],
    verify: (bloc) {
      final request = remote.occurrencePolicyEdits.single;
      expect(request.eventId, 'ev_1');
      expect(request.occurrenceId, 'o1');
      // The window alone: the mode is as it was.
      expect(
        request.update,
        EventOccurrencePolicyUpdate(votingWindowHours: 6),
      );
      verify(
        () =>
            repository.cacheOccurrencePolicy(eventId: 'ev_1', policy: _answer),
      ).called(1);
    },
  );

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'a null answer is saved, with nothing cached',
    build: () => build(remote = serving(answer: (_) => null)),
    act: (bloc) => bloc.add(const EditDateRulesSubmitted(_window6)),
    expect: () => [const EditDateRulesSaving(), const EditDateRulesSaved()],
    verify: (bloc) {
      expect(remote.occurrencePolicyEdits, hasLength(1));
      verifyNever(
        () => repository.cacheOccurrencePolicy(
          eventId: any(named: 'eventId'),
          policy: any(named: 'policy'),
        ),
      );
    },
  );

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'an empty submit saves without asking the session',
    build: () {
      var asked = 0;
      addTearDown(() => expect(asked, 0));
      return build(
        remote = serving(),
        confirmSession: () async {
          asked++;
          return true;
        },
      );
    },
    act: (bloc) => bloc.add(const EditDateRulesSubmitted(_same)),
    expect: () => [const EditDateRulesSaved(changed: false)],
    verify: (bloc) => expect(remote.occurrencePolicyEdits, isEmpty),
  );

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'a session that says no fails it unexpected, and sends nothing',
    build: () => build(remote = serving(), confirmSession: () async => false),
    act: (bloc) => bloc.add(const EditDateRulesSubmitted(_window6)),
    expect: () => [
      const EditDateRulesSaving(),
      const EditDateRulesFailed(EditDateRulesFailure.unexpected),
    ],
    verify: (bloc) => expect(remote.occurrencePolicyEdits, isEmpty),
  );

  test('the save is under way while the session is checked', () async {
    // A page left now sees a save on its way, and keeps the bloc until it
    // settles (#464).
    final confirm = Completer<bool>();
    final remote = serving();
    final bloc = build(remote, confirmSession: () => confirm.future);
    addTearDown(bloc.close);

    bloc.add(const EditDateRulesSubmitted(_window6));
    await pumpEventQueue();
    expect(bloc.state, const EditDateRulesSaving());
    expect(remote.occurrencePolicyEdits, isEmpty);

    confirm.complete(true);
    await pumpEventQueue();
    expect(bloc.state, const EditDateRulesSaved());
  });

  group('a refusal is told (#1559)', () {
    late int refusals;
    setUp(() => refusals = 0);

    test('once, even after the page has closed', () async {
      final answer = Completer<EventOccurrencePolicy?>();
      final bloc = build(
        serving(answer: (_) => answer.future),
        onRefused: () => refusals++,
      )..add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      final closed = bloc.close();
      answer.completeError(_refused);
      await closed;
      await pumpEventQueue();

      expect(refusals, 1);
    });

    for (final (name, error) in <(String, EventRemoteException)>[
      ('a 404', const EventRemoteNotFoundException('gone', statusCode: 404)),
      ('no answer', const EventRemoteTransientException('offline')),
    ]) {
      test("$name isn't one", () async {
        final bloc = build(failing(error), onRefused: () => refusals++);
        addTearDown(bloc.close);

        bloc.add(const EditDateRulesSubmitted(_window6));
        await pumpEventQueue();

        expect(bloc.state, isA<EditDateRulesFailed>());
        expect(refusals, 0);
      });
    }
  });

  group('each answer has its failure', () {
    const answers = <String, (EventRemoteException, EditDateRulesFailure)>{
      'EVENT_POLICY_INVALID is invalid': (
        EventWriteConflictException(
          'bad',
          statusCode: 400,
          code: EventWriteConflictException.policyInvalid,
        ),
        EditDateRulesFailure.invalid,
      ),
      'EVENT_OCCURRENCE_OVERRIDE_NOT_ALLOWED is overScope': (
        EventWriteConflictException(
          'bad',
          statusCode: 400,
          code: EventWriteConflictException.overrideNotAllowed,
        ),
        EditDateRulesFailure.overScope,
      ),
      'EVENT_POLICY_UNKNOWN_REFERENCE is unknownReference': (
        EventWriteConflictException(
          'bad',
          statusCode: 400,
          code: EventWriteConflictException.unknownReference,
        ),
        EditDateRulesFailure.unknownReference,
      ),
      'another coded conflict is invalid': (
        EventWriteConflictException('bad', statusCode: 400, code: 'OTHER'),
        EditDateRulesFailure.invalid,
      ),
      'a 400 without a code is invalid': (
        EventRemotePermanentException('bad', statusCode: 400),
        EditDateRulesFailure.invalid,
      ),
      'a 403 is refused': (_refused, EditDateRulesFailure.refused),
      'a 404 is gone': (
        EventRemoteNotFoundException('gone', statusCode: 404),
        EditDateRulesFailure.gone,
      ),
      'a transient with no status is offline': (
        EventRemoteTransientException('offline'),
        EditDateRulesFailure.offline,
      ),
      'anything else is unexpected': (
        EventRemotePermanentException('odd', statusCode: 418),
        EditDateRulesFailure.unexpected,
      ),
    };

    for (final MapEntry(key: name, value: (error, failure))
        in answers.entries) {
      test(name, () async {
        final bloc = build(failing(error));
        addTearDown(bloc.close);

        bloc.add(const EditDateRulesSubmitted(_window6));
        await pumpEventQueue();

        expect(
          bloc.state,
          EditDateRulesFailed(
            failure,
            unsettled: failure == EditDateRulesFailure.offline,
          ),
        );
        verifyNever(
          () => repository.cacheOccurrencePolicy(
            eventId: any(named: 'eventId'),
            policy: any(named: 'policy'),
          ),
        );
      });
    }

    test('a coded refusal does not remember its fields', () async {
      final remote = failing(
        const EventWriteConflictException(
          'bad',
          statusCode: 400,
          code: EventWriteConflictException.policyInvalid,
        ),
      );
      final bloc = build(remote);
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      // Put back as it was, nothing is left to send.
      bloc.add(const EditDateRulesSubmitted(_same));
      await pumpEventQueue();

      expect(remote.occurrencePolicyEdits, hasLength(1));
      expect(bloc.state, const EditDateRulesSaved(changed: false));
    });
  });

  group('a lost answer', () {
    test('resends what a lost answer carried', () async {
      var lost = true;
      final remote = serving(
        answer: (_) => lost
            ? throw const EventRemoteTransientException('offline')
            : _answer,
      );
      final bloc = build(remote);
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      expect(
        bloc.state,
        const EditDateRulesFailed(
          EditDateRulesFailure.offline,
          unsettled: true,
        ),
      );

      lost = false;
      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();

      expect(bloc.state, const EditDateRulesSaved());
      expect(remote.occurrencePolicyEdits, hasLength(2));
      final [first, second] = remote.occurrencePolicyEdits;
      expect(dateRuleFieldsSentBy(first.update), {
        DateRuleField.votingWindowHours,
      });
      expect(second.update, first.update);
    });

    test('resends a field put back as it was', () async {
      final remote = failing(
        const EventRemoteTransientException('down', statusCode: 503),
      );
      final bloc = build(remote);
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      // The window back at 12: the server may hold 6, so 12 is sent.
      bloc.add(const EditDateRulesSubmitted(_same));
      await pumpEventQueue();

      expect(remote.occurrencePolicyEdits, hasLength(2));
      expect(
        remote.occurrencePolicyEdits.last.update,
        EventOccurrencePolicyUpdate(votingWindowHours: 12),
      );
      expect(
        bloc.state,
        const EditDateRulesFailed(
          EditDateRulesFailure.offline,
          unsettled: true,
        ),
      );
    });

    test('a 4xx is not remembered', () async {
      final remote = failing(
        const EventRemoteTransientException('slow down', statusCode: 429),
      );
      final bloc = build(remote);
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      expect(
        bloc.state,
        const EditDateRulesFailed(EditDateRulesFailure.offline),
      );

      bloc.add(const EditDateRulesSubmitted(_same));
      await pumpEventQueue();
      expect(remote.occurrencePolicyEdits, hasLength(1));
      expect(bloc.state, const EditDateRulesSaved(changed: false));
    });

    test('a 401 is unexpected, not offline, and not remembered', () async {
      final remote = failing(
        const EventRemoteTransientException('refused', statusCode: 401),
      );
      final bloc = build(remote);
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      expect(
        bloc.state,
        const EditDateRulesFailed(EditDateRulesFailure.unexpected),
      );

      bloc.add(const EditDateRulesSubmitted(_same));
      await pumpEventQueue();
      expect(remote.occurrencePolicyEdits, hasLength(1));
    });

    test(
      'a 2xx the remote could not read is unexpected, and remembered',
      () async {
        final remote = failing(
          const EventRemotePermanentException('unreadable', statusCode: 200),
        );
        final bloc = build(remote);
        addTearDown(bloc.close);

        bloc.add(const EditDateRulesSubmitted(_window6));
        await pumpEventQueue();
        expect(
          bloc.state,
          const EditDateRulesFailed(
            EditDateRulesFailure.unexpected,
            unsettled: true,
          ),
        );

        bloc.add(const EditDateRulesSubmitted(_same));
        await pumpEventQueue();
        expect(remote.occurrencePolicyEdits, hasLength(2));
      },
    );

    test('a resend turned away is still unsettled', () async {
      // The 503's window may be on the server; the 403 doesn't undo it.
      EventRemoteException answer = const EventRemoteTransientException(
        'down',
        statusCode: 503,
      );
      final bloc = build(serving(answer: (_) => throw answer));
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      answer = _refused;
      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();

      expect(
        bloc.state,
        const EditDateRulesFailed(
          EditDateRulesFailure.refused,
          unsettled: true,
        ),
      );
    });
  });

  group('a cache write that fails or declines', () {
    test('that throws is logged, and the outcome stands', () async {
      when(
        () => repository.cacheOccurrencePolicy(
          eventId: any(named: 'eventId'),
          policy: any(named: 'policy'),
        ),
      ).thenThrow(StateError('x'));
      final bloc = build(serving());
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();

      expect(bloc.state, const EditDateRulesSaved());
      verify(
        () => logger.warn(
          any(),
          error: any(named: 'error'),
          stackTrace: any(named: 'stackTrace'),
        ),
      ).called(1);
    });

    test('that returns false is logged, and the outcome stands', () async {
      when(
        () => repository.cacheOccurrencePolicy(
          eventId: any(named: 'eventId'),
          policy: any(named: 'policy'),
        ),
      ).thenAnswer((_) async => false);
      final bloc = build(serving());
      addTearDown(bloc.close);

      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();

      expect(bloc.state, const EditDateRulesSaved());
      verify(() => logger.info(any())).called(1);
    });
  });

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'an edit retires a failure',
    build: () => build(failing(_refused)),
    act: (bloc) async {
      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      bloc.add(const EditDateRulesEdited());
    },
    expect: () => [
      const EditDateRulesSaving(),
      const EditDateRulesFailed(EditDateRulesFailure.refused),
      const EditDateRulesEditing(),
    ],
  );

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'saved is final: a submit after it does nothing',
    build: () => build(remote = serving()),
    act: (bloc) async {
      bloc.add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
      bloc.add(const EditDateRulesSubmitted(_same));
    },
    expect: () => [const EditDateRulesSaving(), const EditDateRulesSaved()],
    verify: (bloc) => expect(remote.occurrencePolicyEdits, hasLength(1)),
  );

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'a double submit sends once',
    build: () {
      final gate = Completer<EventOccurrencePolicy?>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(_answer);
      });
      return build(remote = serving(answer: (_) => gate.future));
    },
    act: (bloc) async {
      bloc
        ..add(const EditDateRulesSubmitted(_window6))
        ..add(const EditDateRulesSubmitted(_window6));
      await pumpEventQueue();
    },
    expect: () => [const EditDateRulesSaving()],
    verify: (bloc) => expect(remote.occurrencePolicyEdits, hasLength(1)),
  );

  blocTest<EditDateRulesBloc, EditDateRulesState>(
    'a date with no rules read is diffed as all the event\u{2019}s',
    build: () => build(remote = serving(), unread: true),
    act: (bloc) => bloc.add(const EditDateRulesSubmitted(_same)),
    expect: () => [const EditDateRulesSaving(), const EditDateRulesSaved()],
    verify: (bloc) => expect(
      remote.occurrencePolicyEdits.single.update,
      EventOccurrencePolicyUpdate(
        gameAdditionMode: GameAdditionMode.requiresVote,
        votingWindowHours: 12,
      ),
    ),
  );
}
