import 'package:dio/dio.dart';
import 'package:dio_network/src/network/json_reads.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:dio_network/src/plugin/plugin_failures.dart';
import 'package:dio_network/src/plugin/plugin_json.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [PluginRemoteDataSource] over a **per-server** Dio instance (#238).
///
/// Every request asks Dio for the body as a `String` with the response type
/// pinned. `sendPluginRequest` reads a coded refusal first, and the shared
/// classifier files any other failure through [PluginFailures]. It does not
/// build or own its Dio; the network installer constructs it from the
/// per-server container.
///
/// Failure taxonomy per the [PluginRemoteDataSource] contract.
class PluginRemoteDataSourceImpl implements PluginRemoteDataSource {
  const PluginRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  static const String _basePath = '/api/plugins';

  /// See `GameCollectionRemoteDataSourceImpl._plainBody`. A fresh instance per
  /// call, because `Options` is mutable.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  @override
  Future<PaginatedResult<InstalledPlugin>> fetchPage({
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
    bool includeUninstalled = false,
  }) async {
    checkPage(
      page: page,
      limit: limit,
      maxSize: PluginRemoteDataSource.maxPageSize,
      maxDepth: serverMaxPageDepth,
    );

    const action = 'Plugin list';
    // A list route is never absent for a caller who reached it: an empty list
    // is a 200. So a 404 here means the route is not deployed.
    const failures = PluginFailures(namesPlugin: false);
    final response = await sendPluginRequest(
      () => _dio.get<String>(
        _basePath,
        options: _plainBody,
        queryParameters: {
          'page': page,
          'limit': limit,
          // Left out when false, the server's default.
          if (includeUninstalled) 'includeUninstalled': true,
        },
      ),
      action: action,
      family: failures,
    );
    return sendForParsed(
      () async => response,
      action: action,
      family: failures,
      map: (body) => PaginatedResult.fromEnvelope(
        body,
        key: 'plugins',
        item: installedPluginFromJson,
      ),
    );
  }

  @override
  Future<InstalledPlugin> fetchOne(String slug) async {
    checkPathId(slug, name: 'slug');

    const action = 'Plugin fetch';
    const failures = PluginFailures(namesPlugin: true);
    final response = await sendPluginRequest(
      () => _dio.get<String>(_pathOf(slug), options: _plainBody),
      action: action,
      family: failures,
    );
    return sendForParsed(
      () async => response,
      action: action,
      family: failures,
      map: (body) =>
          installedPluginFromJson(requireObject(body['plugin'], 'plugin')),
    );
  }

  @override
  Future<void> setEnabled(String slug, {required bool enabled}) async {
    checkPathId(slug, name: 'slug');

    const action = 'Plugin switch';
    const failures = PluginFailures(namesPlugin: true);
    final path = '${_pathOf(slug)}/${enabled ? 'enable' : 'disable'}';
    final response = await sendPluginRequest(
      () => _dio.post<String>(path, options: _plainBody),
      action: action,
      family: failures,
    );
    await sendForJson(
      () async => response,
      action: action,
      family: failures,
      // The answer is the plugin's database row, which is not an inventory
      // entry, so nothing reads it.
      readBody: false,
    );
  }

  @override
  Future<void> setExecutionMode(String slug, PluginExecutionMode? mode) async {
    checkPathId(slug, name: 'slug');
    if (mode == PluginExecutionMode.unknown) {
      throw ArgumentError.value(mode, 'mode', 'has no name the server knows');
    }

    const action = 'Plugin execution mode';
    const failures = PluginFailures(namesPlugin: true);
    final response = await sendPluginRequest(
      () => _dio.patch<String>(
        '${_pathOf(slug)}/execution-mode',
        // Sent when null too, which hands the choice back to the server.
        data: {'mode': mode?.wireName},
        options: _plainBody,
      ),
      action: action,
      family: failures,
    );
    await sendForJson(
      () async => response,
      action: action,
      family: failures,
      // The plugin's database row, as the switch answers.
      readBody: false,
    );
  }

  static String _pathOf(String slug) =>
      '$_basePath/${Uri.encodeComponent(slug)}';
}
