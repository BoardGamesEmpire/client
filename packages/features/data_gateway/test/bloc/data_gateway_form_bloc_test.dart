import 'dart:async';

import 'package:bge_test_support/access.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:data_gateway/data_gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_data_gateway_remote.dart';

void main() {
  late FakeDataGatewayRemote remote;
  late FakeCallerAccessRepository access;

  final bgg = gateway(
    'dg_1',
    name: 'BGG',
    description: 'The BGG bridge',
    connectionUrl: 'bgg.internal',
  );

  const input = DataGatewayInput(
    name: 'BGG',
    connectionUrl: 'bgg.internal',
    connectionPort: 50051,
    description: 'The BGG bridge',
  );

  /// A caller who may do anything to a DataGateway.
  final everything = FakeCallerAccessRepository.dataGateway(
    create: AccessExtent.all,
    read: AccessExtent.all,
    update: AccessExtent.all,
    delete: AccessExtent.all,
  );

  setUp(() {
    remote = FakeDataGatewayRemote();
    access = FakeCallerAccessRepository(everything);
  });

  DataGatewayFormBloc creating() =>
      DataGatewayFormBloc(remote: remote, access: access);

  DataGatewayFormBloc editing(String id) =>
      DataGatewayFormBloc(remote: remote, access: access, editingId: id);

  group('adding', () {
    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'opens an empty form',
      build: creating,
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'creates the DataGateway and reports the connect the server tried',
      setUp: () => remote.onCreate = (_) async => changed(
        bgg,
        attempted: DataGatewayConnectionAction.connect,
        succeeded: false,
      ),
      build: creating,
      act: (bloc) => bloc
        ..add(const DataGatewayFormStarted())
        ..add(const DataGatewayFormSubmitted(input)),
      skip: 1,
      expect: () => [
        const DataGatewayFormEditing(
          submitting: true,
          maySave: true,
          accessKnown: true,
        ),
        DataGatewayFormSaved(
          result: changed(
            bgg,
            attempted: DataGatewayConnectionAction.connect,
            succeeded: false,
          ),
          created: true,
        ),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a name already in use is said so, on the form',
      setUp: () => remote.onCreate = (_) async =>
          throw const DataGatewayNameInUseException('taken', statusCode: 409),
      build: creating,
      act: (bloc) => bloc
        ..add(const DataGatewayFormStarted())
        ..add(const DataGatewayFormSubmitted(input)),
      skip: 2,
      expect: () => [
        const DataGatewayFormEditing(
          maySave: true,
          accessKnown: true,
          failure: DataGatewayFormFailure.nameInUse,
        ),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'any other failure keeps the form and says the save failed',
      setUp: () => remote.onCreate = (_) async => throw serverError(),
      build: creating,
      act: (bloc) => bloc
        ..add(const DataGatewayFormStarted())
        ..add(const DataGatewayFormSubmitted(input)),
      skip: 2,
      expect: () => [
        const DataGatewayFormEditing(
          maySave: true,
          accessKnown: true,
          failure: DataGatewayFormFailure.failed,
        ),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'ignores a second submit while one is in flight',
      setUp: () {
        final pending = Completer<DataGatewayChangeResult>();
        remote.onCreate = (_) => pending.future;
      },
      build: creating,
      act: (bloc) async {
        bloc
          ..add(const DataGatewayFormStarted())
          ..add(const DataGatewayFormSubmitted(input))
          ..add(const DataGatewayFormSubmitted(input));
        await pumpEventQueue();
      },
      verify: (_) => expect(remote.calls, ['create(BGG)']),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'editing the form retires a failure it showed',
      setUp: () => remote.onCreate = (_) async => throw serverError(),
      build: creating,
      act: (bloc) async {
        bloc
          ..add(const DataGatewayFormStarted())
          ..add(const DataGatewayFormSubmitted(input));
        await pumpEventQueue();
        bloc.add(const DataGatewayFormFailureCleared());
      },
      skip: 3,
      expect: () => [
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
      ],
    );
  });

  group('editing', () {
    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'reads the row afresh and opens the form on it',
      setUp: () => remote.onFetchOne = (_) async => bgg,
      build: () => editing('dg_1'),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [
        const DataGatewayFormLoading(),
        DataGatewayFormEditing(original: bgg, maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'sends only the fields that changed (#41)',
      setUp: () {
        remote
          ..onFetchOne = ((_) async => bgg)
          ..onUpdate = (_, changes) async {
            // A mismatch throws into the bloc, which reports a failed save
            // rather than the saved state below.
            expect(changes, const DataGatewayChanges(connectionPort: 50060));
            return changed(bgg.copyWith(connectionPort: 50060));
          };
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        bloc.add(
          DataGatewayFormSubmitted(input.copyWith(connectionPort: 50060)),
        );
      },
      skip: 3,
      expect: () => [
        DataGatewayFormSaved(
          result: changed(bgg.copyWith(connectionPort: 50060)),
          created: false,
        ),
      ],
      verify: (_) => expect(remote.calls, ['fetchOne(dg_1)', 'update(dg_1)']),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'emptying the description is a change that clears it',
      setUp: () {
        remote
          ..onFetchOne = ((_) async => bgg)
          ..onUpdate = (_, changes) async {
            // A mismatch throws into the bloc, which reports a failed save
            // rather than the saved state below.
            expect(changes, const DataGatewayChanges(description: ''));
            return changed(bgg.copyWith(description: null));
          };
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        bloc.add(DataGatewayFormSubmitted(input.copyWith(description: null)));
      },
      skip: 3,
      expect: () => [
        DataGatewayFormSaved(
          result: changed(bgg.copyWith(description: null)),
          created: false,
        ),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      "can't be saved with nothing changed, and sends nothing (#41)",
      setUp: () => remote.onFetchOne = (_) async => bgg,
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        bloc.add(const DataGatewayFormSubmitted(input));
      },
      skip: 2,
      expect: () => [
        DataGatewayFormEditing(
          original: bgg,
          maySave: true,
          accessKnown: true,
          failure: DataGatewayFormFailure.nothingChanged,
        ),
      ],
      verify: (_) => expect(remote.calls, ['fetchOne(dg_1)']),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a row deleted meanwhile is said so',
      setUp: () {
        remote
          ..onFetchOne = ((_) async => bgg)
          ..onUpdate = (_, _) async =>
              throw const DataGatewayNotFoundException('gone', statusCode: 404);
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        bloc.add(DataGatewayFormSubmitted(input.copyWith(name: 'BGG 2')));
      },
      skip: 3,
      expect: () => [
        DataGatewayFormEditing(
          original: bgg,
          maySave: true,
          accessKnown: true,
          failure: DataGatewayFormFailure.gone,
        ),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a row that does not exist opens as missing',
      setUp: () =>
          remote.onFetchOne = (_) async =>
              throw const DataGatewayNotFoundException('gone', statusCode: 404),
      build: () => editing('dg_404'),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormMissing(),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a failed read offers a retry',
      setUp: () => remote.onFetchOne = (_) async => throw unreachable(),
      build: () => editing('dg_1'),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormLoadFailed(),
      ],
    );
  });

  group("a plugin's DataGateway (#962)", () {
    final plugin = pluginGateway(
      'dg_1',
      name: 'Steam',
      description: 'The Steam catalogue',
    );

    DataGatewayFormEditing open({
      bool submitting = false,
      DataGatewayFormFailure? failure,
    }) => DataGatewayFormEditing(
      original: plugin,
      submitting: submitting,
      maySave: true,
      accessKnown: true,
      failure: failure,
    );

    Future<void> submitDetails(
      DataGatewayFormBloc bloc, {
      required String name,
    }) async {
      bloc.add(const DataGatewayFormStarted());
      await pumpEventQueue();
      bloc.add(
        DataGatewayFormDetailsSubmitted(
          name: name,
          description: 'The Steam catalogue',
        ),
      );
    }

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'sends the changed name alone',
      setUp: () => remote
        ..onFetchOne = ((_) async => plugin)
        ..onUpdate = (_, changes) async {
          expect(changes, const DataGatewayChanges(name: 'Steam 2'));
          return changed(plugin);
        },
      build: () => editing('dg_1'),
      act: (bloc) => submitDetails(bloc, name: 'Steam 2'),
      skip: 2,
      expect: () => [
        open(submitting: true),
        DataGatewayFormSaved(result: changed(plugin), created: false),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'sends nothing when nothing changed',
      setUp: () => remote.onFetchOne = (_) async => plugin,
      build: () => editing('dg_1'),
      act: (bloc) => submitDetails(bloc, name: 'Steam'),
      skip: 2,
      expect: () => [open(failure: DataGatewayFormFailure.nothingChanged)],
      verify: (_) => expect(remote.calls, ['fetchOne(dg_1)']),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a save with no answer reads as saved when the row holds the name (#566)',
      setUp: () {
        var reads = 0;
        remote
          ..onFetchOne = ((_) async =>
              reads++ == 0 ? plugin : plugin.copyWith(name: 'Steam 2'))
          ..onUpdate = (_, _) async => throw unreachable();
      },
      build: () => editing('dg_1'),
      act: (bloc) => submitDetails(bloc, name: 'Steam 2'),
      skip: 3,
      expect: () => [
        DataGatewayFormSaved(
          result: DataGatewayChangeResult(
            dataGateway: plugin.copyWith(name: 'Steam 2'),
          ),
          created: false,
        ),
      ],
    );

    test("a lost add isn't found in a plugin's row of the same name", () async {
      // Given the auth type an add sends, so that only its plugin tells the
      // row apart from the one the add made.
      final sameName = pluginGateway(
        'dg_2',
        name: 'BGG',
      ).copyWith(authType: DataGatewayAuthType.none);
      remote
        ..onCreate = ((_) async => throw unreachable())
        ..listing([sameName, bgg]);
      final bloc = creating();
      addTearDown(bloc.close);

      bloc.add(const DataGatewayFormStarted());
      await pumpEventQueue();
      bloc.add(const DataGatewayFormSubmitted(input));
      await pumpEventQueue();

      expect(
        bloc.state,
        DataGatewayFormSaved(
          result: DataGatewayChangeResult(dataGateway: bgg),
          created: true,
        ),
      );
    });
  });

  group('a save with no answer (#566)', () {
    const noAnswers = <int?>[null, 502, 503, 504];

    DataGatewayTransientException noAnswer([int? status]) =>
        DataGatewayTransientException('no answer', statusCode: status);

    /// Opens an add and submits [input], returning the states after the
    /// form opened.
    Future<List<DataGatewayFormState>> add() async {
      final bloc = creating();
      addTearDown(bloc.close);
      final states = <DataGatewayFormState>[];
      final sub = bloc.stream.listen(states.add);
      addTearDown(sub.cancel);
      bloc.add(const DataGatewayFormStarted());
      await pumpEventQueue();
      states.clear();
      bloc.add(const DataGatewayFormSubmitted(input));
      await pumpEventQueue();
      return states;
    }

    /// Opens an edit of [bgg] whose first read answers [bgg] and whose
    /// second, after the save, runs [reread]; then submits a new port.
    Future<List<DataGatewayFormState>> edit(
      Future<DataGateway> Function() reread,
    ) async {
      var reads = 0;
      remote.onFetchOne = (_) => reads++ == 0 ? Future.value(bgg) : reread();
      final bloc = editing('dg_1');
      addTearDown(bloc.close);
      final states = <DataGatewayFormState>[];
      final sub = bloc.stream.listen(states.add);
      addTearDown(sub.cancel);
      bloc.add(const DataGatewayFormStarted());
      await pumpEventQueue();
      states.clear();
      bloc.add(DataGatewayFormSubmitted(input.copyWith(connectionPort: 50060)));
      await pumpEventQueue();
      return states;
    }

    DataGatewayFormEditing unsaved(
      DataGatewayFormFailure failure, {
      DataGateway? original,
    }) => DataGatewayFormEditing(
      original: original,
      maySave: true,
      accessKnown: true,
      failure: failure,
    );

    test(
      'an add with no answer that the server kept reads as saved (#566)',
      () async {
        for (final status in noAnswers) {
          remote
            ..calls.clear()
            ..onCreate = ((_) async => throw noAnswer(status))
            ..listing([bgg]);

          final states = await add();

          expect(states.last, isA<DataGatewayFormSaved>(), reason: '$status');
          final saved = states.last as DataGatewayFormSaved;
          expect(saved.created, isTrue, reason: '$status');
          expect(saved.result.dataGateway, bgg, reason: '$status');
          expect(saved.result.connectionAttempt, isNull, reason: '$status');
          expect(
            states.whereType<DataGatewayFormEditing>().every(
              (s) => s.submitting,
            ),
            isTrue,
            reason: 'stays submitting while it reads again: $status',
          );
          expect(remote.calls, ['create(BGG)', 'fetchPage(1, 100)']);
        }
      },
    );

    test('an add with no answer is found past the first page', () async {
      remote
        ..onCreate = ((_) async => throw noAnswer(504))
        ..onFetchPage = (page, _) async => page == 1
            ? pageOf(
                [gateway('dg_9', name: 'Other')],
                hasMore: true,
                totalPages: 2,
              )
            : pageOf([bgg], page: 2, totalPages: 2);

      final states = await add();

      expect(
        states.last,
        DataGatewayFormSaved(
          result: DataGatewayChangeResult(dataGateway: bgg),
          created: true,
        ),
      );
      expect(remote.calls, [
        'create(BGG)',
        'fetchPage(1, 100)',
        'fetchPage(2, 100)',
      ]);
    });

    test('another data gateway with the name is not this add', () async {
      final others = [
        bgg.copyWith(id: 'dg_2', connectionUrl: 'other.internal'),
        bgg.copyWith(id: 'dg_2', connectionPort: 50052),
        bgg.copyWith(id: 'dg_2', description: "Someone else's"),
        bgg.copyWith(id: 'dg_2', description: null),
        // An add sends the None auth type, so a row with credentials
        // was there before it.
        bgg.copyWith(id: 'dg_2', authType: DataGatewayAuthType.bearer),
        bgg.copyWith(id: 'dg_2', authType: DataGatewayAuthType.mutualTls),
      ];
      for (final other in others) {
        remote
          ..onCreate = ((_) async => throw noAnswer())
          ..listing([other]);

        final states = await add();

        expect(
          states.last,
          unsaved(DataGatewayFormFailure.unconfirmed),
          reason: '$other',
        );
      }
    });

    test("a page walk stops after the envelope's last page", () async {
      remote
        ..onCreate = ((_) async => throw noAnswer())
        ..onFetchPage = (page, _) async => pageOf(
          [gateway('dg_$page')],
          page: page,
          hasMore: true,
          totalPages: 3,
        );

      final states = await add();

      expect(states.last, unsaved(DataGatewayFormFailure.unconfirmed));
      expect(
        remote.calls.where((c) => c.startsWith('fetchPage')),
        hasLength(3),
      );
    });

    test("a page walk stops at the list read's page bound", () async {
      remote
        ..onCreate = ((_) async => throw noAnswer())
        ..onFetchPage = (page, _) async => pageOf(
          [gateway('dg_$page')],
          page: page,
          hasMore: true,
          totalPages: 1000,
        );

      final states = await add();

      expect(states.last, unsaved(DataGatewayFormFailure.unconfirmed));
      expect(
        remote.calls.where((c) => c.startsWith('fetchPage')),
        hasLength(dataGatewayListMaxPages),
      );
    });

    test('a 500 is an answer: failed, and nothing is read again', () async {
      remote.onCreate = (_) async => throw noAnswer(500);

      final states = await add();

      expect(states.last, unsaved(DataGatewayFormFailure.failed));
      expect(remote.calls, ['create(BGG)']);
    });

    test('an edit with no answer reads as saved when the row holds what was '
        'sent', () async {
      for (final status in noAnswers) {
        remote.onUpdate = (_, _) async => throw noAnswer(status);

        final row = bgg.copyWith(
          connectionPort: 50060,
          description: 'Changed by someone else',
        );
        final states = await edit(() async => row);

        expect(
          states.last,
          DataGatewayFormSaved(
            result: DataGatewayChangeResult(dataGateway: row),
            created: false,
          ),
          reason: '$status',
        );
      }
    });

    group('a save answered 2xx with a body it cannot read', () {
      // Permanent where the body doesn't parse, transient where decoding it
      // never ran.
      const unreadable = <DataGatewayRemoteException>[
        DataGatewayPermanentException('unreadable', statusCode: 201),
        DataGatewayPermanentException('unreadable', statusCode: 200),
        DataGatewayTransientException('not decoded', statusCode: 200),
      ];

      test('is saved when the server has the add', () async {
        for (final failure in unreadable) {
          remote
            ..calls.clear()
            ..onCreate = ((_) async => throw failure)
            ..listing([bgg]);

          final states = await add();

          expect(
            states.last,
            DataGatewayFormSaved(
              result: DataGatewayChangeResult(dataGateway: bgg),
              created: true,
            ),
            reason: '$failure',
          );
          expect(remote.calls, ['create(BGG)', 'fetchPage(1, 100)']);
        }
      });

      test('is saved when the row holds the edit', () async {
        final row = bgg.copyWith(connectionPort: 50060);
        for (final failure in unreadable) {
          remote.onUpdate = (_, _) async => throw failure;

          final states = await edit(() async => row);

          expect(
            states.last,
            DataGatewayFormSaved(
              result: DataGatewayChangeResult(dataGateway: row),
              created: false,
            ),
            reason: '$failure',
          );
        }
      });

      test('is unconfirmed, not failed, when reading again fails', () async {
        for (final failure in unreadable) {
          remote
            ..onCreate = ((_) async => throw failure)
            ..onFetchPage = ((_, _) async => throw unreachable());

          final states = await add();

          expect(
            states.last,
            unsaved(DataGatewayFormFailure.unconfirmed),
            reason: '$failure',
          );
        }
      });
    });

    test('a refusal is an answer: failed, and nothing is read again', () async {
      remote.onCreate = (_) async =>
          throw const DataGatewayPermanentException('refused', statusCode: 422);

      final states = await add();

      expect(states.last, unsaved(DataGatewayFormFailure.failed));
      expect(remote.calls, ['create(BGG)']);
    });

    test('an edit with no answer is unconfirmed when the row holds the old '
        'value', () async {
      remote.onUpdate = (_, _) async => throw noAnswer(503);

      final states = await edit(() async => bgg);

      expect(
        states.last,
        unsaved(DataGatewayFormFailure.unconfirmed, original: bgg),
      );
    });

    test('an edit with no answer is gone when the row is', () async {
      remote.onUpdate = (_, _) async => throw noAnswer();

      final states = await edit(
        () async =>
            throw const DataGatewayNotFoundException('gone', statusCode: 404),
      );

      expect(states.last, unsaved(DataGatewayFormFailure.gone, original: bgg));
    });

    test('a re-read that fails leaves the save unconfirmed, and it can be '
        'sent again', () async {
      remote
        ..onCreate = ((_) async => throw noAnswer(502))
        ..onFetchPage = ((_, _) async => throw unreachable());

      final states = await add();

      final last = states.last as DataGatewayFormEditing;
      expect(last.failure, DataGatewayFormFailure.unconfirmed);
      expect(last.submitting, isFalse);
      expect(last.maySave, isTrue);
    });

    test('a refused re-read of an add asks access again, and the save stays '
        'unconfirmed', () async {
      remote
        ..onCreate = ((_) async => throw noAnswer())
        ..onFetchPage = ((_, _) async => throw forbidden());

      final states = await add();

      expect(states.last, unsaved(DataGatewayFormFailure.unconfirmed));
      expect(access.refreshCount, 1);
    });

    test('a refused re-read of an edit asks access again, and the save stays '
        'unconfirmed', () async {
      remote.onUpdate = (_, _) async => throw noAnswer();

      final states = await edit(() async => throw forbidden());

      expect(
        states.last,
        unsaved(DataGatewayFormFailure.unconfirmed, original: bgg),
      );
      expect(access.refreshCount, 1);
    });

    group('access falls while the re-read is out', () {
      /// Opens the form, submits, and holds the re-read on [reread] until
      /// access has fallen to read only. Returns the states after the submit.
      Future<List<DataGatewayFormState>> fallDuringReread({
        required bool editingRow,
        required Completer<void> reread,
        required List<DataGateway> found,
      }) async {
        final readOnly = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
        );
        remote.calls.clear();
        if (editingRow) {
          var reads = 0;
          remote
            ..onUpdate = ((_, _) async => throw noAnswer())
            ..onFetchOne = ((_) async {
              if (reads++ == 0) return bgg;
              await reread.future;
              return found.isEmpty ? bgg : found.single;
            });
        } else {
          remote
            ..onCreate = ((_) async => throw noAnswer())
            ..onFetchPage = ((_, _) async {
              await reread.future;
              return pageOf(found);
            });
        }
        final bloc = editingRow ? editing('dg_1') : creating();
        addTearDown(bloc.close);
        final states = <DataGatewayFormState>[];
        final sub = bloc.stream.listen(states.add);
        addTearDown(sub.cancel);
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        states.clear();
        bloc.add(
          DataGatewayFormSubmitted(
            editingRow ? input.copyWith(connectionPort: 50060) : input,
          ),
        );
        await pumpEventQueue();
        access.current = readOnly;
        await pumpEventQueue();
        reread.complete();
        await pumpEventQueue();
        return states;
      }

      // Not access-denied, as other failed adds are: the add may be on the
      // server, and the user is still sent to the list to check.
      test('an add that is not found stays unconfirmed, with the save '
          'withdrawn', () async {
        final states = await fallDuringReread(
          editingRow: false,
          reread: Completer<void>(),
          found: [],
        );

        expect(
          states.last,
          const DataGatewayFormEditing(
            accessKnown: true,
            failure: DataGatewayFormFailure.unconfirmed,
          ),
        );
      });

      test('a later change of access that still refuses create keeps an '
          "unconfirmed add's message", () async {
        final states = await fallDuringReread(
          editingRow: false,
          reread: Completer<void>(),
          found: [],
        );
        access.current = FakeCallerAccessRepository.dataGateway();
        await pumpEventQueue();

        expect(
          states.last,
          const DataGatewayFormEditing(
            accessKnown: true,
            failure: DataGatewayFormFailure.unconfirmed,
          ),
        );
      });

      test('an add that is found is still saved: a save in flight answers for '
          'itself', () async {
        final states = await fallDuringReread(
          editingRow: false,
          reread: Completer<void>(),
          found: [bgg],
        );

        expect(
          states.last,
          DataGatewayFormSaved(
            result: DataGatewayChangeResult(dataGateway: bgg),
            created: true,
          ),
        );
      });

      test('an edit that is not confirmed no longer offers the save', () async {
        final states = await fallDuringReread(
          editingRow: true,
          reread: Completer<void>(),
          found: [],
        );

        expect(
          states.last,
          DataGatewayFormEditing(
            original: bgg,
            accessKnown: true,
            failure: DataGatewayFormFailure.unconfirmed,
          ),
        );
      });

      test('an edit that is found is still saved', () async {
        final row = bgg.copyWith(connectionPort: 50060);
        final states = await fallDuringReread(
          editingRow: true,
          reread: Completer<void>(),
          found: [row],
        );

        expect(
          states.last,
          DataGatewayFormSaved(
            result: DataGatewayChangeResult(dataGateway: row),
            created: false,
          ),
        );
      });
    });
  });

  group('what the caller may do (#456)', () {
    late Completer<DataGatewayChangeResult> pending;

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      "an edit's read that succeeds while access is unknown asks access "
      'again',
      // The first ask failed with the server up, and nothing else would ask
      // again until a rehydrate trigger.
      setUp: () {
        remote.onFetchOne = (_) async => bgg;
        access.current = const CallerAccess.unknown();
      },
      build: () => editing('dg_1'),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      skip: 1,
      expect: () => [DataGatewayFormEditing(original: bgg)],
      verify: (_) => expect(access.refreshCount, 1),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      "an edit's read that succeeds while access is known asks nothing",
      setUp: () => remote.onFetchOne = (_) async => bgg,
      build: () => editing('dg_1'),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      skip: 1,
      expect: () => [
        DataGatewayFormEditing(original: bgg, maySave: true, accessKnown: true),
      ],
      verify: (_) => expect(access.refreshCount, 0),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an add with create offers the save',
      setUp: () => access.current = FakeCallerAccessRepository.dataGateway(
        create: AccessExtent.some,
      ),
      build: creating,
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an add while access is unknown shows read-only fields, then opens '
      'when create arrives',
      setUp: () => access.current = const CallerAccess.unknown(),
      build: creating,
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          create: AccessExtent.all,
        );
      },
      expect: () => [
        isA<DataGatewayFormEditing>()
            .having((s) => s.maySave, 'maySave', isFalse)
            .having((s) => s.accessKnown, 'accessKnown', isFalse),
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an add without a session to ask shows read-only fields, and reads as '
      'unknown',
      build: () => DataGatewayFormBloc(remote: remote),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [const DataGatewayFormEditing()],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an edit while access is unknown opens read-only and reads as unknown, '
      'then says why once access answers without update',
      setUp: () {
        access.current = const CallerAccess.unknown();
        remote.onFetchOne = (_) async => bgg;
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          create: AccessExtent.all,
          read: AccessExtent.all,
        );
      },
      expect: () => [
        const DataGatewayFormLoading(),
        isA<DataGatewayFormEditing>()
            .having((s) => s.original, 'original', bgg)
            .having((s) => s.maySave, 'maySave', isFalse)
            .having((s) => s.accessKnown, 'accessKnown', isFalse),
        DataGatewayFormEditing(original: bgg, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an add without create is denied, and opens if create arrives',
      setUp: () => access.current = FakeCallerAccessRepository.dataGateway(
        read: AccessExtent.all,
        update: AccessExtent.all,
      ),
      build: creating,
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = everything;
      },
      expect: () => [
        const DataGatewayFormDenied(),
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an open add closes as access-denied when create falls',
      build: creating,
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
        );
      },
      expect: () => [
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
        const DataGatewayFormDenied(),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an edit offers the save on update, not on create',
      setUp: () {
        access.current = FakeCallerAccessRepository.dataGateway(
          create: AccessExtent.all,
          read: AccessExtent.all,
        );
        remote.onFetchOne = (_) async => bgg;
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
          update: AccessExtent.some,
        );
      },
      expect: () => [
        const DataGatewayFormLoading(),
        DataGatewayFormEditing(original: bgg, accessKnown: true),
        DataGatewayFormEditing(original: bgg, maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an open edit stops offering the save when update falls',
      setUp: () => remote.onFetchOne = (_) async => bgg,
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          create: AccessExtent.all,
          read: AccessExtent.all,
          delete: AccessExtent.all,
        );
      },
      expect: () => [
        const DataGatewayFormLoading(),
        DataGatewayFormEditing(original: bgg, maySave: true, accessKnown: true),
        DataGatewayFormEditing(original: bgg, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a refused read opens as access-denied, and asks access again',
      setUp: () => remote.onFetchOne = (_) async => throw forbidden(),
      build: () => editing('dg_1'),
      act: (bloc) => bloc.add(const DataGatewayFormStarted()),
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormDenied(),
      ],
      verify: (_) => expect(access.refreshCount, 1),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a refused read reads again once a changed answer allows read',
      setUp: () {
        access = FakeCallerAccessRepository();
        remote.onFetchOne = (_) async => throw forbidden();
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        remote.onFetchOne = (_) async => bgg;
        access.current = everything;
      },
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormDenied(),
        const DataGatewayFormLoading(),
        DataGatewayFormEditing(original: bgg, maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a refused read stays denied while a changed answer still refuses read',
      setUp: () {
        access = FakeCallerAccessRepository();
        remote.onFetchOne = (_) async => throw forbidden();
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          update: AccessExtent.all,
        );
      },
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormDenied(),
      ],
      verify: (_) => expect(remote.calls, ['fetchOne(dg_1)']),
    );

    late Completer<DataGateway> refusal;

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a refused read reads again when an answer that allows read landed '
      'while it was out',
      setUp: () {
        access = FakeCallerAccessRepository();
        refusal = Completer();
        remote.onFetchOne = (_) => refusal.future;
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        // The ask the refusal sets off finds this same answer, so it never
        // says anything changed.
        access.current = everything;
        await pumpEventQueue();
        remote.onFetchOne = (_) async => bgg;
        refusal.completeError(forbidden());
      },
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormDenied(),
        const DataGatewayFormLoading(),
        DataGatewayFormEditing(original: bgg, maySave: true, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a refused read reads again only once for the answer that landed while '
      'it was out',
      setUp: () {
        access = FakeCallerAccessRepository();
        refusal = Completer();
        remote.onFetchOne = (_) => refusal.future;
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        access.current = everything;
        await pumpEventQueue();
        remote.onFetchOne = (_) async => throw forbidden();
        refusal.completeError(forbidden());
      },
      expect: () => [
        const DataGatewayFormLoading(),
        const DataGatewayFormDenied(),
        const DataGatewayFormLoading(),
        const DataGatewayFormDenied(),
      ],
      verify: (_) => expect(remote.calls, ['fetchOne(dg_1)', 'fetchOne(dg_1)']),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a refused save asks access again',
      setUp: () {
        remote
          ..onFetchOne = ((_) async => bgg)
          ..onUpdate = (_, _) async => throw forbidden();
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        bloc.add(DataGatewayFormSubmitted(input.copyWith(name: 'BGG 2')));
        await pumpEventQueue();
        expect(access.refreshCount, 1);
        // What the ask found.
        access.current = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
        );
      },
      skip: 3,
      expect: () => [
        // Says why, and still offers the save: access still allows it.
        DataGatewayFormEditing(
          original: bgg,
          maySave: true,
          accessKnown: true,
          failure: DataGatewayFormFailure.refused,
        ),
        // Access now says no, so the save goes, and the form says why in its
        // place.
        DataGatewayFormEditing(original: bgg, accessKnown: true),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'a save in flight is not interrupted by an access change',
      setUp: () {
        pending = Completer<DataGatewayChangeResult>();
        remote.onCreate = (_) => pending.future;
      },
      build: creating,
      act: (bloc) async {
        bloc
          ..add(const DataGatewayFormStarted())
          ..add(const DataGatewayFormSubmitted(input));
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
        );
        await pumpEventQueue();
        pending.complete(changed(bgg));
        await pumpEventQueue();
      },
      expect: () => [
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
        const DataGatewayFormEditing(
          submitting: true,
          maySave: true,
          accessKnown: true,
        ),
        const DataGatewayFormEditing(submitting: true, accessKnown: true),
        DataGatewayFormSaved(result: changed(bgg), created: true),
      ],
      verify: (_) => expect(remote.calls, ['create(BGG)']),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an add whose create fell during its save shows access-denied if the '
      'save then fails, not the save again',
      setUp: () {
        pending = Completer<DataGatewayChangeResult>();
        remote.onCreate = (_) => pending.future;
      },
      build: creating,
      act: (bloc) async {
        bloc
          ..add(const DataGatewayFormStarted())
          ..add(const DataGatewayFormSubmitted(input));
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
        );
        await pumpEventQueue();
        pending.completeError(serverError());
        await pumpEventQueue();
      },
      skip: 3,
      expect: () => [const DataGatewayFormDenied()],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'an edit whose update fell during its save does not offer the save '
      'again if the save then fails',
      setUp: () {
        pending = Completer<DataGatewayChangeResult>();
        remote
          ..onFetchOne = ((_) async => bgg)
          ..onUpdate = ((_, _) => pending.future);
      },
      build: () => editing('dg_1'),
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        bloc.add(DataGatewayFormSubmitted(input.copyWith(name: 'BGG 2')));
        await pumpEventQueue();
        access.current = FakeCallerAccessRepository.dataGateway(
          read: AccessExtent.all,
        );
        await pumpEventQueue();
        pending.completeError(serverError());
        await pumpEventQueue();
      },
      skip: 3,
      expect: () => [
        DataGatewayFormEditing(
          original: bgg,
          submitting: true,
          accessKnown: true,
        ),
        DataGatewayFormEditing(
          original: bgg,
          accessKnown: true,
          failure: DataGatewayFormFailure.failed,
        ),
      ],
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'sends nothing while it does not offer the save',
      setUp: () => access.current = const CallerAccess.unknown(),
      build: creating,
      act: (bloc) => bloc
        ..add(const DataGatewayFormStarted())
        ..add(const DataGatewayFormSubmitted(input)),
      verify: (_) => expect(remote.calls, isEmpty),
    );

    blocTest<DataGatewayFormBloc, DataGatewayFormState>(
      'stops listening on close',
      build: creating,
      act: (bloc) async {
        bloc.add(const DataGatewayFormStarted());
        await pumpEventQueue();
        await bloc.close();
        access.current = const CallerAccess.unknown();
        await pumpEventQueue();
      },
      expect: () => [
        const DataGatewayFormEditing(maySave: true, accessKnown: true),
      ],
    );
  });
}
