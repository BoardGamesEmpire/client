import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/sync.dart';
import 'package:network_interface/network_interface.dart';
import 'package:sync_queue/sync_queue.dart';

/// What the drain makes of every remote failure (#727): one row per variant
/// and status. It was written against the drain's per-family reading and is
/// the oracle for the reading by kind that replaced it.

typedef _Build = Object Function(int? status);

/// Every final variant of the five families, built with the status the
/// remote builds it with, and the delivery that status draws.
final _variants = <_Variant, ({_Build build, int status, _Expect expect})>{
  _Variant.gameCollectionRemotePermanentException: (
    build: (s) => GameCollectionRemotePermanentException('x', statusCode: s),
    status: 400,
    expect: _Expect.parked,
  ),
  _Variant.gameCollectionNotFoundException: (
    build: (s) => GameCollectionNotFoundException('x', statusCode: s),
    status: 404,
    expect: _Expect.parked,
  ),
  _Variant.gameCollectionCopyNotFoundException: (
    build: (s) => GameCollectionCopyNotFoundException('x', statusCode: s),
    status: 404,
    expect: _Expect.parked,
  ),
  _Variant.gameCollectionAlreadyRemovedException: (
    build: (s) => GameCollectionAlreadyRemovedException('x', statusCode: s),
    status: 404,
    expect: _Expect.localFault,
  ),
  _Variant.collectionSharingPermanentException: (
    build: (s) => CollectionSharingPermanentException('x', statusCode: s),
    status: 400,
    expect: _Expect.parked,
  ),
  _Variant.collectionSharingNotMemberException: (
    build: (s) => CollectionSharingNotMemberException('x', statusCode: s),
    status: 404,
    expect: _Expect.localFault,
  ),
  _Variant.collectionSharingEntryNotFoundException: (
    build: (s) => CollectionSharingEntryNotFoundException('x', statusCode: s),
    status: 404,
    expect: _Expect.localFault,
  ),
  _Variant.collectionSharingNotExcludedException: (
    build: (s) => CollectionSharingNotExcludedException('x', statusCode: s),
    status: 404,
    expect: _Expect.localFault,
  ),
  _Variant.homeLayoutPermanentException: (
    build: (s) => HomeLayoutPermanentException('x', statusCode: s),
    status: 400,
    expect: _Expect.parked,
  ),
  _Variant.homeLayoutChangedException: (
    build: (s) => HomeLayoutChangedException(null, statusCode: s),
    status: 409,
    expect: _Expect.localFault,
  ),
  _Variant.homeLayoutNotSupportedException: (
    build: (s) => HomeLayoutNotSupportedException('x', statusCode: s),
    status: 404,
    expect: _Expect.notSupported,
  ),
  _Variant.householdRemotePermanentException: (
    build: (s) => HouseholdRemotePermanentException('x', statusCode: s),
    status: 400,
    expect: _Expect.parked,
  ),
  _Variant.householdNotFoundException: (
    build: (s) => HouseholdNotFoundException('x', statusCode: s),
    status: 404,
    expect: _Expect.localFault,
  ),
  _Variant.householdAlreadyLiveException: (
    build: (s) => HouseholdAlreadyLiveException('x', statusCode: s),
    status: 409,
    expect: _Expect.localFault,
  ),
  _Variant.eventCreateRefusedException: (
    build: (s) => EventCreateRefusedException('x', statusCode: s),
    status: 403,
    expect: _Expect.parked,
  ),
  _Variant.eventRemotePermanentException: (
    build: (s) => EventRemotePermanentException('x', statusCode: s),
    status: 400,
    expect: _Expect.parked,
  ),
  _Variant.eventRemoteForbiddenException: (
    build: (s) => EventRemoteForbiddenException('x', statusCode: s),
    status: 403,
    expect: _Expect.parked,
  ),
  _Variant.eventRemoteNotFoundException: (
    build: (s) => EventRemoteNotFoundException('x', statusCode: s),
    status: 404,
    expect: _Expect.parked,
  ),
  _Variant.eventWriteRefusedException: (
    build: (s) => EventWriteRefusedException('x', statusCode: s),
    status: 403,
    expect: _Expect.localFault,
  ),
  _Variant.eventWriteConflictException: (
    build: (s) => EventWriteConflictException('x', statusCode: s),
    status: 400,
    expect: _Expect.localFault,
  ),
};

final _transients = <_Variant, _Build>{
  _Variant.householdRemoteTransientException: (s) =>
      HouseholdRemoteTransientException('x', statusCode: s),
  _Variant.eventRemoteTransientException: (s) =>
      EventRemoteTransientException('x', statusCode: s),
  _Variant.gameCollectionRemoteTransientException: (s) =>
      GameCollectionRemoteTransientException('x', statusCode: s),
  _Variant.collectionSharingTransientException: (s) =>
      CollectionSharingTransientException('x', statusCode: s),
  _Variant.homeLayoutTransientException: (s) =>
      HomeLayoutTransientException('x', statusCode: s),
};

/// One value per final variant of the five families. The switches below
/// are exhaustive over each family's sealed base, so a new variant does not
/// compile until it has a value here, and the coverage test then wants it a
/// row.
enum _Variant {
  householdRemoteTransientException,
  householdRemotePermanentException,
  householdNotFoundException,
  householdAlreadyLiveException,
  eventRemoteNotFoundException,
  eventRemoteForbiddenException,
  eventCreateRefusedException,
  eventWriteRefusedException,
  eventWriteConflictException,
  eventRemotePermanentException,
  eventRemoteTransientException,
  gameCollectionRemoteTransientException,
  gameCollectionRemotePermanentException,
  gameCollectionNotFoundException,
  gameCollectionCopyNotFoundException,
  gameCollectionAlreadyRemovedException,
  collectionSharingTransientException,
  collectionSharingPermanentException,
  collectionSharingNotMemberException,
  collectionSharingEntryNotFoundException,
  collectionSharingNotExcludedException,
  homeLayoutTransientException,
  homeLayoutPermanentException,
  homeLayoutChangedException,
  homeLayoutNotSupportedException,
}

_Variant _householdVariant(HouseholdRemoteException error) => switch (error) {
  HouseholdRemoteTransientException() =>
    _Variant.householdRemoteTransientException,
  HouseholdRemotePermanentException() =>
    _Variant.householdRemotePermanentException,
  HouseholdNotFoundException() => _Variant.householdNotFoundException,
  HouseholdAlreadyLiveException() => _Variant.householdAlreadyLiveException,
};

_Variant _eventVariant(EventRemoteException error) => switch (error) {
  EventRemoteNotFoundException() => _Variant.eventRemoteNotFoundException,
  EventRemoteForbiddenException() => _Variant.eventRemoteForbiddenException,
  EventCreateRefusedException() => _Variant.eventCreateRefusedException,
  EventWriteRefusedException() => _Variant.eventWriteRefusedException,
  EventWriteConflictException() => _Variant.eventWriteConflictException,
  EventRemotePermanentException() => _Variant.eventRemotePermanentException,
  EventRemoteTransientException() => _Variant.eventRemoteTransientException,
};

_Variant _gameCollectionVariant(GameCollectionRemoteException error) =>
    switch (error) {
      GameCollectionRemoteTransientException() =>
        _Variant.gameCollectionRemoteTransientException,
      GameCollectionRemotePermanentException() =>
        _Variant.gameCollectionRemotePermanentException,
      GameCollectionNotFoundException() =>
        _Variant.gameCollectionNotFoundException,
      GameCollectionCopyNotFoundException() =>
        _Variant.gameCollectionCopyNotFoundException,
      GameCollectionAlreadyRemovedException() =>
        _Variant.gameCollectionAlreadyRemovedException,
    };

_Variant _collectionSharingVariant(CollectionSharingRemoteException error) =>
    switch (error) {
      CollectionSharingTransientException() =>
        _Variant.collectionSharingTransientException,
      CollectionSharingPermanentException() =>
        _Variant.collectionSharingPermanentException,
      CollectionSharingNotMemberException() =>
        _Variant.collectionSharingNotMemberException,
      CollectionSharingEntryNotFoundException() =>
        _Variant.collectionSharingEntryNotFoundException,
      CollectionSharingNotExcludedException() =>
        _Variant.collectionSharingNotExcludedException,
    };

_Variant _homeLayoutVariant(HomeLayoutRemoteException error) => switch (error) {
  HomeLayoutTransientException() => _Variant.homeLayoutTransientException,
  HomeLayoutPermanentException() => _Variant.homeLayoutPermanentException,
  HomeLayoutChangedException() => _Variant.homeLayoutChangedException,
  HomeLayoutNotSupportedException() => _Variant.homeLayoutNotSupportedException,
};

_Variant _variantOf(Object error) => switch (error) {
  HouseholdRemoteException() => _householdVariant(error),
  EventRemoteException() => _eventVariant(error),
  GameCollectionRemoteException() => _gameCollectionVariant(error),
  CollectionSharingRemoteException() => _collectionSharingVariant(error),
  HomeLayoutRemoteException() => _homeLayoutVariant(error),
  _ => throw ArgumentError.value(error, 'error', 'not a remote failure'),
};

enum _Expect { parked, localFault, notSupported }

void _expectFailed(Object error, SyncFailure failure) {
  final delivery = SyncOperationSenderImpl.judgeFailure(error);
  expect(delivery, isA<SyncFailed>());
  expect((delivery as SyncFailed).failure, failure);
  expect(delivery.error, same(error));
}

void _expectParked(Object error) {
  final delivery = SyncOperationSenderImpl.judgeFailure(error);
  expect(delivery, isA<SyncParked>());
  expect((delivery as SyncParked).error, same(error));
}

void main() {
  group('the tables cover every variant', () {
    test('each variant has a row, and each row builds its own variant', () {
      final rows = {..._variants.keys, ..._transients.keys};
      expect(rows, unorderedEquals(_Variant.values));
      for (final MapEntry(:key, :value) in _variants.entries) {
        expect(_variantOf(value.build(value.status)), key);
      }
      for (final MapEntry(:key, :value) in _transients.entries) {
        expect(_variantOf(value(null)), key);
      }
      expect(
        _variants.keys.toSet().intersection(_transients.keys.toSet()),
        isEmpty,
      );
    });
  });

  group('a permanent variant with no status is parked', () {
    final permanents = <_Variant>[
      _Variant.householdRemotePermanentException,
      _Variant.eventRemotePermanentException,
      _Variant.gameCollectionRemotePermanentException,
      _Variant.collectionSharingPermanentException,
      _Variant.homeLayoutPermanentException,
    ];
    for (final variant in permanents) {
      final error = _variants[variant]!.build(null);
      test('${error.runtimeType} at null', () {
        _expectParked(error);
      });
    }
  });

  group('a variant that settles or refuses', () {
    for (final row in _variants.values) {
      final error = row.build(row.status);
      test('${error.runtimeType} at ${row.status}', () {
        switch (row.expect) {
          case _Expect.parked:
            _expectParked(error);
          case _Expect.localFault:
            _expectFailed(error, SyncFailure.localFault);
          case _Expect.notSupported:
            _expectFailed(error, SyncFailure.notSupported);
        }
      });
    }
  });

  group('a 2xx the client could not read is counted, never parked', () {
    for (final row in _variants.values) {
      test('${row.build(200).runtimeType} at 200', () {
        _expectFailed(row.build(200), SyncFailure.localFault);
      });
    }
    for (final build in _transients.values) {
      final name = build(null).runtimeType;
      test('$name at 200', () {
        _expectFailed(build(200), SyncFailure.localFault);
      });
      test('$name at 299', () {
        _expectFailed(build(299), SyncFailure.localFault);
      });
    }
  });

  group('a transient variant reads its status', () {
    const unreachable = <int?>[null, 100, 302, 403, 404, 407, 408, 429];
    const serverError = <int>[400, 409, 422, 500, 503];
    for (final build in _transients.values) {
      final name = build(null).runtimeType;
      for (final status in unreachable) {
        test('$name at $status is unreachable', () {
          _expectFailed(build(status), SyncFailure.unreachable);
        });
      }
      test('$name at 401 is sessionRejected', () {
        _expectFailed(build(401), SyncFailure.sessionRejected);
      });
      for (final status in serverError) {
        test('$name at $status is serverError', () {
          _expectFailed(build(status), SyncFailure.serverError);
        });
      }
    }
  });

  group('what no remote raised', () {
    test('ArgumentError is invalidOp', () {
      _expectFailed(ArgumentError('x'), SyncFailure.invalidOp);
    });
    test('FormatException is invalidOp', () {
      _expectFailed(const FormatException('x'), SyncFailure.invalidOp);
    });
    test('StateError is localFault', () {
      _expectFailed(StateError('x'), SyncFailure.localFault);
    });
  });
}
