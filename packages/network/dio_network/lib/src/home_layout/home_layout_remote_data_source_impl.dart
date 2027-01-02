import 'package:dio/dio.dart';
import 'package:dio_network/src/network/decode_json_body.dart';
import 'package:dio_network/src/network/json_reads.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [HomeLayoutRemoteDataSource] over a **per-server** Dio instance (#1371).
///
/// The body is asked for as a `String` with the response type pinned on every
/// request, and a failure is classified by the shared rules, apart from a
/// write's 409, which [_sendWrite] reads first. It does not build or own its
/// Dio; the network installer constructs it from the per-server container.
///
/// Failure taxonomy per the [HomeLayoutRemoteDataSource] contract.
class HomeLayoutRemoteDataSourceImpl implements HomeLayoutRemoteDataSource {
  const HomeLayoutRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  static const String _ownPath = '/api/users/me/home-layout';
  static const String _defaultPath = '/api/home-layout/default';

  static const _failures = _HomeLayoutFailures();

  /// The code of the 409 that carries the layout as it stands.
  static const String _changed = 'HOME_LAYOUT_CHANGED';

  /// The largest 409 that is read, in characters. One carries a whole layout,
  /// about 130 KiB at the limit of 100 sections, far past the 4 KiB the shared
  /// rules read of an error.
  static const int _maxConflictLength = 1024 * 1024;

  /// See `DataGatewayRemoteDataSourceImpl._plainBody`.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  @override
  Future<HomeLayoutRead> fetch() async {
    try {
      return await sendForParsed(
        () => _dio.get<String>(_ownPath, options: _plainBody),
        action: 'Home layout fetch',
        family: _failures,
        map: (body) => HomeLayoutRead(
          own: _layoutIn(body, 'layout'),
          serverDefault: _layoutIn(body, 'default'),
        ),
      );
    } on HomeLayoutPermanentException catch (refusal) {
      // The API's own 403. One from something in front of it is transient.
      if (refusal.statusCode != 403) rethrow;
    }
    // Any signed-in user may read the default, whatever their role.
    return HomeLayoutRead(
      serverDefault: await fetchDefault(),
      ownWithheld: true,
    );
  }

  @override
  Future<VersionedHomeLayout> save(
    HomeLayout layout, {
    required int? baseVersion,
  }) => _put(
    _ownPath,
    layout,
    baseVersion: baseVersion,
    field: 'layout',
    action: 'Home layout save',
  );

  @override
  Future<void> remove({required int baseVersion}) => _delete(
    _ownPath,
    baseVersion: baseVersion,
    action: 'Home layout removal',
  );

  @override
  Future<VersionedHomeLayout?> fetchDefault() => sendForParsed(
    () => _dio.get<String>(_defaultPath, options: _plainBody),
    action: 'Default home layout fetch',
    family: _failures,
    map: (body) => _layoutIn(body, 'default'),
  );

  @override
  Future<VersionedHomeLayout> saveDefault(
    HomeLayout layout, {
    required int? baseVersion,
  }) => _put(
    _defaultPath,
    layout,
    baseVersion: baseVersion,
    field: 'default',
    action: 'Default home layout save',
  );

  @override
  Future<void> removeDefault({required int baseVersion}) => _delete(
    _defaultPath,
    baseVersion: baseVersion,
    action: 'Default home layout removal',
  );

  /// Puts [layout] at [path], and reads the one the server then holds from
  /// [field] of the answer.
  Future<VersionedHomeLayout> _put(
    String path,
    HomeLayout layout, {
    required int? baseVersion,
    required String field,
    required String action,
  }) async {
    _checkSize(layout);
    if (baseVersion != null) _checkVersion(baseVersion);
    final body = {
      'entries': encodeHomeLayout(layout),
      // Null is sent, not left out: it says that none is expected there.
      'baseVersion': baseVersion,
    };

    final response = await _sendWrite(
      () => _dio.put<String>(path, options: _plainBody, data: body),
      action: action,
    );
    return sendForParsed(
      () async => response,
      action: action,
      family: _failures,
      map: (json) => _layoutFrom(json[field], field),
    );
  }

  Future<void> _delete(
    String path, {
    required int baseVersion,
    required String action,
  }) async {
    _checkVersion(baseVersion);

    final response = await _sendWrite(
      () => _dio.delete<String>(
        path,
        options: _plainBody,
        queryParameters: {'baseVersion': baseVersion},
      ),
      action: action,
    );
    await sendForJson(
      () async => response,
      action: action,
      family: _failures,
      // The answer is a 204.
      readBody: false,
    );
  }

  /// Sends [request], a write, and returns what answered it, except a 409,
  /// which it reads and throws.
  ///
  /// The 409 is read here, before the shared classifier, whether Dio returned
  /// it or threw it. A caller hands the response on to `sendForJson` or
  /// `sendForParsed` outside this, so what is thrown here is not wrapped a
  /// second time.
  Future<Response<String>> _sendWrite(
    Future<Response<String>> Function() request, {
    required String action,
  }) async {
    final Response<String> response;
    try {
      response = await request();
    } on DioException catch (error) {
      if (error.response case Response(statusCode: 409, :final data)) {
        throw await _conflictIn(data, action: action, cause: error);
      }
      throw failureForDioException(_failures, error, action: action);
    } on Object catch (error) {
      throw _failures.transient('$action failed unexpectedly', cause: error);
    }
    if (response.statusCode == 409) {
      throw await _conflictIn(response.data, action: action);
    }
    return response;
  }

  /// The failure a write's 409 is, from its raw [body].
  ///
  /// One that can't be read is transient, whatever it may have said. Read as
  /// permanent it would park the change, and the layout that would have let
  /// it go on is in the part that wasn't read. Decoded, any other 409 goes by
  /// the shared rules.
  static Future<HomeLayoutRemoteException> _conflictIn(
    Object? body, {
    required String action,
    Object? cause,
  }) async {
    HomeLayoutRemoteException unreadable() => HomeLayoutTransientException(
      '$action returned a 409 that could not be read',
      statusCode: 409,
      cause: cause,
    );

    if (body is! String || body.length > _maxConflictLength) {
      return unreadable();
    }
    final Object? decoded;
    try {
      decoded = await decodeJsonBody(body);
    } on Object {
      // Not JSON, or no isolate to decode it on.
      return unreadable();
    }
    if (decoded is! Map<String, dynamic> || decoded['code'] != _changed) {
      return failureForStatus(
        _failures,
        409,
        '$action returned 409',
        body: decoded,
        cause: cause,
      );
    }
    try {
      return HomeLayoutChangedException(
        _layoutIn(decoded, 'current'),
        message: '$action returned 409; the layout had changed',
        cause: cause,
      );
    } on FormatException {
      return unreadable();
    }
  }

  /// The layout under [field] of [body], or null when that says there is none.
  ///
  /// The field has to be there. An answer without it isn't the contract's, and
  /// read as "none" it would take the user's own layout off the device.
  static VersionedHomeLayout? _layoutIn(
    Map<String, dynamic> body,
    String field,
  ) {
    if (!body.containsKey(field)) {
      throw FormatException('the response has no "$field"');
    }
    final raw = body[field];
    return raw == null ? null : _layoutFrom(raw, field);
  }

  /// The layout [raw], which was under [field], holds.
  static VersionedHomeLayout _layoutFrom(Object? raw, String field) {
    final json = requireObject(raw, field);
    final version = json['version'];
    if (version is! int || version < 1) {
      throw FormatException(
        '"$field.version" is not a whole number of at least 1',
        version,
      );
    }
    final entries = json['entries'];
    if (entries is! List) {
      throw FormatException(
        '"$field.entries" is ${entries.runtimeType}, expected a list',
      );
    }
    return VersionedHomeLayout(
      layout: decodeHomeLayout(entries),
      version: version,
    );
  }

  static void _checkSize(HomeLayout layout) {
    final count = layout.entries.length;
    if (count < 1 || count > HomeLayout.maxEntries) {
      throw ArgumentError.value(
        count,
        'layout',
        'must have 1 to ${HomeLayout.maxEntries} entries (the server refuses '
            'anything else with a 400)',
      );
    }
  }

  static void _checkVersion(int version) {
    if (version < 1) {
      throw ArgumentError.value(
        version,
        'baseVersion',
        'must be at least 1 (the server refuses anything else with a 400)',
      );
    }
  }
}

/// The shared reading, but for an enveloped 404. No route here names a row, so
/// that is Nest answering for a route it doesn't have.
class _HomeLayoutFailures
    extends RemoteFailureFamily<HomeLayoutRemoteException> {
  const _HomeLayoutFailures()
    : super(
        transient: HomeLayoutTransientException.new,
        permanent: HomeLayoutPermanentException.new,
      );

  @override
  HomeLayoutRemoteException? refused(RemoteRefusal refusal) =>
      refusal.status == 404
      ? HomeLayoutNotSupportedException(
          '${refusal.message}; the server has no home layout routes',
          cause: refusal.cause,
        )
      : null;
}
