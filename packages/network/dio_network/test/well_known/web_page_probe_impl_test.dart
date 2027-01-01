import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bge_test_support/network.dart';
import 'package:dio/dio.dart';
import 'package:dio_network/dio_network.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_interface/network_interface.dart';

final Uri _address = Uri.parse('https://bge.example/server/s1/event/e1');

/// A transport that answers with [statusCode] and [contentType], keeps what
/// it was asked, and never ends the body unless [body] is given.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter({
    this.statusCode = 200,
    this.contentType = 'text/html; charset=utf-8',
    this.body,
    this.answers = true,
  });

  final int statusCode;
  final String? contentType;

  /// Null leaves the body open for ever, as a page still downloading is.
  final String? body;

  /// False never answers at all, as a server that accepts the connection and
  /// then says nothing does.
  final bool answers;

  final List<RequestOptions> requests = [];
  bool bodyCancelled = false;
  bool requestCancelled = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    unawaited(cancelFuture?.then((_) => requestCancelled = true));
    if (!answers) return Completer<ResponseBody>().future;

    final headers = {
      if (contentType != null) Headers.contentTypeHeader: [contentType!],
    };
    final fixed = body;
    if (fixed != null) {
      return Future.value(
        ResponseBody.fromString(fixed, statusCode, headers: headers),
      );
    }
    final controller = StreamController<Uint8List>(
      onCancel: () => bodyCancelled = true,
    )..add(Uint8List.fromList('<html>'.codeUnits));
    return Future.value(
      ResponseBody(controller.stream, statusCode, headers: headers),
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Future<WebPageAnswer> askWith(HttpClientAdapter adapter) {
    final probe = WebPageProbeImpl.withDio(Dio()..httpClientAdapter = adapter);
    return probe.ask(_address);
  }

  Future<WebPageAnswer> answerTo(int statusCode, String? contentType) =>
      askWith(
        _RecordingAdapter(
          statusCode: statusCode,
          contentType: contentType,
          body: '<html></html>',
        ),
      );

  group('what the answer means', () {
    test('a 200 with a web page is a page', () async {
      expect(
        await answerTo(200, 'text/html; charset=utf-8'),
        WebPageAnswer.page,
      );
      expect(await answerTo(200, 'text/html'), WebPageAnswer.page);
      expect(
        await answerTo(200, 'Text/HTML;charset=UTF-8'),
        WebPageAnswer.page,
      );
    });

    test('a 200 with anything else is no page', () async {
      expect(await answerTo(200, 'application/json'), WebPageAnswer.noPage);
      expect(await answerTo(200, 'text/plain'), WebPageAnswer.noPage);
      expect(await answerTo(200, 'text/htmlx'), WebPageAnswer.noPage);
      expect(await answerTo(200, null), WebPageAnswer.noPage);
    });

    // Neither can carry a page, whatever type it names.
    test('a success with no content is no page', () async {
      expect(await answerTo(204, 'text/html'), WebPageAnswer.noPage);
      expect(await answerTo(205, 'text/html'), WebPageAnswer.noPage);
    });

    // An API with no web client answers a path it doesn't know with its own
    // 404, which Express sends as a small HTML page.
    test("a 404 is no page, whatever its body's type", () async {
      expect(await answerTo(404, 'text/html'), WebPageAnswer.noPage);
      expect(await answerTo(404, 'application/json'), WebPageAnswer.noPage);
      expect(await answerTo(410, 'text/html'), WebPageAnswer.noPage);
    });

    // A login or a bot check in front of the server, which a person in a
    // browser can get past. The API answers a path it doesn't know with a
    // 404, never with one of these.
    test('a refusal says nothing either way', () async {
      for (final status in [401, 403, 407]) {
        expect(
          await answerTo(status, 'text/html'),
          WebPageAnswer.unknown,
          reason: '$status',
        );
      }
    });

    test('a failing server says nothing either way', () async {
      for (final status in [500, 502, 503]) {
        expect(
          await answerTo(status, 'text/html'),
          WebPageAnswer.unknown,
          reason: '$status',
        );
      }
    });

    // Neither says whether the page is there: the server has only put the
    // request off.
    test('a server asking to wait says nothing either way', () async {
      expect(await answerTo(429, 'text/html'), WebPageAnswer.unknown);
      expect(await answerTo(408, 'text/html'), WebPageAnswer.unknown);
    });

    test('a redirect that was not followed says nothing either way', () async {
      expect(await answerTo(302, 'text/html'), WebPageAnswer.unknown);
    });
  });

  group('failures', () {
    for (final type in [
      DioExceptionType.connectionError,
      DioExceptionType.connectionTimeout,
      DioExceptionType.receiveTimeout,
      DioExceptionType.badCertificate,
      DioExceptionType.unknown,
    ]) {
      test('a ${type.name} says nothing either way', () async {
        expect(await askWith(FailingAdapter(type)), WebPageAnswer.unknown);
      });
    }

    test('a transport that throws something else still answers', () async {
      expect(
        await askWith(FailingAdapter(DioExceptionType.unknown, error: 'boom')),
        WebPageAnswer.unknown,
      );
    });
  });

  group('the request', () {
    test('is a GET for a web page, with no credentials', () async {
      final adapter = _RecordingAdapter(body: '<html></html>');
      final probe = WebPageProbeImpl.withDio(
        Dio()..httpClientAdapter = adapter,
      );

      expect(await probe.ask(_address), WebPageAnswer.page);

      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.uri, _address);
      final headers = {
        for (final entry in request.headers.entries)
          entry.key.toLowerCase(): entry.value,
      };
      expect(headers['accept'], 'text/html');
      expect(headers, isNot(contains('authorization')));
      expect(headers, isNot(contains('cookie')));
    });

    test('follows at most five redirects', () async {
      final adapter = _RecordingAdapter(body: '<html></html>');
      final probe = WebPageProbeImpl.withDio(
        Dio()..httpClientAdapter = adapter,
      );

      await probe.ask(_address);

      final request = adapter.requests.single;
      expect(request.followRedirects, isTrue);
      expect(request.maxRedirects, 5);
    });

    // An injected Dio may be set up any way at all. What the answer depends
    // on is fixed on the request itself.
    test('fixes its own options on an injected Dio', () async {
      final adapter = _RecordingAdapter(statusCode: 404, body: 'Not found');
      final dio = Dio(
        BaseOptions(
          followRedirects: false,
          maxRedirects: 1,
          responseType: ResponseType.plain,
          headers: {'Accept': 'application/json'},
        ),
      )..httpClientAdapter = adapter;

      expect(
        await WebPageProbeImpl.withDio(dio).ask(_address),
        WebPageAnswer.noPage,
      );

      final request = adapter.requests.single;
      expect(request.followRedirects, isTrue);
      expect(request.maxRedirects, 5);
      expect(request.responseType, ResponseType.stream);
      expect(request.headers['Accept'], 'text/html');
    });
  });

  group('the body', () {
    test('a page is answered at once, and its download is stopped', () async {
      final adapter = _RecordingAdapter();

      expect(await askWith(adapter), WebPageAnswer.page);
      await pumpEventQueue();

      expect(adapter.bodyCancelled, isTrue);
    });

    test('is stopped whatever the answer was', () async {
      for (final status in [200, 404, 503]) {
        final adapter = _RecordingAdapter(
          statusCode: status,
          contentType: 'application/json',
        );

        await askWith(adapter);
        await pumpEventQueue();

        expect(adapter.bodyCancelled, isTrue, reason: '$status');
      }
    });
  });

  group('the time limit', () {
    test('no answer in three seconds says nothing either way', () {
      fakeAsync((async) {
        final adapter = _RecordingAdapter(answers: false);
        WebPageAnswer? answer;
        unawaited(askWith(adapter).then((value) => answer = value));

        async.elapse(const Duration(milliseconds: 2900));
        expect(answer, isNull);

        async.elapse(const Duration(milliseconds: 200));
        expect(answer, WebPageAnswer.unknown);
        expect(adapter.requestCancelled, isTrue);
      });
    });

    test('an answer in time leaves nothing waiting', () {
      fakeAsync((async) {
        final adapter = _RecordingAdapter(body: '<html></html>');
        WebPageAnswer? answer;
        unawaited(askWith(adapter).then((value) => answer = value));

        // Dio starts a request on a zero-length timer.
        async.elapse(const Duration(milliseconds: 10));

        expect(answer, WebPageAnswer.page);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });

  // The real transport, against a server on this machine: only it follows
  // redirects, so only it can show where they stop.
  group('redirects, over a real connection', () {
    late HttpServer server;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((request) async {
          final hops = int.parse(request.uri.queryParameters['hops'] ?? '0');
          final response = request.response;
          if (hops > 0) {
            response
              ..statusCode = HttpStatus.found
              ..headers.set(
                HttpHeaders.locationHeader,
                '/page?hops=${hops - 1}',
              );
          } else {
            response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.html
              ..write('<html></html>');
          }
          await response.close();
        });
    });

    tearDown(() => server.close(force: true));

    Uri page(int hops) =>
        Uri.parse('http://127.0.0.1:${server.port}/page?hops=$hops');

    test('a page reached by redirects is a page', () async {
      expect(await WebPageProbeImpl().ask(page(5)), WebPageAnswer.page);
    });

    test('more than five redirects says nothing either way', () async {
      expect(await WebPageProbeImpl().ask(page(6)), WebPageAnswer.unknown);
    });

    test('a server that is not there says nothing either way', () async {
      final gone = page(0);
      await server.close(force: true);

      expect(await WebPageProbeImpl().ask(gone), WebPageAnswer.unknown);
    });
  });
}
