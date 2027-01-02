import 'dart:convert';

import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

const _own = '/api/users/me/home-layout';
const _default = '/api/home-layout/default';

/// A layout as the server's `HomeLayoutView` renders it.
Map<String, Object?> _view(
  Object? entries, {
  Object? version = 3,
}) => {
  'entries': entries,
  'updatedAt': '2027-01-02T09:30:00.000Z',
  'version': version,
};

const Map<String, Object?> _stats = {'id': 'core.stats', 'hidden': false};
const Map<String, Object?> _newest = {
  'id': 'core.newest_games',
  'hidden': true,
};

final HomeLayout _layout = HomeLayout(const [
  HomeLayoutEntry('core.stats'),
  HomeLayoutEntry('core.newest_games', hidden: true),
]);

/// Nest's rendering of an `HttpException` carrying a message, with what
/// `CodedHttpException` adds.
Map<String, Object?> _envelope(
  int status, {
  String? code,
  Map<String, Object?> fields = const {},
}) => {
  'statusCode': status,
  'message': 'translated',
  'error': 'Error',
  'code': ?code,
  ...fields,
};

Map<String, Object?> _changed(Map<String, Object?> fields) =>
    _envelope(409, code: 'HOME_LAYOUT_CHANGED', fields: fields);

/// Each write, by name, and the request it makes.
final _writes =
    <
      String,
      ({
        String method,
        String path,
        Future<Object?> Function(HomeLayoutRemoteDataSource remote) call,
      })
    >{
      'save': (
        method: 'PUT',
        path: _own,
        call: (remote) => remote.save(_layout, baseVersion: 3),
      ),
      'remove': (
        method: 'DELETE',
        path: _own,
        call: (remote) => remote.remove(baseVersion: 3),
      ),
      'saveDefault': (
        method: 'PUT',
        path: _default,
        call: (remote) => remote.saveDefault(_layout, baseVersion: 3),
      ),
      'removeDefault': (
        method: 'DELETE',
        path: _default,
        call: (remote) => remote.removeDefault(baseVersion: 3),
      ),
    };

void main() {
  late ScriptedServer server;
  late HomeLayoutRemoteDataSource remote;

  /// A remote whose Dio hands a refusal back, as the app's does, or, when
  /// [throws], throws it.
  HomeLayoutRemoteDataSource remoteOver({bool throws = false}) =>
      HomeLayoutRemoteDataSourceImpl(
        Dio(
          BaseOptions(
            baseUrl: 'https://bge.test',
            // Null is Dio's own rule, which throws for anything but a 2xx.
            validateStatus: throws ? null : (_) => true,
          ),
        )..httpClientAdapter = server,
      );

  setUp(() {
    server = ScriptedServer();
    remote = remoteOver();
  });

  Future<HomeLayoutRemoteException> failureOf(Future<Object?> call) async {
    try {
      await call;
    } on HomeLayoutRemoteException catch (failure) {
      return failure;
    }
    return fail('the call succeeded');
  }

  group('requests', () {
    test("fetch reads the user's own layout and the default in one", () async {
      server.json('GET', _own, {
        'layout': _view([_stats, _newest]),
        'default': _view([_newest], version: 9),
      });

      final read = await remote.fetch();

      expect(
        read,
        HomeLayoutRead(
          own: VersionedHomeLayout(layout: _layout, version: 3),
          serverDefault: VersionedHomeLayout(
            layout: HomeLayout(const [
              HomeLayoutEntry('core.newest_games', hidden: true),
            ]),
            version: 9,
          ),
        ),
      );
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.path, _own);
      expect(request.queryParameters, isEmpty);
      expect(request.data, isNull);
    });

    test('fetch says when there is neither', () async {
      server.json('GET', _own, {'layout': null, 'default': null});

      expect(await remote.fetch(), const HomeLayoutRead());
    });

    test('fetchDefault reads the default alone', () async {
      server.json('GET', _default, {
        'default': _view([_stats], version: 9),
      });

      expect(
        await remote.fetchDefault(),
        VersionedHomeLayout(
          layout: HomeLayout(const [HomeLayoutEntry('core.stats')]),
          version: 9,
        ),
      );
      expect(server.requests.single.path, _default);

      server.json('GET', _default, {'default': null});
      expect(await remote.fetchDefault(), isNull);
    });

    test('a save sends the entries with their settings nested, and the '
        'version it was made from', () async {
      final saves = {
        _own: (
          'layout',
          (HomeLayout layout, int? base) =>
              remote.save(layout, baseVersion: base),
        ),
        _default: (
          'default',
          (HomeLayout layout, int? base) =>
              remote.saveDefault(layout, baseVersion: base),
        ),
      };
      for (final MapEntry(key: path, value: (field, save)) in saves.entries) {
        server
          ..clear()
          ..json('PUT', path, {
            field: _view([_stats, _newest], version: 12),
          });

        final saved = await save(
          HomeLayout(const [
            HomeLayoutEntry('core.stats'),
            HomeLayoutEntry('core.shelf_1', settings: '{"count":5}'),
          ]),
          3,
        );

        // The answer is what the server now holds, whatever was sent.
        expect(saved, VersionedHomeLayout(layout: _layout, version: 12));
        final request = server.requests.single;
        expect(request.method, 'PUT');
        expect(request.path, path);
        expect(request.queryParameters, isEmpty);
        expect(request.data, {
          'entries': [
            {'id': 'core.stats', 'hidden': false},
            {
              'id': 'core.shelf_1',
              'hidden': false,
              'settings': {'count': 5},
            },
          ],
          'baseVersion': 3,
        });

        // No layout expected there is sent as null, not left out.
        server.clear();
        await save(_layout, null);
        expect(server.requests.single.data, {
          'entries': [_stats, _newest],
          'baseVersion': null,
        });
      }
    });

    test(
      'a removal names the version in the query, and reads no body',
      () async {
        final removals = {
          _own: () => remote.remove(baseVersion: 3),
          _default: () => remote.removeDefault(baseVersion: 3),
        };
        for (final MapEntry(key: path, value: remove) in removals.entries) {
          server
            ..clear()
            ..on(
              'DELETE',
              path,
              (_) => const ScriptedResponse('', status: 204),
            );

          await remove();

          final request = server.requests.single;
          expect(request.method, 'DELETE');
          expect(request.path, path);
          expect(request.queryParameters, {'baseVersion': 3});
          expect(request.data, isNull);
        }
      },
    );
  });

  group('what an answer holds', () {
    Future<VersionedHomeLayout?> read(Object? view) async {
      server.json('GET', _own, {'layout': view, 'default': null});
      return (await remote.fetch()).own;
    }

    test('an entry with a blank id or a hidden that is not a bool is '
        'dropped', () async {
      final own = await read(
        _view([
          {'id': '  ', 'hidden': false},
          {'id': 'core.upcoming_events', 'hidden': 'no'},
          _stats,
          'core.stats',
          _newest,
        ]),
      );

      expect(own, VersionedHomeLayout(layout: _layout, version: 3));
    });

    test('no valid entry gives a null layout and keeps the version', () async {
      const none = VersionedHomeLayout(layout: null, version: 3);

      expect(await read(_view(<Object>[])), none);
      expect(
        await read(
          _view([
            {'id': ''},
          ]),
        ),
        none,
      );
    });

    test(
      'a section this app does not know, and its settings, are kept',
      () async {
        final own = await read(
          _view([
            {
              'id': 'plugin.alice.news.top',
              'hidden': false,
              'settings': {
                'b': [1, 2],
                'a': null,
              },
            },
          ]),
        );

        expect(own!.layout!.entries.single.id, 'plugin.alice.news.top');
        expect(own.layout!.entries.single.settings, '{"b":[1,2],"a":null}');
      },
    );

    test('100 entries are all kept', () async {
      final own = await read(
        _view([
          for (var i = 0; i < 100; i++)
            {'id': 'plugin.alice.news.key-$i', 'hidden': i.isOdd},
        ]),
      );

      expect(own!.layout!.entries, hasLength(100));
      expect(own.layout!.entries.last.id, 'plugin.alice.news.key-99');
    });

    test('one that is not as the contract says is unreadable, and never '
        'reads as no layout', () async {
      // Read as "no layout", any of these would take the user's away.
      final odd = <String, Object?>{
        'no version': {
          'entries': [_stats],
        },
        'a version that is text': _view([_stats], version: '3'),
        'a version that is not whole': _view([_stats], version: 1.5),
        'a version of 0': _view([_stats], version: 0),
        'a version below 0': _view([_stats], version: -1),
        'entries that are no list': _view({'0': _stats}),
        'no entries': {'version': 3},
        'a layout that is no object': [_stats],
      };
      for (final MapEntry(key: what, value: view) in odd.entries) {
        final failure = await failureOf(read(view));

        expect(failure, isA<HomeLayoutPermanentException>(), reason: what);
        expect(
          failure.kind,
          RemoteFailureKind.unreadableSuccess,
          reason: what,
        );
      }

      for (final body in [
        <String, Object?>{},
        {'layout': null},
        {'default': null},
      ]) {
        server.json('GET', _own, body);
        final failure = await failureOf(remote.fetch());
        expect(
          failure.kind,
          RemoteFailureKind.unreadableSuccess,
          reason: '$body',
        );
      }
      server.json('GET', _default, <String, Object?>{});
      expect(
        (await failureOf(remote.fetchDefault())).kind,
        RemoteFailureKind.unreadableSuccess,
      );
      server.json('PUT', _own, {'layout': null});
      expect(
        (await failureOf(remote.save(_layout, baseVersion: 3))).kind,
        RemoteFailureKind.unreadableSuccess,
      );
    });
  });

  group('a fetch the server refuses', () {
    test(
      'fetch with a 403 on the own layout reads the default route',
      () async {
        for (final throws in [false, true]) {
          server
            ..clear()
            ..json('GET', _own, _envelope(403), status: 403)
            ..json('GET', _default, {
              'default': _view([_stats, _newest], version: 9),
            });

          expect(
            await remoteOver(throws: throws).fetch(),
            HomeLayoutRead(
              serverDefault: VersionedHomeLayout(layout: _layout, version: 9),
              ownWithheld: true,
            ),
            reason: 'throws: $throws',
          );
          expect(server.requests.map((request) => request.path), [
            _own,
            _default,
          ]);
        }
      },
    );

    test('a 403 without the envelope is transient, and the default is not '
        'asked for', () async {
      server.json('GET', _own, {'blocked': true}, status: 403);

      final failure = await failureOf(remote.fetch());

      expect(failure, isA<HomeLayoutTransientException>());
      expect(failure.kind, RemoteFailureKind.notTheApi);
      expect(server.requests, hasLength(1));
    });

    test('a refused own layout whose default fails is that failure', () async {
      server
        ..json('GET', _own, _envelope(403), status: 403)
        ..json('GET', _default, _envelope(503), status: 503);

      final failure = await failureOf(remote.fetch());

      expect(failure, isA<HomeLayoutTransientException>());
      expect(failure.statusCode, 503);
    });
  });

  group('a 409', () {
    // Every write can meet one, and the app's Dio may hand it back or throw.
    for (final MapEntry(key: name, value: write) in _writes.entries) {
      for (final throws in [false, true]) {
        group('to $name, ${throws ? 'thrown' : 'returned'}', () {
          setUp(() => remote = remoteOver(throws: throws));

          Future<HomeLayoutRemoteException> answeredWith(String body) {
            server.on(
              write.method,
              write.path,
              (_) => ScriptedResponse(body, status: 409),
            );
            return failureOf(write.call(remote));
          }

          test('HOME_LAYOUT_CHANGED gives the current layout', () async {
            final failure = await answeredWith(
              jsonEncode(
                _changed({
                  'current': _view([_stats, _newest], version: 7),
                }),
              ),
            );

            expect(
              failure,
              isA<HomeLayoutChangedException>().having(
                (changed) => changed.current,
                'current',
                VersionedHomeLayout(layout: _layout, version: 7),
              ),
            );
            expect(failure.statusCode, 409);
            expect(failure.kind, RemoteFailureKind.refused);
          });

          test('HOME_LAYOUT_CHANGED with no layout there gives null', () async {
            final failure = await answeredWith(
              jsonEncode(_changed({'current': null})),
            );

            expect(
              failure,
              isA<HomeLayoutChangedException>().having(
                (changed) => changed.current,
                'current',
                isNull,
              ),
            );
          });

          test('with a current layout of 100 sections, each with 1 KiB of '
              'settings, is read whole', () async {
            final entries = [
              for (var i = 0; i < 100; i++)
                {
                  'id': 'plugin.alice.news.key-$i',
                  'hidden': false,
                  'settings': {'title': 'x' * 1000},
                },
            ];
            final body = jsonEncode(
              _changed({'current': _view(entries, version: 7)}),
            );
            expect(body.length, greaterThan(100 * 1024));

            final failure = await answeredWith(body);

            final current = (failure as HomeLayoutChangedException).current!;
            expect(current.version, 7);
            expect(current.layout!.entries, hasLength(100));
            expect(
              current.layout!.entries.last.settings,
              '{"title":"${'x' * 1000}"}',
            );
          });

          test('whose current is missing or unreadable is transient', () async {
            for (final fields in <Map<String, Object?>>[
              {},
              {'current': 'gone'},
              {
                'current': {'version': 7},
              },
              {
                'current': _view([_stats], version: 0),
              },
              {
                'current': _view([_stats], version: '7'),
              },
            ]) {
              final failure = await answeredWith(jsonEncode(_changed(fields)));

              // Permanent would park the change, with no way on from there.
              expect(
                failure,
                isA<HomeLayoutTransientException>(),
                reason: '$fields',
              );
              expect(failure.statusCode, 409);
            }
          });

          test('over 1 MiB, or that is not JSON, is transient', () async {
            final tooLong = jsonEncode(
              _changed({
                'current': _view([_stats]),
                'padding': 'x' * (1024 * 1024),
              }),
            );
            for (final body in [tooLong, '<html>busy</html>', '']) {
              final failure = await answeredWith(body);

              expect(
                failure,
                isA<HomeLayoutTransientException>(),
                reason: body.length > 100 ? 'the long one' : body,
              );
              expect(failure.statusCode, 409);
            }
          });

          test('with another code, or none, is permanent', () async {
            for (final body in [
              _envelope(409, code: 'SOMETHING_ELSE'),
              _envelope(409),
            ]) {
              final failure = await answeredWith(jsonEncode(body));

              expect(
                failure,
                isA<HomeLayoutPermanentException>(),
                reason: '$body',
              );
            }
          });

          test('that asks for a retry is transient, however long', () async {
            for (final padding in ['', 'x' * (8 * 1024)]) {
              final failure = await answeredWith(
                jsonEncode(
                  _envelope(
                    409,
                    fields: {'retryable': true, 'padding': padding},
                  ),
                ),
              );

              expect(failure, isA<HomeLayoutTransientException>());
              expect(failure.kind, RemoteFailureKind.retryableConflict);
            }
          });
        });
      }
    }
  });

  group('any other answer goes by the shared rules', () {
    final requests = {
      'fetch': ('GET', _own, (HomeLayoutRemoteDataSource r) => r.fetch()),
      'fetchDefault': (
        'GET',
        _default,
        (HomeLayoutRemoteDataSource r) => r.fetchDefault(),
      ),
      for (final MapEntry(:key, :value) in _writes.entries)
        key: (value.method, value.path, value.call),
    };
    for (final MapEntry(key: name, value: (method, path, call))
        in requests.entries) {
      test(name, () async {
        Future<HomeLayoutRemoteException> answered(int status, Object? body) {
          server.json(method, path, body, status: status);
          return failureOf(call(remote));
        }

        expect(
          await answered(
            400,
            _envelope(400, code: 'HOME_LAYOUT_INVALID_ENTRY'),
          ),
          isA<HomeLayoutPermanentException>()
              .having((failure) => failure.statusCode, 'status', 400)
              .having((f) => f.kind, 'kind', RemoteFailureKind.refused),
        );
        for (final (status, body) in [
          (404, {'not': 'the API'}),
          (401, _envelope(401)),
          (429, _envelope(429)),
          (503, _envelope(503)),
        ]) {
          expect(
            await answered(status, body),
            isA<HomeLayoutTransientException>().having(
              (failure) => failure.statusCode,
              'status',
              status,
            ),
            reason: '$status $body',
          );
        }

        // Nest's own answer for a route it doesn't have.
        expect(
          await answered(404, _envelope(404)),
          isA<HomeLayoutNotSupportedException>().having(
            (failure) => failure.statusCode,
            'status',
            404,
          ),
        );

        server.drop(method, path);
        expect(
          await failureOf(call(remote)),
          isA<HomeLayoutTransientException>().having(
            (failure) => failure.kind,
            'kind',
            RemoteFailureKind.noAnswer,
          ),
        );
      });
    }
  });

  group('refused before any request', () {
    HomeLayout sized(int count) => HomeLayout([
      for (var i = 0; i < count; i++) HomeLayoutEntry('plugin.a.b.key-$i'),
    ]);

    Future<void> refuses(Future<Object?> Function() call) async {
      await expectLater(call, throwsArgumentError);
      expect(server.requests, isEmpty);
    }

    test('a save of no entries, or of more than 100', () async {
      for (final layout in [sized(0), sized(101)]) {
        await refuses(() => remote.save(layout, baseVersion: 3));
        await refuses(() => remote.saveDefault(layout, baseVersion: 3));
      }

      server.json('PUT', _own, {
        'layout': _view([_stats]),
      });
      await remote.save(sized(100), baseVersion: 3);
      expect(server.requests, hasLength(1));
    });

    test("a save of an entry that wouldn't read back as it was", () async {
      final layout = HomeLayout(const [HomeLayoutEntry('  ')]);

      await refuses(() => remote.save(layout, baseVersion: 3));
      await refuses(() => remote.saveDefault(layout, baseVersion: 3));
    });

    test('a version below 1', () async {
      for (final version in [0, -1]) {
        await refuses(() => remote.save(_layout, baseVersion: version));
        await refuses(() => remote.saveDefault(_layout, baseVersion: version));
        await refuses(() => remote.remove(baseVersion: version));
        await refuses(() => remote.removeDefault(baseVersion: version));
      }
    });
  });
}
