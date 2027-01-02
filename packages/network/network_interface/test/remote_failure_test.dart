import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:test/test.dart';

void main() {
  group('remoteFailureKind', () {
    RemoteFailureKind kind(int? status, {bool transient = true}) =>
        remoteFailureKind(statusCode: status, transient: transient);

    test('follows the order its doc gives', () {
      // 1. A 2xx wins over everything, transient or not.
      expect(kind(200), RemoteFailureKind.unreadableSuccess);
      expect(kind(299), RemoteFailureKind.unreadableSuccess);
      expect(
        kind(204, transient: false),
        RemoteFailureKind.unreadableSuccess,
      );
      // 2. Not transient is refused, whatever the status.
      expect(kind(500, transient: false), RemoteFailureKind.refused);
      expect(kind(null, transient: false), RemoteFailureKind.refused);
      expect(kind(401, transient: false), RemoteFailureKind.refused);
      expect(kind(404, transient: false), RemoteFailureKind.refused);
      // 3. No status.
      expect(kind(null), RemoteFailureKind.noAnswer);
      // 4.
      expect(kind(401), RemoteFailureKind.sessionRejected);
      // 5.
      expect(kind(408), RemoteFailureKind.throttled);
      expect(kind(429), RemoteFailureKind.throttled);
      // 6.
      expect(kind(403), RemoteFailureKind.notTheApi);
      expect(kind(404), RemoteFailureKind.notTheApi);
      expect(kind(407), RemoteFailureKind.notTheApi);
      // 7.
      expect(kind(409), RemoteFailureKind.retryableConflict);
      // 8.
      expect(kind(100), RemoteFailureKind.noAnswer);
      expect(kind(199), RemoteFailureKind.noAnswer);
      expect(kind(300), RemoteFailureKind.noAnswer);
      expect(kind(302), RemoteFailureKind.noAnswer);
      expect(kind(399), RemoteFailureKind.noAnswer);
      // 9. The rest, 400 and 422 included.
      expect(kind(400), RemoteFailureKind.serverError);
      expect(kind(422), RemoteFailureKind.serverError);
      expect(kind(500), RemoteFailureKind.serverError);
      expect(kind(503), RemoteFailureKind.serverError);
      expect(kind(600), RemoteFailureKind.serverError);
    });
  });

  test("each family's transient variant at 429 is throttled, and its "
      'permanent at 422 is refused', () {
    final transient = <RemoteFailure>[
      const HouseholdRemoteTransientException('x', statusCode: 429),
      const EventRemoteTransientException('x', statusCode: 429),
      const GameCollectionRemoteTransientException('x', statusCode: 429),
      const CollectionSharingTransientException('x', statusCode: 429),
      const HomeLayoutTransientException('x', statusCode: 429),
    ];
    for (final failure in transient) {
      expect(failure.kind, RemoteFailureKind.throttled, reason: '$failure');
    }

    final permanent = <RemoteFailure>[
      const HouseholdRemotePermanentException('x', statusCode: 422),
      const EventRemotePermanentException('x', statusCode: 422),
      const GameCollectionRemotePermanentException('x', statusCode: 422),
      const CollectionSharingPermanentException('x', statusCode: 422),
      const HomeLayoutPermanentException('x', statusCode: 422),
    ];
    for (final failure in permanent) {
      expect(failure.kind, RemoteFailureKind.refused, reason: '$failure');
    }
  });

  test("a family's settling variant at 404 is refused, and at 200 "
      'unreadableSuccess', () {
    RemoteFailure household(int status) =>
        HouseholdNotFoundException('x', statusCode: status);
    RemoteFailure event(int status) =>
        EventRemoteNotFoundException('x', statusCode: status);
    RemoteFailure collection(int status) =>
        GameCollectionNotFoundException('x', statusCode: status);
    RemoteFailure sharing(int status) =>
        CollectionSharingNotMemberException('x', statusCode: status);

    for (final build in [household, event, collection, sharing]) {
      expect(build(404).kind, RemoteFailureKind.refused);
      expect(build(200).kind, RemoteFailureKind.unreadableSuccess);
    }
  });

  test('a changed home layout is refused, and carries its 409 and what the '
      'server holds', () {
    const current = VersionedHomeLayout(layout: null, version: 7);
    const failure = HomeLayoutChangedException(current);

    expect(failure.current, current);
    expect(failure.statusCode, 409);
    expect(failure.kind, RemoteFailureKind.refused);
    expect(const HomeLayoutChangedException(null).current, isNull);
  });

  test('a server with no home layout routes is not a refusal', () {
    const failure = HomeLayoutNotSupportedException('x');

    expect(failure.statusCode, 404);
    expect(failure.kind, RemoteFailureKind.notTheApi);
  });

  test('a failure carries the status it was built with', () {
    const RemoteFailure failure = HouseholdRemoteTransientException(
      'x',
      statusCode: 503,
    );
    expect(failure.statusCode, 503);
    expect(failure.kind, RemoteFailureKind.serverError);
  });
}
