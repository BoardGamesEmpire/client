import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:network_interface/network_interface.dart';

/// Dio-based implementation of [WebPageProbe] (#525).
///
/// Uses its own [Dio] with no interceptors, as `WellKnownClientImpl` does, so
/// the request carries no token and no cookie: the answer has to be the one
/// a stranger's browser would get. Never share this instance with an
/// authenticated client.
class WebPageProbeImpl implements WebPageProbe {
  WebPageProbeImpl() : _dio = Dio();

  /// Testing constructor. Inject a pre-configured [Dio] (e.g. with a mock
  /// adapter) instead of the production instance.
  @visibleForTesting
  WebPageProbeImpl.withDio(Dio dio) : _dio = dio;

  final Dio _dio;

  /// How long the whole call may take. Someone has just pressed Share and is
  /// waiting for the sheet.
  static const _limit = Duration(seconds: 3);

  /// How many redirects are followed. A web client behind a proxy is often
  /// one or two away, at `http` to `https` or at a trailing slash.
  static const _maxRedirects = 5;

  @override
  Future<WebPageAnswer> ask(Uri address) async {
    // One timer covers the whole call. Cancelling the token ends the request
    // wherever it has got to, and it is cancelled on every way out, so
    // nothing goes on connecting or downloading once this has answered.
    final cancelToken = CancelToken();
    final timer = Timer(_limit, cancelToken.cancel);
    try {
      // Everything the answer depends on is set here, on the request, and
      // not on the Dio: `withDio` accepts any instance. The body comes as a
      // stream so that it can be left unread: the status and the type are in
      // the headers, and a page can be any size.
      final response = await _dio.getUri<ResponseBody>(
        address,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: const {'Accept': 'text/html'},
          followRedirects: true,
          maxRedirects: _maxRedirects,
          validateStatus: (_) => true,
          connectTimeout: _limit,
        ),
      );
      return _answerOf(
        response.statusCode,
        response.headers.value(Headers.contentTypeHeader),
      );
    } on Object {
      // A failed connection, a time-out, too many redirects, or the cancel
      // above. None says whether the address serves a page.
      return WebPageAnswer.unknown;
    } finally {
      timer.cancel();
      // Dio starts reading a streamed body as soon as the headers are in, and
      // hands over its own copy of the stream. Only the token ends that
      // reading and closes the connection: cancelling the copy does not.
      cancelToken.cancel();
    }
  }

  static WebPageAnswer _answerOf(int? status, String? contentType) {
    if (status == null) return WebPageAnswer.unknown;
    // The server is failing, or has put the request off (too many at once,
    // too slow). The page may well be there.
    if (status >= 500 || status == 408 || status == 425 || status == 429) {
      return WebPageAnswer.unknown;
    }
    // A login or a bot check in front of the server. Someone in a browser
    // can get past it, to a page this can't see.
    if (status == 401 || status == 403 || status == 407) {
      return WebPageAnswer.unknown;
    }
    // The server answered for this address, and has no page at it. A server
    // with only the API answers 404 here.
    if (status >= 400) return WebPageAnswer.noPage;
    // A redirect that wasn't followed (no Location, or a transport that
    // doesn't follow them), or an interim status.
    if (status < 200 || status >= 300) return WebPageAnswer.unknown;
    // No Content and Reset Content: there is no page, whatever type they name.
    if (status == 204 || status == 205) return WebPageAnswer.noPage;

    return _isHtml(contentType) ? WebPageAnswer.page : WebPageAnswer.noPage;
  }

  static bool _isHtml(String? contentType) {
    if (contentType == null) return false;
    final type = contentType.split(';').first.trim().toLowerCase();
    return type == 'text/html';
  }
}
