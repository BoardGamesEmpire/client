import 'package:dio/dio.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:dio_network/src/plugin/plugin_failures.dart';
import 'package:dio_network/src/plugin/plugin_json.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [PluginUnitRemoteDataSource] over a **per-server** Dio instance
/// (#237, #1241).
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
  Future<PaginatedResult<PluginUnitRow>> fetchPage(
    PluginUnit unit, {
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
  }) async {
    _checkOwnSwitch(unit);
    checkPage(
      page: page,
      limit: limit,
      maxSize: PluginRemoteDataSource.maxPageSize,
      maxDepth: serverMaxPageDepth,
    );
    final path = _basePathOf(unit);

    const action = 'Plugin unit list';
    // As in PluginRemoteDataSourceImpl.fetchPage.
    const failures = PluginFailures(namesPlugin: false);
    final response = await sendPluginRequest(
      () => _dio.get<String>(
        path,
        options: _plainBody,
        queryParameters: {'page': page, 'limit': limit},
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
        item: pluginUnitRowFromJson,
      ),
    );
  }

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

  @override
  Future<PluginConsentSurface> fetchConsent(
    PluginUnit unit,
    String slug, {
    bool staged = false,
  }) async {
    if (staged && unit is PluginServerUnit) {
      throw ArgumentError.value(
        staged,
        'staged',
        'The server agrees to an update by approving it',
      );
    }
    final path = '${_pathOf(unit, slug)}/consent';

    const action = 'Plugin consent fetch';
    final response = await sendPluginRequest(
      () => _dio.get<String>(
        path,
        queryParameters: staged ? const {'manifest': 'staged'} : null,
        options: _plainBody,
      ),
      action: action,
      family: _failures,
    );
    return sendForParsed(
      () async => response,
      action: action,
      family: _failures,
      map: pluginConsentSurfaceFromJson,
    );
  }

  @override
  Future<PluginUnitFeatures> fetchFeatures(PluginUnit unit, String slug) async {
    final path = '${_pathOf(unit, slug)}/features';

    const action = 'Plugin feature state fetch';
    final response = await sendPluginRequest(
      () => _dio.get<String>(path, options: _plainBody),
      action: action,
      family: _failures,
    );
    return sendForParsed(
      () async => response,
      action: action,
      family: _failures,
      map: pluginUnitFeaturesFromJson,
    );
  }

  @override
  Future<void> toggleConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    PluginConsentAnswer answer,
  ) async {
    await _act('toggle', unit, slug, shown, {'answer': _answerToJson(answer)});
  }

  @override
  Future<void> reviewConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers,
  ) async {
    await _act('review', unit, slug, shown, {
      'answers': [for (final answer in answers) _answerToJson(answer)],
    });
  }

  @override
  Future<void> switchOn(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers, {
    PluginSettingsWrite? settings,
  }) async {
    _checkOwnSwitch(unit);
    final secrets = settings?.secrets ?? const <String, String?>{};
    await _post('${_pathOf(unit, slug)}/enable', 'Plugin switch-on', {
      'manifestSha256': shown.manifestSha256,
      'locale': shown.locale,
      // Sent empty too: the server asks for it.
      'answers': [for (final answer in answers) _answerToJson(answer)],
      'config': ?settings?.config,
      if (secrets.isNotEmpty) 'secrets': secrets,
    });
  }

  @override
  Future<void> switchOff(PluginUnit unit, String slug) async {
    _checkOwnSwitch(unit);
    await _post('${_pathOf(unit, slug)}/disable', 'Plugin switch-off', null);
  }

  Future<void> _act(
    String act,
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    Map<String, Object> answers,
  ) => _post('${_pathOf(unit, slug)}/consent/$act', 'Plugin consent $act', {
    'manifestSha256': shown.manifestSha256,
    'locale': shown.locale,
    ...answers,
  });

  Future<void> _post(
    String path,
    String action,
    Map<String, Object>? body,
  ) async {
    final response = await sendPluginRequest(
      () => _dio.post<String>(path, data: body, options: _plainBody),
      action: action,
      family: _failures,
    );
    await sendForJson(
      () async => response,
      action: action,
      family: _failures,
      // The change alone. What stands is what the next read says.
      readBody: false,
    );
  }

  static Map<String, Object> _answerToJson(PluginConsentAnswer answer) {
    final PluginConsentAnswer(:slug, :granted, :shownRisk) = answer;
    if (shownRisk == RiskLevel.unknown) {
      throw ArgumentError.value(slug, 'answer', 'Its risk was not shown');
    }
    return {
      'permissionSlug': slug,
      'status': granted ? 'Granted' : 'Denied',
      'riskLevel': shownRisk.wireName,
    };
  }

  /// Refuses the server's unit on a route only the others have.
  static void _checkOwnSwitch(PluginUnit unit) {
    if (unit is PluginServerUnit) {
      throw ArgumentError.value(
        unit,
        'unit',
        "The server's list and switch are PluginRemoteDataSource's",
      );
    }
  }

  /// The routes of one plugin for [unit].
  static String _pathOf(PluginUnit unit, String slug) {
    checkPathId(slug, name: 'slug');
    return '${_basePathOf(unit)}/${Uri.encodeComponent(slug)}';
  }

  static String _basePathOf(PluginUnit unit) => switch (unit) {
    PluginServerUnit() => '/api/plugins',
    PluginHouseholdUnit(:final householdId) =>
      '/api/households/${_householdSegment(householdId)}/plugins',
    PluginUserUnit() => '/api/users/me/plugins',
  };

  static String _householdSegment(String householdId) {
    checkPathId(householdId, name: 'householdId');
    return Uri.encodeComponent(householdId);
  }
}
