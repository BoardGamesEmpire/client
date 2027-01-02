import 'package:dio/dio.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:dio_network/src/plugin/plugin_failures.dart';
import 'package:dio_network/src/plugin/plugin_json.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [PluginUnitRemoteDataSource] over a **per-server** Dio instance (#1241).
///
/// It reads a refusal and any other failure as `PluginRemoteDataSourceImpl`
/// does, and does not build or own its Dio.
class PluginUnitRemoteDataSourceImpl implements PluginUnitRemoteDataSource {
  const PluginUnitRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  /// See `GameCollectionRemoteDataSourceImpl._plainBody`. A fresh instance per
  /// call, because `Options` is mutable.
  static Options get _plainBody => Options(responseType: ResponseType.plain);

  static const PluginFailures _failures = PluginFailures(namesPlugin: true);

  @override
  Future<PluginSettings?> fetchSettings(PluginUnit unit, String slug) async {
    final path = '${_pathOf(unit, slug)}/settings';

    const action = 'Plugin settings fetch';
    final Response<String> response;
    try {
      response = await sendPluginRequest(
        () => _dio.get<String>(path, options: _plainBody),
        action: action,
        family: _failures,
      );
    } on PluginRefusedException catch (error) {
      // The plugin has nothing to set here, which is an answer and no failure.
      if (error.refusal.code == PluginRefusalCode.settingsUndeclared) {
        return null;
      }
      rethrow;
    }
    return sendForParsed(
      () async => response,
      action: action,
      family: _failures,
      map: pluginSettingsFromJson,
    );
  }

  @override
  Future<void> saveSettings(
    PluginUnit unit,
    String slug,
    PluginSettingsWrite write,
  ) async {
    final path = '${_pathOf(unit, slug)}/settings';
    final PluginSettingsWrite(:config, :secrets) = write;
    if (config == null && secrets.isEmpty) {
      // Names no argument: the write holds secrets, which an error would print.
      throw ArgumentError('A settings write needs a document or a secret');
    }

    const action = 'Plugin settings save';
    final response = await sendPluginRequest(
      () => _dio.patch<String>(
        path,
        data: {'config': ?config, if (secrets.isNotEmpty) 'secrets': secrets},
        options: _plainBody,
      ),
      action: action,
      family: _failures,
    );
    await sendForJson(
      () async => response,
      action: action,
      family: _failures,
      // The unit's database row, which is not a settings read.
      readBody: false,
    );
  }

  /// The routes of one plugin for [unit].
  static String _pathOf(PluginUnit unit, String slug) {
    checkPathId(slug, name: 'slug');
    final base = switch (unit) {
      PluginServerUnit() => '/api/plugins',
      PluginHouseholdUnit(:final householdId) =>
        '/api/households/${_householdSegment(householdId)}/plugins',
      PluginUserUnit() => '/api/users/me/plugins',
    };
    return '$base/${Uri.encodeComponent(slug)}';
  }

  static String _householdSegment(String householdId) {
    checkPathId(householdId, name: 'householdId');
    return Uri.encodeComponent(householdId);
  }
}
