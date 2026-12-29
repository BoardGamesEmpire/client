import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_collection/src/people/user_collection_cubit.dart';
import 'package:game_collection/src/people/user_collection_state.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

import '../support/fake_user_collection_remote.dart';

/// Pins how another user's collection is read (#540): page by page, for the
/// user named, with the medium filter chosen. Nothing is kept past the cubit.
void main() {
  UserCollectionCubit cubit(FakeUserCollectionRemote remote, {int size = 2}) =>
      UserCollectionCubit(remote: remote, userId: 'user-9', pageSize: size);

  test('load asks page 1 for the user and shows the rows', () async {
    final remote = FakeUserCollectionRemote(
      (_) => userPage([userEntry('a'), userEntry('b')], total: 5, limit: 2),
    );
    final subject = cubit(remote);
    addTearDown(subject.close);

    await subject.load();

    expect(remote.requests, [
      (userId: 'user-9', page: 1, limit: 2, medium: null, favorite: null),
    ]);
    expect(subject.state.status, UserCollectionStatus.ready);
    expect(subject.state.rows, hasLength(2));
    expect(subject.state.total, 5);
    expect(subject.state.complete, isFalse);
  });

  test('loadMore asks the next page and appends', () async {
    final remote = FakeUserCollectionRemote(
      (request) => request.page == 1
          ? userPage([userEntry('a'), userEntry('b')], total: 3, limit: 2)
          : userPage([userEntry('c')], total: 3, limit: 2, page: 2),
    );
    final subject = cubit(remote);
    addTearDown(subject.close);
    await subject.load();

    await subject.loadMore();

    expect(remote.requests.last.page, 2);
    expect(subject.state.rows.map((row) => row.snapshot.entry.id), [
      'gc-a',
      'gc-b',
      'gc-c',
    ]);
    expect(subject.state.complete, isTrue);
    expect(subject.state.moreStatus, UserCollectionMore.idle);
  });

  test('a row a later page repeats is shown once', () async {
    // An edit at the front of the live list pushes b onto page 2 as well.
    final remote = FakeUserCollectionRemote(
      (request) => request.page == 1
          ? userPage([userEntry('a'), userEntry('b')], total: 5, limit: 2)
          : request.page == 2
          ? userPage(
              [userEntry('b'), userEntry('c')],
              total: 5,
              limit: 2,
              page: 2,
            )
          : userPage([userEntry('d')], total: 5, limit: 2, page: 3),
    );
    final subject = cubit(remote);
    addTearDown(subject.close);
    await subject.load();

    await subject.loadMore();
    expect(subject.state.rows.map((row) => row.snapshot.entry.id), [
      'gc-a',
      'gc-b',
      'gc-c',
    ]);

    // Paging follows the pages read, not the rows kept.
    await subject.loadMore();
    expect(remote.requests.last.page, 3);
    expect(subject.state.rows.map((row) => row.snapshot.entry.id), [
      'gc-a',
      'gc-b',
      'gc-c',
      'gc-d',
    ]);
  });

  test('asks every page for favorites alone', () async {
    final remote = FakeUserCollectionRemote(
      (request) => request.page == 1
          ? userPage([userEntry('a'), userEntry('b')], total: 3, limit: 2)
          : userPage([userEntry('c')], total: 3, limit: 2, page: 2),
    );
    final subject = UserCollectionCubit(
      remote: remote,
      userId: 'user-9',
      pageSize: 2,
      favorite: true,
    );
    addTearDown(subject.close);

    await subject.load();
    await subject.loadMore();

    expect(remote.requests, [
      (userId: 'user-9', page: 1, limit: 2, medium: null, favorite: true),
      (userId: 'user-9', page: 2, limit: 2, medium: null, favorite: true),
    ]);
  });

  test('loadMore does nothing once complete', () async {
    final remote = FakeUserCollectionRemote(
      (_) => userPage([userEntry('a')], total: 1, limit: 2),
    );
    final subject = cubit(remote);
    addTearDown(subject.close);
    await subject.load();
    expect(subject.state.complete, isTrue);

    await subject.loadMore();

    expect(remote.requests, hasLength(1));
  });

  test('filterByMedium reloads page 1 with the medium', () async {
    final remote = FakeUserCollectionRemote(
      (request) => switch ((request.medium, request.page)) {
        (null, _) => userPage(
          [userEntry('a'), userEntry('b')],
          total: 4,
          limit: 2,
          page: request.page,
        ),
        (_, 1) => userPage(
          [
            userEntry('d', medium: GameMedium.digital),
            userEntry('e', medium: GameMedium.digital),
          ],
          total: 3,
          limit: 2,
        ),
        _ => userPage(
          [userEntry('f', medium: GameMedium.digital)],
          total: 3,
          limit: 2,
          page: 2,
        ),
      },
    );
    final subject = cubit(remote);
    addTearDown(subject.close);
    await subject.load();
    await subject.loadMore();

    await subject.filterByMedium(GameMedium.digital);

    expect(remote.requests.last, (
      userId: 'user-9',
      page: 1,
      limit: 2,
      medium: GameMedium.digital,
      favorite: null,
    ));
    expect(subject.state.medium, GameMedium.digital);
    expect(subject.state.rows, hasLength(2));
    expect(subject.state.total, 3);

    // And the next page continues the filtered list, not the old one: page
    // 2 again, though page 2 of the old list was read before.
    await subject.loadMore();
    expect(remote.requests.last, (
      userId: 'user-9',
      page: 2,
      limit: 2,
      medium: GameMedium.digital,
      favorite: null,
    ));
    expect(subject.state.rows.map((row) => row.snapshot.entry.id), [
      'gc-d',
      'gc-e',
      'gc-f',
    ]);
    expect(subject.state.complete, isTrue);

    await subject.filterByMedium(null);
    expect(subject.state.medium, isNull);
    expect(subject.state.rows, hasLength(2));
  });

  test('transient failure on load is failed, not empty', () async {
    final remote = FakeUserCollectionRemote(
      (_) => throw const GameCollectionRemoteTransientException('down'),
    );
    final subject = cubit(remote);
    addTearDown(subject.close);

    await subject.load();

    expect(subject.state.status, UserCollectionStatus.failed);
    expect(subject.state.rows, isEmpty);
    expect(subject.state.total, isNull);

    // Retrying reads again, from page 1.
    remote.respond = (_) => userPage([userEntry('a')], limit: 2);
    await subject.load();
    expect(subject.state.status, UserCollectionStatus.ready);
    expect(remote.requests.last.page, 1);
  });

  test('failed loadMore keeps the rows', () async {
    final remote = FakeUserCollectionRemote(
      (request) => request.page == 1
          ? userPage([userEntry('a'), userEntry('b')], total: 3, limit: 2)
          : throw const GameCollectionRemoteTransientException('down'),
    );
    final subject = cubit(remote);
    addTearDown(subject.close);
    await subject.load();

    await subject.loadMore();

    expect(subject.state.status, UserCollectionStatus.ready);
    expect(subject.state.moreStatus, UserCollectionMore.failed);
    expect(subject.state.rows, hasLength(2));
    expect(subject.state.complete, isFalse);

    // A retry asks the same page again.
    remote.respond = (_) =>
        userPage([userEntry('c')], total: 3, limit: 2, page: 2);
    await subject.loadMore();
    expect(remote.requests.last.page, 2);
    expect(subject.state.rows, hasLength(3));
    expect(subject.state.moreStatus, UserCollectionMore.idle);
  });

  test(
    'an id the remote refuses is failed too, not an escaped error',
    () async {
      final remote = FakeUserCollectionRemote(
        (_) => throw ArgumentError.value('a.b', 'userId'),
      );
      final subject = cubit(remote);
      addTearDown(subject.close);
      final reported = <Object>[];
      // A cubit reports through its observer, and keeps going.
      await runZonedGuarded(() async {
        await subject.load();
      }, (error, _) => reported.add(error));

      expect(subject.state.status, UserCollectionStatus.failed);
      expect(subject.state.rows, isEmpty);
      expect(reported, isEmpty);
    },
  );

  test(
    'an unexpected error on loadMore keeps the rows and says it failed',
    () async {
      final remote = FakeUserCollectionRemote(
        (request) => request.page == 1
            ? userPage([userEntry('a'), userEntry('b')], total: 3, limit: 2)
            : throw StateError('odd'),
      );
      final subject = cubit(remote);
      addTearDown(subject.close);
      await subject.load();

      await subject.loadMore();

      expect(subject.state.moreStatus, UserCollectionMore.failed);
      expect(subject.state.rows, hasLength(2));
    },
  );

  test('a page answering after a filter change is dropped', () async {
    final later = Completer<PaginatedResult<GameCollectionWithSummary>>();
    final remote = FakeUserCollectionRemote(
      (request) => switch (request) {
        (page: 2, medium: null, userId: _, limit: _, favorite: _) =>
          later.future,
        (
          medium: GameMedium.digital,
          userId: _,
          page: _,
          limit: _,
          favorite: _,
        ) =>
          userPage(
            [userEntry('d', medium: GameMedium.digital)],
            total: 1,
            limit: 2,
          ),
        _ => userPage([userEntry('a'), userEntry('b')], total: 4, limit: 2),
      },
    );
    final subject = cubit(remote);
    addTearDown(subject.close);
    await subject.load();
    final more = subject.loadMore();

    await subject.filterByMedium(GameMedium.digital);
    later.complete(
      userPage([userEntry('c'), userEntry('e')], total: 4, limit: 2, page: 2),
    );
    await more;

    expect(subject.state.medium, GameMedium.digital);
    expect(subject.state.rows.map((row) => row.snapshot.entry.id), ['gc-d']);
    expect(subject.state.moreStatus, UserCollectionMore.idle);
  });
}
