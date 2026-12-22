import 'package:dio/dio.dart';
import 'package:dio_network/src/network/api_error_envelope.dart';
import 'package:dio_network/src/network/json_reads.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [UpstreamAccountRemoteDataSource] over a **per-server** Dio instance
/// (#1051).
///
/// Every request asks Dio for the body as a `String` with the response type
/// pinned, and `sendForParsed` decodes it once the status is read and files a
/// failure through [_UpstreamFailures]. It does not build or own its Dio; the
/// network installer constructs it from the per-server container.
///
/// Failure taxonomy per the [UpstreamAccountRemoteDataSource] contract.
class UpstreamAccountRemoteDataSourceImpl
    implements UpstreamAccountRemoteDataSource {
  const UpstreamAccountRemoteDataSourceImpl(
    this._dio, {
    this._browser = kIsWeb,
  });

  final Dio _dio;

  /// Whether a browser's adapter carries the requests. See [linkTimeout].
  final bool _browser;

  static const String _path = '/api/users/me/upstream-accounts';

  /// How long a link may take to answer. The server waits up to 50 seconds for
  /// BoardGameGeek, so the factories' ten seconds would cut a link short.
  ///
  /// In a browser it is the connect timeout as well, for the reason on
  /// `DataGatewayRemoteDataSourceImpl.interviewTimeout`.
  static const Duration linkTimeout = Duration(seconds: 60);

  /// See `GameCollectionRemoteDataSourceImpl._plainBody`. A fresh instance per
  /// call, because `Options` is mutable.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  @override
  Future<UpstreamAccounts> fetch({String? acceptLanguage}) => sendForParsed(
    () => _dio.get<String>(
      _path,
      options: _plainBody.copyWith(
        headers: {'Accept-Language': ?acceptLanguage},
      ),
    ),
    action: 'Upstream account list',
    family: const _UpstreamFailures(),
    map: UpstreamAccounts.fromJson,
  );

  @override
  Future<UpstreamAccount> linkBoardGameGeek(String username) async {
    final trimmed = _checkedUsername(username);

    const action = 'BoardGameGeek link';
    const failures = _UpstreamFailures(link: true);
    final response = await _postLink(trimmed, action: action);
    return sendForParsed(
      () async => response,
      action: action,
      family: failures,
      map: (body) => UpstreamAccount.fromJson(
        requireObject(body['upstreamAccount'], 'upstreamAccount'),
      ),
    );
  }

  @override
  Future<void> unlink(String upstream) async {
    checkPathId(upstream, name: 'upstream');

    await sendForJson(
      () => _dio.delete<String>(
        '$_path/${Uri.encodeComponent(upstream)}',
        options: _plainBody,
      ),
      action: 'Upstream account unlink',
      family: const _UpstreamFailures(unlink: true),
      // The answer is `{ message }`, which nothing here needs.
      readBody: false,
    );
  }

  /// Sends the link and returns whatever answered it, except the two coded
  /// 503s, which it throws: the shared classifier files every 5xx as transient
  /// before a family's `refused` hook runs, whether Dio returned the response
  /// or threw it.
  Future<Response<String>> _postLink(
    String username, {
    required String action,
  }) async {
    const failures = _UpstreamFailures(link: true);
    final Response<String> response;
    try {
      response = await _dio.post<String>(
        '$_path/${UpstreamKeys.boardGameGeek}',
        data: {'username': username},
        options: _plainBody.copyWith(
          connectTimeout: _browser ? linkTimeout : null,
          receiveTimeout: linkTimeout,
        ),
      );
    } on DioException catch (error) {
      throw _codedUnavailable(
            error.response?.statusCode,
            error.response?.data,
            action: action,
            cause: error,
          ) ??
          failureForDioException(failures, error, action: action);
    } on Object catch (error) {
      throw failures.transient('$action failed unexpectedly', cause: error);
    }

    final coded = _codedUnavailable(
      response.statusCode,
      response.data,
      action: action,
    );
    if (coded != null) throw coded;
    return response;
  }

  /// The failure a coded 503 means, or null for any other answer.
  static UpstreamAccountRemoteException? _codedUnavailable(
    int? status,
    Object? body, {
    required String action,
    Object? cause,
  }) {
    if (status != 503 || !isApiErrorEnvelope(body, 503)) return null;
    final message = '$action returned $status';
    return switch (apiErrorField(body, 'code')) {
      'UPSTREAM_THROTTLED' => UpstreamAccountThrottledException(
        message,
        retryAfter: _retryAfter(body),
        statusCode: status,
        cause: cause,
      ),
      'UPSTREAM_UNREACHABLE' => UpstreamAccountUnreachableException(
        message,
        statusCode: status,
        cause: cause,
      ),
      _ => null,
    };
  }

  /// The body's `retryAfterMs`, a number of milliseconds, or null when it has
  /// no wait above zero.
  static Duration? _retryAfter(Object? body) {
    final decoded = probeJsonBody(body);
    if (decoded is! Map) return null;
    final value = decoded['retryAfterMs'];
    if (value is! num || !value.isFinite || value <= 0) return null;
    return Duration(milliseconds: value.ceil());
  }

  /// The username as the server will read it: trimmed, 1 to
  /// [UpstreamAccountRemoteDataSource.maxUsernameLength] characters and no NUL.
  ///
  /// The errors never carry the value, which would put it in a log.
  static String _checkedUsername(String username) {
    final trimmed = username.trim();
    const max = UpstreamAccountRemoteDataSource.maxUsernameLength;
    if (trimmed.isEmpty || serverStringLength(trimmed) > max) {
      throw ArgumentError(
        'must be 1 to $max characters after trimming',
        'username',
      );
    }
    if (trimmed.contains('\u{0}')) {
      throw ArgumentError('must not hold a NUL character', 'username');
    }
    return trimmed;
  }
}

/// How the upstream account source builds its failures for the shared
/// classifier. Each call reads only its own codes.
final class _UpstreamFailures
    extends RemoteFailureFamily<UpstreamAccountRemoteException> {
  const _UpstreamFailures({this.link = false, this.unlink = false})
    : super(
        transient: UpstreamAccountTransientException.new,
        permanent: UpstreamAccountPermanentException.new,
      );

  /// Whether this is the link, which reads the link's refusals.
  final bool link;

  /// Whether this is an unlink, which reads an account already gone.
  final bool unlink;

  /// A coded refusal arrives in the API's error envelope, so a code is read
  /// only when [RemoteRefusal.fromApi] says the body is the API's. A null
  /// takes the shared default, which keeps a 404 under any other code
  /// transient (#297).
  @override
  UpstreamAccountRemoteException? refused(RemoteRefusal refusal) {
    if (!refusal.fromApi) return null;

    final status = refusal.status;
    final message = refusal.message;
    final cause = refusal.cause;
    if (status == 403) {
      return UpstreamAccountForbiddenException(
        message,
        statusCode: status,
        cause: cause,
      );
    }

    return switch ((status, apiErrorField(refusal.body, 'code'))) {
      (404, 'UPSTREAM_ACCOUNT_UNKNOWN_USERNAME') when link =>
        UpstreamAccountUnknownUsernameException(
          message,
          statusCode: status,
          cause: cause,
        ),
      (409, 'UPSTREAM_NOT_LINKABLE') when link =>
        UpstreamAccountNotLinkableException(
          message,
          statusCode: status,
          cause: cause,
        ),
      (409, 'UPSTREAM_ACCOUNT_ALREADY_LINKED') when link =>
        UpstreamAccountAlreadyLinkedException(
          message,
          statusCode: status,
          cause: cause,
        ),
      (404, 'UPSTREAM_ACCOUNT_NOT_FOUND') when unlink =>
        UpstreamAccountNotFoundException(
          message,
          statusCode: status,
          cause: cause,
        ),
      _ => null,
    };
  }
}
