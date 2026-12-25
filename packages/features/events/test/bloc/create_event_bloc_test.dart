import 'dart:async';

import 'package:bge_test_support/analytics.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:events/events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:mocktail/mocktail.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

class _MockEventRepository extends Mock implements EventRepository {}

class _MockSyncOperationSender extends Mock implements SyncOperationSender {}

class _MockBgeLogger extends Mock implements BgeLogger {}

/// What the repository hands back for a create: the local-only event, the
/// entry it queued, and the op as queued.
typedef _Created = ({
  Event event,
  String syncQueueId,
  CreateEventOperation operation,
});

/// The local-only event a create writes under [id].
Event _localEvent(String id) => Event(
  id: id,
  title: 'Game night',
  createdById: 'user-me',
  type: EventType.casualGathering,
  reach: Reach.friends,
  status: EventStatus.scheduled,
  schedulingMode: EventSchedulingMode.fixed,
  isDirty: true,
  isLocalOnly: true,
  createdAt: DateTime.utc(2026, 10, 26),
  updatedAt: DateTime.utc(2026, 10, 26),
);

/// The form's draft, inviting two users.
const _draft = EventDraft(title: 'Game night', inviteUserIds: ['u1', 'u2']);

/// The same draft with `u2` taken off, as the form sends it after a refusal
/// names them.
const _edited = EventDraft(title: 'Game night', inviteUserIds: ['u1']);

/// The same draft with every invitee taken off.
const _noInvitees = EventDraft(title: 'Game night');

/// The draft [invocation], a create's, was given.
EventDraft _draftOf(Invocation invocation) =>
    invocation.positionalArguments.single as EventDraft;

/// The server refusing the create for an invitee it has no account for, as
/// the sender parks it: this client's own message, and the server's text
/// naming [userId].
SyncParked _unknownInvitee(String userId) => SyncParked(
  EventCreateRefusedException(
    'Event create failed with status 404',
    statusCode: 404,
    apiMessage: 'User with ID $userId not found',
  ),
);

/// The create form's bloc (#499): the local create, one send of it straight
/// away, and a refusal kept on the form until the next submit discards it.
void main() {
  late _MockEventRepository repo;
  late _MockSyncOperationSender sender;
  late _MockBgeLogger logger;
  late RecordedAnalytics analytics;

  /// Every create the repository answered, in order.
  late List<_Created> created;

  /// Answers a create as the repository does: a local event of its own,
  /// queued under an entry of its own, numbered by the creates that wrote
  /// one: `ev_local_1` under `q1`, then `ev_local_2` under `q2`.
  _Created answerCreate(EventDraft draft, {bool counted = false}) {
    final n = created.length + 1;
    final result = (
      event: _localEvent('ev_local_$n'),
      syncQueueId: 'q$n',
      operation: CreateEventOperation(
        localId: 'ev_local_$n',
        draft: draft,
        counted: counted,
      ),
    );
    created.add(result);
    return result;
  }

  Future<EventCreateReplacement> anyReplace() => repo.replaceQueuedCreate(
    syncQueueId: any(named: 'syncQueueId'),
    localId: any(named: 'localId'),
    draft: any(named: 'draft'),
    counted: any(named: 'counted'),
  );

  setUpAll(() {
    registerFallbackValue(_draft);
    registerFallbackValue(
      const CreateEventOperation(localId: 'x', draft: _draft),
    );
  });

  setUp(() {
    repo = _MockEventRepository();
    sender = _MockSyncOperationSender();
    logger = _MockBgeLogger();
    analytics = RecordedAnalytics();
    created = [];

    when(() => repo.create(any()))
        .thenAnswer((invocation) async => answerCreate(_draftOf(invocation)));
    when(anyReplace).thenAnswer(
      (invocation) async => EventCreateReplaced(
        answerCreate(
          invocation.namedArguments[#draft] as EventDraft,
          counted: invocation.namedArguments[#counted] as bool,
        ),
      ),
    );

    // The common case: the sender delivers it, and the cache holds the
    // event under the server's id.
    when(() => sender.deliver(any(), any()))
        .thenAnswer((_) async => const SyncDelivered(eventId: 'ev_server'));
  });

  CreateEventBloc build() => CreateEventBloc(
    repository: repo,
    sender: sender,
    logger: logger,
    analytics: analytics.recorder,
  );

  /// The replace of the create parked under [entry], with [draft].
  Future<EventCreateReplacement> Function() replace(
    String entry,
    String localId,
    EventDraft draft, {
    bool counted = false,
  }) =>
      () => repo.replaceQueuedCreate(
        syncQueueId: entry,
        localId: localId,
        draft: draft,
        counted: counted,
      );

  /// Answers each send with the next of [deliveries], in order.
  void stubDeliveries(List<SyncDelivery> deliveries) {
    final answers = [...deliveries];
    when(() => sender.deliver(any(), any()))
        .thenAnswer((_) async => answers.removeAt(0));
  }

  /// Submits [draft] and waits for the refusal it draws, so that the next
  /// submit is provably not a re-entrant one.
  Future<void> refuse(CreateEventBloc bloc, EventDraft draft) async {
    bloc.add(CreateEventSubmitted(draft));
    await bloc.stream.firstWhere((s) => s is CreateEventRefused);
  }

  group('analytics (#976):', () {
    const eventCreated = {
      'name': 'event.created',
      'type': 'strategyNight',
      'schedulingMode': 'poll',
    };

    setUp(() {
      _Created poll(EventDraft draft) {
        final (:event, :syncQueueId, :operation) = answerCreate(draft);
        return (
          event: event.copyWith(
            type: EventType.strategyNight,
            schedulingMode: EventSchedulingMode.poll,
          ),
          syncQueueId: syncQueueId,
          operation: operation,
        );
      }

      when(() => repo.create(any()))
          .thenAnswer((invocation) async => poll(_draftOf(invocation)));
      when(anyReplace).thenAnswer(
        (invocation) async => EventCreateReplaced(
          poll(invocation.namedArguments[#draft] as EventDraft),
        ),
      );
    });

    Future<CreateEventBloc> create() async {
      final bloc = build();
      addTearDown(bloc.close);
      bloc.add(const CreateEventSubmitted(_draft));
      await pumpEventQueue();
      return bloc;
    }

    test('an event created is recorded', () async {
      await create();

      expect(analytics.recorded, [eventCreated]);
    });

    test('one left queued is recorded', () async {
      stubDeliveries([const SyncNotClaimed()]);
      await create();

      expect(analytics.recorded, [eventCreated]);
    });

    test('a refused create, sent again, is recorded once', () async {
      stubDeliveries([
        _unknownInvitee('u2'),
        const SyncDelivered(eventId: 'ev_server'),
      ]);
      final bloc = await create();
      expect(analytics.recorded, isEmpty);

      bloc.add(const CreateEventSubmitted(_edited));
      await pumpEventQueue();

      expect(bloc.state, isA<CreateEventSuccess>());
      expect(analytics.recorded, [eventCreated]);
    });

    test('a failed local write is not recorded', () async {
      when(() => repo.create(any())).thenThrow(StateError('disposed'));
      final bloc = await create();

      expect(bloc.state, isA<CreateEventFailure>());
      expect(analytics.recorded, isEmpty);
    });
  });

  group('CreateEventBloc', () {
    group('CreateEventFailureCleared', () {
      for (final (name, seed) in <(String, CreateEventState)>[
        ('a refusal', const CreateEventRefused(statusCode: 404)),
        ('a failure', const CreateEventFailure()),
      ]) {
        blocTest<CreateEventBloc, CreateEventState>(
          'takes $name back to Initial, so its message stops rendering',
          build: build,
          seed: () => seed,
          act: (bloc) => bloc.add(const CreateEventFailureCleared()),
          expect: () => const [CreateEventInitial()],
        );
      }

      // An edit must not wipe a submit in flight, or a success the screen
      // is about to act on.
      for (final (name, seed) in <(String, CreateEventState)>[
        ('Initial', const CreateEventInitial()),
        ('Submitting', const CreateEventSubmitting()),
        (
          'Success',
          const CreateEventSuccess(
            eventId: 'ev_server',
            sync: CreateEventSync.synced,
          ),
        ),
      ]) {
        blocTest<CreateEventBloc, CreateEventState>(
          'is inert in $name',
          build: build,
          seed: () => seed,
          act: (bloc) => bloc.add(const CreateEventFailureCleared()),
          expect: () => const <CreateEventState>[],
        );
      }

      // The screen clears the refusal on every edit, taking the invitee off
      // among them, so the op it names must outlast the clear.
      blocTest<CreateEventBloc, CreateEventState>(
        'clearing a refusal keeps the parked op for the next submit',
        setUp: () => stubDeliveries([
          _unknownInvitee('u2'),
          const SyncDelivered(eventId: 'ev_server'),
        ]),
        build: build,
        act: (bloc) async {
          await refuse(bloc, _draft);
          bloc.add(const CreateEventFailureCleared());
          await bloc.stream.firstWhere((s) => s is CreateEventInitial);
          bloc.add(const CreateEventSubmitted(_edited));
        },
        expect: () => const [
          CreateEventSubmitting(),
          CreateEventRefused(statusCode: 404, inviteeId: 'u2'),
          CreateEventInitial(),
          CreateEventSubmitting(),
          CreateEventSuccess(
            eventId: 'ev_server',
            sync: CreateEventSync.synced,
          ),
        ],
        verify: (_) => verifyInOrder([
          replace('q1', 'ev_local_1', _edited),
        ]),
      );
    });

    blocTest<CreateEventBloc, CreateEventState>(
      'a delivered create -> Submitting then Success(synced) under the '
      'server id',
      build: build,
      act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        // The repository takes the draft as submitted...
        verify(() => repo.create(_draft)).called(1);
        // ...and what goes out is its op, under the entry it names, so the
        // send carries what a drain's retry would.
        expect(
          verify(() => sender.deliver('q1', captureAny())).captured.single,
          same(created.single.operation),
        );
        verifyNever(anyReplace);
      },
    );

    // Every outcome short of a delivery or a refusal leaves the event
    // written and queued, so the create succeeded locally, and a drain
    // sends it.
    for (final (name, delivery) in <(String, SyncDelivery)>[
      ('held by another sender', const SyncNotClaimed()),
      (
        'handed back',
        SyncFailed(SyncFailure.unreachable, Exception('offline')),
      ),
      ('counted', SyncFailed(SyncFailure.serverError, Exception('503'))),
      (
        'a client fault',
        SyncFailed(SyncFailure.invalidOp, ArgumentError('clientRequestId')),
      ),
    ]) {
      blocTest<CreateEventBloc, CreateEventState>(
        '$name -> Success(queued) under the local id',
        setUp: () => stubDeliveries([delivery]),
        build: build,
        act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
        expect: () => const [
          CreateEventSubmitting(),
          CreateEventSuccess(
            eventId: 'ev_local_1',
            sync: CreateEventSync.queued,
          ),
        ],
      );
    }

    // The claim is the one thing the sender lets throw (a queue disposed
    // with its session). The event is written and queued all the same, so
    // it must not strand the bloc in Submitting, where the screen would show
    // the submit under way for good.
    blocTest<CreateEventBloc, CreateEventState>(
      'a delivery that throws -> Success(queued)',
      setUp: () {
        when(() => sender.deliver(any(), any()))
            .thenThrow(StateError('disposed'));
      },
      build: build,
      act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_local_1', sync: CreateEventSync.queued),
      ],
    );

    blocTest<CreateEventBloc, CreateEventState>(
      'a refused invitee -> Refused naming them',
      setUp: () => stubDeliveries([
        const SyncParked(
          EventCreateRefusedException(
            'Event create failed with status 404',
            statusCode: 404,
            apiMessage: 'User with ID u2 not found',
          ),
        ),
      ]),
      build: build,
      act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventRefused(statusCode: 404, inviteeId: 'u2'),
      ],
    );

    // A limit says nothing of who: the text here carries an invitee's id only
    // to show that the bloc reads no name from a 402 (#1119, #1498).
    for (final quota in const [
      QuotaRefusal(
        resource: QuotaRefusal.eventInvites,
        scope: QuotaRefusal.scopeUser,
        limit: 50,
      ),
      QuotaRefusal(
        resource: 'event_count',
        scope: QuotaRefusal.scopeUser,
        limit: 3,
      ),
    ]) {
      blocTest<CreateEventBloc, CreateEventState>(
        'a parked 402 for ${quota.resource} -> Refused carrying the limit, '
        'naming no one',
        setUp: () => stubDeliveries([
          SyncParked(
            EventCreateRefusedException(
              'Event create failed with status 402',
              statusCode: 402,
              apiMessage: 'Limit reached for u2',
              quota: quota,
            ),
          ),
        ]),
        build: build,
        act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
        expect: () => [
          const CreateEventSubmitting(),
          CreateEventRefused(statusCode: 402, quota: quota),
        ],
      );
    }

    for (final (name, status, error) in <(String, int, Object)>[
      // The server's 403 names no one: its gate won't say which invitee it
      // refused, or why. This one's text carries an invitee's id only to
      // show that the bloc reads a name from a 404 alone.
      (
        'a 403 refusal',
        403,
        const EventCreateRefusedException(
          'Event create failed with status 403',
          statusCode: 403,
          apiMessage: 'You cannot place u2 on an event',
        ),
      ),
      // Nest's answer for a route it doesn't have, which the remote reads as
      // a refusal too.
      (
        'a 404 whose server text names no invitee',
        404,
        const EventCreateRefusedException(
          'Event create failed with status 404',
          statusCode: 404,
          apiMessage: 'Cannot POST /api/events',
        ),
      ),
      // The sender parks every refusal, not only the API's 403 and 404.
      (
        'a 400 the server rejects',
        400,
        const EventRemotePermanentException(
          'Event create failed with status 400',
          statusCode: 400,
        ),
      ),
    ]) {
      blocTest<CreateEventBloc, CreateEventState>(
        '$name -> Refused naming no one',
        setUp: () => stubDeliveries([SyncParked(error)]),
        build: build,
        act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
        expect: () => [
          const CreateEventSubmitting(),
          CreateEventRefused(statusCode: status),
        ],
      );
    }

    group('a household refresh', () {
      const inHousehold = EventDraft(title: 'Game night', householdId: 'h1');
      const forbidden = SyncParked(
        EventCreateRefusedException(
          'Event create failed with status 403',
          statusCode: 403,
        ),
      );

      late int refreshes;
      setUp(() => refreshes = 0);

      CreateEventBloc buildRefreshing() => CreateEventBloc(
        repository: repo,
        sender: sender,
        onRefresh: () async => refreshes++,
        logger: logger,
        analytics: noAnalytics,
      );

      // The user's role there may have changed on another device, and the
      // form offers only households the cache says they may create in.
      blocTest<CreateEventBloc, CreateEventState>(
        'starts after a 403 for a create in a household',
        setUp: () => stubDeliveries([forbidden]),
        build: buildRefreshing,
        act: (bloc) => bloc.add(const CreateEventSubmitted(inHousehold)),
        expect: () => const [
          CreateEventSubmitting(),
          CreateEventRefused(statusCode: 403),
        ],
        verify: (_) => expect(refreshes, 1),
      );

      for (final (name, draft, delivery) in <(String, EventDraft, SyncParked)>[
        ('a 403 for a create in no household', _draft, forbidden),
        (
          'a 404 for a create in a household',
          inHousehold,
          _unknownInvitee('u2'),
        ),
      ]) {
        blocTest<CreateEventBloc, CreateEventState>(
          "doesn't start after $name",
          setUp: () => stubDeliveries([delivery]),
          build: buildRefreshing,
          act: (bloc) => bloc.add(CreateEventSubmitted(draft)),
          skip: 2,
          verify: (_) => expect(refreshes, 0),
        );
      }

      blocTest<CreateEventBloc, CreateEventState>(
        'that throws is logged, and the refusal stands',
        setUp: () => stubDeliveries([forbidden]),
        build: () => CreateEventBloc(
          repository: repo,
          sender: sender,
          onRefresh: () async => throw StateError('offline'),
          logger: logger,
          analytics: noAnalytics,
        ),
        act: (bloc) => bloc.add(const CreateEventSubmitted(inHousehold)),
        expect: () => const [
          CreateEventSubmitting(),
          CreateEventRefused(statusCode: 403),
        ],
        verify: (_) => verify(
          () => logger.warn(
            any(),
            error: any(named: 'error'),
            stackTrace: any(named: 'stackTrace'),
          ),
        ).called(1),
      );
    });

    blocTest<CreateEventBloc, CreateEventState>(
      'a create after a refusal replaces the parked one',
      setUp: () => stubDeliveries([
        _unknownInvitee('u2'),
        const SyncDelivered(eventId: 'ev_server'),
      ]),
      build: build,
      act: (bloc) async {
        await refuse(bloc, _draft);
        bloc.add(const CreateEventSubmitted(_edited));
      },
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventRefused(statusCode: 404, inviteeId: 'u2'),
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        // The parked op goes, with its local event, as the new draft is
        // created under its own local id and entry.
        verifyInOrder([
          () => repo.create(_draft),
          replace('q1', 'ev_local_1', _edited),
        ]);
        verifyNoMoreInteractions(repo);
        expect(
          verify(() => sender.deliver('q2', captureAny())).captured.single,
          same(created.last.operation),
        );
      },
    );

    blocTest<CreateEventBloc, CreateEventState>(
      'a second refusal is the one the next submit replaces',
      setUp: () => stubDeliveries([
        _unknownInvitee('u2'),
        _unknownInvitee('u1'),
        const SyncDelivered(eventId: 'ev_server'),
      ]),
      build: build,
      act: (bloc) async {
        await refuse(bloc, _draft);
        await refuse(bloc, _edited);
        bloc.add(const CreateEventSubmitted(_noInvitees));
      },
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventRefused(statusCode: 404, inviteeId: 'u2'),
        CreateEventSubmitting(),
        CreateEventRefused(statusCode: 404, inviteeId: 'u1'),
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        verifyInOrder([
          replace('q1', 'ev_local_1', _edited),
          replace('q2', 'ev_local_2', _noInvitees),
        ]);
        // Each parked op is replaced once, and the first never again.
        verifyNever(anyReplace);
      },
    );

    // The parked create was sent or changed elsewhere since, as in another
    // tab: that event stands, and this submit makes no second one.
    for (final (name, stands, sync)
        in <(String, EventCreateStands, CreateEventSync)>[
          (
            'still on its way',
            const EventCreateStands(eventId: 'ev_other', synced: false),
            CreateEventSync.queued,
          ),
          (
            'on the server',
            const EventCreateStands(eventId: 'ev_other', synced: true),
            CreateEventSync.synced,
          ),
        ]) {
      blocTest<CreateEventBloc, CreateEventState>(
        'a refused create that stands $name -> Success under its id, nothing '
        'sent',
        setUp: () {
          stubDeliveries([_unknownInvitee('u2')]);
          when(anyReplace).thenAnswer((_) async => stands);
        },
        build: build,
        act: (bloc) async {
          await refuse(bloc, _draft);
          bloc.add(const CreateEventSubmitted(_edited));
        },
        expect: () => [
          const CreateEventSubmitting(),
          const CreateEventRefused(statusCode: 404, inviteeId: 'u2'),
          const CreateEventSubmitting(),
          CreateEventSuccess(
            eventId: 'ev_other',
            sync: sync,
            earlierStands: true,
          ),
        ],
        verify: (_) {
          verify(replace('q1', 'ev_local_1', _edited)).called(1);
          verify(() => repo.create(any())).called(1);
          verify(() => sender.deliver(any(), any())).called(1);
          // Nothing was created by this submit, so nothing is counted.
          expect(analytics.recorded, isEmpty);
        },
      );
    }

    // Nothing was written, so the create is still parked. The bloc keeps it,
    // and creates nothing beside it.
    final replaceError = StateError('database is locked');
    blocTest<CreateEventBloc, CreateEventState>(
      'a replace that throws -> Failure, and the next submit replaces the '
      'same one',
      setUp: () {
        stubDeliveries([
          _unknownInvitee('u2'),
          const SyncDelivered(eventId: 'ev_server'),
        ]);
        var replaces = 0;
        when(anyReplace).thenAnswer((_) async {
          if (++replaces == 1) throw replaceError;
          return EventCreateReplaced(answerCreate(_edited));
        });
      },
      build: build,
      act: (bloc) async {
        await refuse(bloc, _draft);
        bloc.add(const CreateEventSubmitted(_edited));
        await bloc.stream.firstWhere((s) => s is CreateEventFailure);
        bloc.add(const CreateEventSubmitted(_edited));
      },
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventRefused(statusCode: 404, inviteeId: 'u2'),
        CreateEventSubmitting(),
        CreateEventFailure(),
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        verify(() => repo.create(_draft)).called(1);
        verify(replace('q1', 'ev_local_1', _edited)).called(2);
        verifyNoMoreInteractions(repo);
        verify(
          () => logger.error(
            any(),
            error: replaceError,
            stackTrace: any(named: 'stackTrace'),
          ),
        ).called(1);
      },
    );

    blocTest<CreateEventBloc, CreateEventState>(
      'local create failure -> Submitting then Failure, nothing delivered',
      setUp: () {
        when(() => repo.create(any())).thenThrow(
          ArgumentError.value('', 'draft.title', 'must not be blank'),
        );
      },
      build: build,
      act: (bloc) => bloc.add(const CreateEventSubmitted(_draft)),
      expect: () => const [CreateEventSubmitting(), CreateEventFailure()],
      verify: (_) => verifyNever(() => sender.deliver(any(), any())),
    );

    // The disabled submit button is the form's own defence. This is the
    // bloc's, which covers the keyboard's "done" and any other caller that
    // dispatches the event directly.
    blocTest<CreateEventBloc, CreateEventState>(
      'a second submit in the same turn as the first is dropped',
      build: build,
      act: (bloc) {
        // Both arrive in the same turn: the second is delivered while the
        // first's handler is still running, so it is dropped.
        bloc
          ..add(const CreateEventSubmitted(_draft))
          ..add(const CreateEventSubmitted(_draft));
      },
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        verify(() => repo.create(any())).called(1);
        verify(() => sender.deliver(any(), any())).called(1);
      },
    );

    // The second submit arrives while the first's local write is still
    // held, not in the same turn as the first.
    late Completer<_Created> heldCreate;
    blocTest<CreateEventBloc, CreateEventState>(
      'a second submit sent after the first reaches Submitting is dropped',
      build: () {
        heldCreate = Completer<_Created>();
        when(() => repo.create(any())).thenAnswer((invocation) {
          answerCreate(_draftOf(invocation));
          return heldCreate.future;
        });
        return build();
      },
      act: (bloc) async {
        bloc.add(const CreateEventSubmitted(_draft));
        await bloc.stream.firstWhere((s) => s is CreateEventSubmitting);
        bloc.add(const CreateEventSubmitted(_draft));
        await pumpEventQueue();
        heldCreate.complete(created.first);
        await pumpEventQueue();
      },
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        verify(() => repo.create(any())).called(1);
        verify(() => sender.deliver(any(), any())).called(1);
      },
    );
  });

  // The form opened from a parked create: the bloc starts out keeping it,
  // as it keeps one its own send left parked.
  group('reopened on a parked create (#590)', () {
    const parked = ParkedEventCreate(
      syncQueueId: 'q0',
      localId: 'ev_local_0',
      draft: _draft,
      refusal: SyncRefusal(status: 404, inviteeId: 'u2'),
    );

    CreateEventBloc reopen([ParkedEventCreate reopened = parked]) =>
        CreateEventBloc(
          repository: repo,
          sender: sender,
          logger: logger,
          analytics: analytics.recorder,
          reopened: reopened,
        );

    test('starts with nothing submitted', () {
      final bloc = reopen();
      addTearDown(bloc.close);

      expect(bloc.state, const CreateEventInitial());
      verifyNever(anyReplace);
    });

    blocTest<CreateEventBloc, CreateEventState>(
      'a submit replaces the parked create, and is counted',
      build: reopen,
      act: (bloc) => bloc.add(const CreateEventSubmitted(_edited)),
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        verify(replace('q0', 'ev_local_0', _edited)).called(1);
        verifyNever(() => repo.create(any()));
        expect(analytics.recorded, hasLength(1));
      },
    );

    // Its first send left it queued, which counted it (#976), and a later one
    // was refused. It is still the one event.
    blocTest<CreateEventBloc, CreateEventState>(
      'one counted already is not counted again, however often it is refused',
      setUp: () => stubDeliveries([
        _unknownInvitee('u1'),
        const SyncDelivered(eventId: 'ev_server'),
      ]),
      build: () => reopen(
        const ParkedEventCreate(
          syncQueueId: 'q0',
          localId: 'ev_local_0',
          draft: _draft,
          refusal: SyncRefusal(status: 404, inviteeId: 'u2'),
          counted: true,
        ),
      ),
      act: (bloc) async {
        await refuse(bloc, _edited);
        bloc.add(const CreateEventSubmitted(_noInvitees));
      },
      skip: 3,
      expect: () => const [
        CreateEventSuccess(eventId: 'ev_server', sync: CreateEventSync.synced),
      ],
      verify: (_) {
        // Kept with each op, for a form opened on it later.
        verifyInOrder([
          replace('q0', 'ev_local_0', _edited, counted: true),
          replace('q1', 'ev_local_1', _noInvitees, counted: true),
        ]);
        expect(analytics.recorded, isEmpty);
      },
    );

    blocTest<CreateEventBloc, CreateEventState>(
      'one sent or changed elsewhere since stands, and nothing is created',
      setUp: () => when(anyReplace).thenAnswer(
        (_) async =>
            const EventCreateStands(eventId: 'ev_local_0', synced: false),
      ),
      build: reopen,
      act: (bloc) => bloc.add(const CreateEventSubmitted(_edited)),
      expect: () => const [
        CreateEventSubmitting(),
        CreateEventSuccess(
          eventId: 'ev_local_0',
          sync: CreateEventSync.queued,
          earlierStands: true,
        ),
      ],
      verify: (_) {
        verifyNever(() => repo.create(any()));
        expect(analytics.recorded, isEmpty);
      },
    );
  });
}
