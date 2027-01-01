import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:observability/observability.dart';

/// Minimal adapter: returns a response with a scripted status/body, or
/// throws a scripted [DioException] to exercise the transport-failure path.
class _StubAdapter implements HttpClientAdapter {
  int status = 200;
  DioException? error;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final err = error;
    if (err != null) throw err;
    return ResponseBody.fromString(
      '{}',
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

/// Calls [onSent] once the request is out, then answers it with [status], or
/// times it out where it [fails].
class _HeldAdapter extends _StubAdapter {
  _HeldAdapter({
    required int status,
    required this.fails,
    required this.onSent,
  }) {
    this.status = status;
  }

  final bool fails;
  final void Function() onSent;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    onSent();
    if (fails) {
      error = DioException.receiveTimeout(
        timeout: const Duration(seconds: 10),
        requestOptions: options,
      );
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

void main() {
  late List<LogRecord> records;
  late StreamSubscription<LogRecord> sub;
  late Level previous;

  setUp(() {
    records = [];
    previous = Logger.root.level;
    Logger.root.level = Level.ALL;
    sub = Logger.root.onRecord.listen(records.add);
  });
  tearDown(() async {
    await sub.cancel();
    Logger.root.level = previous;
  });

  // Mirror DefaultDioFactory: validateStatus:(_)=>true means 4xx/5xx come
  // back as a Response (through onResponse), never as a throw.
  Dio buildDio(_StubAdapter adapter, {bool traceRequests = true}) =>
      Dio(BaseOptions(baseUrl: 'https://api.test', validateStatus: (_) => true))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          NetworkLogInterceptor(serverId: 's-1', traceRequests: traceRequests),
        );

  Iterable<Map<String, dynamic>> contextsOf(Iterable<LogRecord> rs) =>
      rs.map(LogRecordFormatter.contextOf).whereType<Map<String, dynamic>>();

  test('logs request + response at debug with a redacted URI', () async {
    final dio = buildDio(_StubAdapter());

    await dio.get<dynamic>('/session', queryParameters: {'token': 'secret'});

    final debug = records.where((r) => r.level == Level.FINE).toList();
    expect(debug, isNotEmpty);
    final uris = contextsOf(debug)
        .map((c) => c['uri'])
        .whereType<String>()
        .toList();
    expect(uris, contains('https://api.test/session'));
    // The query secret is never present in any logged context.
    expect(contextsOf(records).toString(), isNot(contains('secret')));
  });

  test(
    'logs a 5xx response at warn, even when tracing is off (ungated)',
    () async {
      final adapter = _StubAdapter()..status = 503;
      final dio = buildDio(adapter, traceRequests: false);

      await dio.get<dynamic>('/session');

      final warns = records.where((r) => r.level == Level.WARNING).toList();
      expect(warns, hasLength(1));
      expect(LogRecordFormatter.contextOf(warns.single)?['status'], 503);
      // A 5xx is not a transport failure, so nothing logs at error.
      expect(records.where((r) => r.level == Level.SEVERE), isEmpty);
    },
  );

  test('a 4xx response is not warned at the transport layer', () async {
    final adapter = _StubAdapter()..status = 401;
    final dio = buildDio(adapter);

    await dio.get<dynamic>('/session');

    expect(records.where((r) => r.level == Level.WARNING), isEmpty);
  });

  test('logs a transport failure at error with the dio error type', () async {
    final adapter = _StubAdapter();
    final dio = buildDio(adapter);
    adapter.error = DioException.connectionError(
      requestOptions: RequestOptions(path: '/session'),
      reason: 'no route to host',
    );

    await expectLater(
      dio.get<dynamic>('/session'),
      throwsA(isA<DioException>()),
    );

    final errors = records.where((r) => r.level == Level.SEVERE).toList();
    expect(errors, hasLength(1));
    expect(
      LogRecordFormatter.contextOf(errors.single)?['dio_error_type'],
      'connectionError',
    );
  });

  // #1517: a request can fail after its user signed out or switched server.
  group('a request that ends in another session', () {
    const before = BreadcrumbSession(serverId: 's-1', userId: 'a');
    const after = BreadcrumbSession(serverId: 's-2', userId: 'b');
    late BreadcrumbBuffer buffer;

    setUp(() {
      BreadcrumbOrigin.sessionSource = () => before;
      buffer = BreadcrumbBuffer()..attach();
    });
    tearDown(() async {
      BreadcrumbOrigin.sessionSource = null;
      await buffer.detach();
    });

    List<String> trail(BreadcrumbSession session) => [
      for (final crumb in buffer.snapshotFor(session)) crumb.message,
    ];

    for (final (name, status, fails, message) in [
      ('fails', 200, true, 'HTTP transport failure (no response)'),
      ('gets a 5xx', 503, false, 'HTTP server error response'),
      ('is answered', 200, false, 'HTTP response'),
    ]) {
      Future<void> get({required BreadcrumbSession endsIn}) async {
        final dio = buildDio(
          _HeldAdapter(
            status: status,
            fails: fails,
            onSent: () => BreadcrumbOrigin.sessionSource = () => endsIn,
          ),
        );
        try {
          await dio.get<dynamic>('/api/households/h-1');
        } on DioException {
          expect(fails, isTrue);
        }
      }

      test("and $name is in neither session's report", () async {
        await get(endsIn: after);

        expect(
          [for (final crumb in buffer.snapshot()) crumb.message],
          ['HTTP request', message],
        );
        expect(trail(before), ['HTTP request']);
        expect(trail(after), isEmpty);
      });

      test('one that $name in its own session is in its report', () async {
        await get(endsIn: before);

        expect(trail(before), ['HTTP request', message]);
      });

      test("one that $name, sent late under another server, is in neither's "
          'report', () async {
        BreadcrumbOrigin.sessionSource = () => after;
        await get(endsIn: after);

        expect(
          [for (final crumb in buffer.snapshot()) crumb.message],
          ['HTTP request', message],
        );
        expect(trail(before), isEmpty);
        expect(trail(after), isEmpty);
      });
    }
  });

  group('a transport error that names the request URI is logged without '
      'its query', () {
    const query = 'removedOn=2019-03&reason=Sold&token=SECRET-q';
    final uri = Uri.parse('https://api.test/api/game-collections/gc_1?$query');

    Future<LogRecord> failWith(Object error) async {
      final adapter = _StubAdapter();
      final dio = buildDio(adapter);
      adapter.error = DioException(
        requestOptions: RequestOptions(path: '/session'),
        type: DioExceptionType.connectionError,
        error: error,
      );

      await expectLater(
        dio.get<dynamic>('/session'),
        throwsA(isA<DioException>()),
      );
      return records.singleWhere((r) => r.level == Level.SEVERE);
    }

    void expectNoQuery(LogRecord record) {
      final text = '${record.error} ${record.message}';
      expect(text, isNot(contains('removedOn')));
      expect(text, isNot(contains('SECRET-q')));
      expect(text, isNot(contains('?')));
    }

    test('dart:io HttpException, which prints its uri', () async {
      final record = await failWith(
        HttpException('Connection closed before full header', uri: uri),
      );

      expectNoQuery(record);
      expect(
        '${record.error}',
        allOf(
          contains('HttpException'),
          contains('Connection closed before full header'),
          contains('https://api.test/api/game-collections/gc_1'),
        ),
      );
    });

    test('any other error that embeds a URI in its text', () async {
      final record = await failWith(FormatException('bad $uri#frag'));

      expectNoQuery(record);
      expect('${record.error}', isNot(contains('#frag')));
    });

    test(
      'a FormatException contributes its message, never its source',
      () async {
        final record = await failWith(
          const FormatException(
            'Unexpected end of input',
            '{"note":"SECRET-body","pricePaid":{"amount":123',
            20,
          ),
        );

        final text = '${record.error}';
        expect(text, contains('FormatException'));
        expect(text, contains('Unexpected end of input'));
        expect(text, isNot(contains('SECRET-body')));
        expect(text, isNot(contains('pricePaid')));
        expect(text, isNot(contains('amount')));
      },
    );

    test('a URI in parentheses or brackets is cut at the query and keeps '
        'its surroundings', () async {
      final record = await failWith(
        Exception(
          'failed (see https://api.test/a?q=SECRET-q) and '
          '[https://api.test/b?q=SECRET-q] and https://[::1]:8080/c?q=SECRET-q.',
        ),
      );

      final text = '${record.error}';
      expect(text, isNot(contains('SECRET-q')));
      expect(
        text,
        allOf(
          contains('(see https://api.test/a)'),
          contains('[https://api.test/b]'),
          contains('https://[::1]:8080/c.'),
        ),
      );
    });

    for (final (where, text) in [
      ('a comma in the query', 'https://api.test/a?x=1,token=SECRET-q'),
      ('a semicolon in the query', 'https://api.test/a?x=1;token=SECRET-q'),
      ('a parenthesis in the query', 'https://api.test/a?x=(1)&token=SECRET-q'),
      ('a comma in the fragment', 'https://api.test/a#x,SECRET-q'),
      ('a comma in the path', 'https://api.test/a,b?token=SECRET-q'),
      ('a comma in the password', 'https://me:pw,SECRET-q@api.test/a'),
      (
        'a second URI right after a comma',
        'https://api.test/a,https://me:SECRET-q@api.test/b',
      ),
      (
        'a second URI right after a bracket',
        '(https://api.test/a)(https://me:SECRET-q@api.test/b)',
      ),
    ]) {
      test('$where hides nothing of the URI from the redaction', () async {
        final record = await failWith(Exception('failed on $text'));

        expect('${record.error}', isNot(contains('SECRET-q')));
        expect('${record.error}', contains('failed on'));
      });
    }

    test('punctuation after a URI, and text after a space, are kept', () async {
      final record = await failWith(
        Exception(
          'tried https://api.test/a?q=SECRET-q, https://api.test/b_(c); '
          '(https://api.test/d), then stopped',
        ),
      );

      expect(
        '${record.error}',
        contains(
          'tried https://api.test/a, https://api.test/b_(c); '
          '(https://api.test/d), then stopped',
        ),
      );
    });

    test('an error with no URI keeps its type and message', () async {
      final record = await failWith(
        const SocketException('Connection refused'),
      );

      expect(
        '${record.error}',
        allOf(contains('SocketException'), contains('Connection refused')),
      );
    });
  });

  group("a chat reaction's emoji is never logged (#1437)", () {
    const emoji = '\u{1F44D}';
    const encoded = '%F0%9F%91%8D';

    /// Everything logged by a reaction sent through [adapter].
    Future<String> loggedBy(_StubAdapter adapter) async {
      final chat = EventChatRemoteDataSourceImpl(buildDio(adapter));
      await expectLater(
        chat.react('e1', 'm1', emoji),
        throwsA(
          isA<Exception>().having(
            (e) => '$e',
            'printed',
            isNot(anyOf(contains(emoji), contains(encoded))),
          ),
        ),
      );
      return records
          .map(
            (record) =>
                '${record.message} ${record.error} '
                '${LogRecordFormatter.contextOf(record)}',
          )
          .join('\n');
    }

    void expectNoEmoji(String logged) {
      expect(logged, contains('/chat/messages/m1/reactions/'));
      expect(logged, isNot(contains(emoji)));
      expect(logged.toUpperCase(), isNot(contains(encoded)));
    }

    test('by the debug trace', () async {
      // An answer that doesn't read, so the trace is all there is.
      final logged = await loggedBy(_StubAdapter());

      expect(records.map((r) => r.level).toSet(), {Level.FINE});
      expectNoEmoji(logged);
    });

    test('by a 5xx', () async {
      final logged = await loggedBy(_StubAdapter()..status = 503);

      expect(records.map((r) => r.level), contains(Level.WARNING));
      expectNoEmoji(logged);
    });

    for (final (form, written) in [('encoded', encoded), ('bare', emoji)]) {
      test('by a transport failure whose text names the URI, $form', () async {
        const reactions = 'https://api.test/api/events/e1/chat/messages/m1';
        final logged = await loggedBy(
          _StubAdapter()
            ..error = DioException.connectionError(
              requestOptions: RequestOptions(path: '/session'),
              reason: 'closed',
              error: Exception('closed, uri = $reactions/reactions/$written.'),
            ),
        );

        expect(records.map((r) => r.level), contains(Level.SEVERE));
        expect(logged, contains('closed, uri = $reactions/reactions/'));
        expectNoEmoji(logged);
      });
    }
  });

  test(
    'suppresses request/response debug when traceRequests is false',
    () async {
      final dio = buildDio(_StubAdapter(), traceRequests: false);

      await dio.get<dynamic>('/session');

      expect(records.where((r) => r.level == Level.FINE), isEmpty);
    },
  );
}
