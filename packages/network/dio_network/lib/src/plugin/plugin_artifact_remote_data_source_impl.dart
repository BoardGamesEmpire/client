import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_network/src/network/json_reads.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:dio_network/src/network/request_guards.dart';
import 'package:dio_network/src/plugin/plugin_artifact_reading.dart';
import 'package:dio_network/src/plugin/plugin_failures.dart';
import 'package:dio_network/src/plugin/plugin_json.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:interfaces/plugins.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [PluginArtifactRemoteDataSource] over a **per-server** Dio instance (#236).
///
/// It reads a refusal and any other failure as `PluginRemoteDataSourceImpl`
/// does. No route here is read as naming an installed plugin, so a 404 with no
/// code is transient.
///
/// The factories' timeouts suit a quick answer, and none of these routes but
/// the read gives one, so the others set their own. They differ in a browser,
/// where the Dio adapter times the whole request, the upload included, by the
/// connect and receive limits together.
class PluginArtifactRemoteDataSourceImpl
    implements PluginArtifactRemoteDataSource {
  /// `browser` is whether the Dio sends through a browser, and is there for a
  /// test on the VM.
  const PluginArtifactRemoteDataSourceImpl(
    this._dio, {
    this._browser = kIsWeb,
  });

  final Dio _dio;
  final bool _browser;

  static const String _basePath = '/api/plugins/artifacts';
  static const PluginFailures _failures = PluginFailures(namesPlugin: false);

  /// The server gives a download 15 minutes, then checks what it got.
  static const Duration _linkReceiveTimeout = Duration(minutes: 16);

  /// Counted from the last byte sent, so only the checks fall in it.
  static const Duration _uploadReceiveTimeout = Duration(minutes: 5);

  /// In a browser this covers sending the file too. The server allows a
  /// request an hour, and drops a connection that stops sending long before
  /// that, so the server ends a stuck upload first.
  static const Duration _browserUploadReceiveTimeout = Duration(minutes: 65);

  /// The server gives the advisory lookup 30 seconds.
  static const Duration _recheckTimeout = Duration(seconds: 45);

  /// An install unpacks the plugin artifact and scans it again.
  static const Duration _installReceiveTimeout = Duration(minutes: 2);

  static Options _options({
    Duration? receiveTimeout,
    Duration? connectTimeout,
  }) => Options(
    responseType: ResponseType.plain,
    receiveTimeout: receiveTimeout,
    connectTimeout: connectTimeout,
  );

  @override
  Future<PluginArtifactReview> post(
    PluginArtifactSource source, {
    required String sha256,
    void Function(int sent, int total)? onSendProgress,
    Future<void>? cancelled,
  }) async {
    const action = 'Plugin artifact post';
    final cancellation = _Cancellation(cancelled);
    final Response<String> response;
    try {
      response = await switch (source) {
        PluginArtifactLink(:final url) => sendPluginRequest(
          () {
            unawaited(cancellation.requested.then((_) => cancellation.end()));
            return _dio.post<String>(
              _basePath,
              data: {'url': url, 'sha256': sha256},
              cancelToken: cancellation.token,
              options: _options(receiveTimeout: _linkReceiveTimeout),
            );
          },
          action: action,
          family: _failures,
        ),
        PluginArtifactUpload(:final file) => _upload(
          file,
          sha256: sha256,
          action: action,
          onSendProgress: onSendProgress,
          cancellation: cancellation,
        ),
      };
    } on PluginTransientException catch (error) {
      if (!cancellation.isRequested) rethrow;
      throw PluginPostCancelledException('$action was cancelled', cause: error);
    }
    return _reviewIn(response, action: action);
  }

  Future<Response<String>> _upload(
    PickedPluginArtifact file, {
    required String sha256,
    required String action,
    required void Function(int sent, int total)? onSendProgress,
    required _Cancellation cancellation,
  }) async {
    final reading = PluginArtifactReading(file);
    try {
      final Stream<Uint8List> Function() body;
      if (_browser) {
        body = await _readAhead(reading, cancellation, action: action);
      } else {
        unawaited(cancellation.requested.then((_) => cancellation.end()));
        body = () => reading.stream;
      }
      return await sendPluginRequest(
        () => _dio.post<String>(
          _basePath,
          // Built here, for this one send: neither the form nor the file in it
          // can be sent twice.
          data: FormData()
            ..fields.add(MapEntry('sha256', sha256))
            ..files.add(
              MapEntry(
                'file',
                MultipartFile.fromStream(
                  body,
                  file.length,
                  filename: file.name,
                ),
              ),
            ),
          cancelToken: cancellation.token,
          onSendProgress: onSendProgress,
          options: _options(
            receiveTimeout: _browser
                ? _browserUploadReceiveTimeout
                : _uploadReceiveTimeout,
          ),
        ),
        action: action,
        family: _failures,
      );
    } on PluginTransientException {
      // Dio reports a file it can't read as it does a lost connection.
      if (reading.failure case final failure?) throw failure;
      rethrow;
    } finally {
      await reading.stop();
    }
  }

  /// Reads the whole file before anything is sent, for a browser.
  ///
  /// The browser adapter collects the body itself before it sends it, with the
  /// request already open and its connect timer running. While it does, a slow
  /// read counts as a connection that timed out, and a read that fails or a
  /// cancel ends the adapter's own future with nothing listening to it: the
  /// error reaches the zone, and after a cancel the body is sent all the same.
  /// Read ahead, the body takes the adapter no time, and a cancel is held back
  /// until it has it.
  Future<Stream<Uint8List> Function()> _readAhead(
    PluginArtifactReading reading,
    _Cancellation cancellation, {
    required String action,
  }) async {
    unawaited(cancellation.requested.then((_) => reading.stop()));
    final chunks = Queue<Uint8List>();
    await reading.stream.forEach(chunks.add);
    if (cancellation.isRequested) {
      throw PluginPostCancelledException('$action was cancelled');
    }
    return () async* {
      // Each chunk is let go of as the adapter takes it, so the file is not
      // held twice.
      while (chunks.isNotEmpty) {
        yield chunks.removeFirst();
      }
      // The adapter sends within this turn of the event loop, so the next one
      // is late enough.
      unawaited(
        Future(() => cancellation.requested.then((_) => cancellation.end())),
      );
    };
  }

  @override
  Future<PluginArtifactReview> fetch(String sha256) async {
    checkPathId(sha256, name: 'sha256');
    const action = 'Plugin artifact read';
    return _reviewIn(
      await sendPluginRequest(
        () => _dio.get<String>('$_basePath/$sha256', options: _options()),
        action: action,
        family: _failures,
      ),
      action: action,
    );
  }

  @override
  Future<PluginArtifactReview> recheckAdvisories(String sha256) async {
    checkPathId(sha256, name: 'sha256');
    const action = 'Plugin advisory check';
    return _reviewIn(
      await sendPluginRequest(
        () => _dio.post<String>(
          '$_basePath/$sha256/advisory-check',
          options: _options(
            receiveTimeout: _recheckTimeout,
            // The browser adapter stops its connect timer when the body moves,
            // and this request has none, so the timer runs until the answer.
            connectTimeout: _browser ? _recheckTimeout : null,
          ),
        ),
        action: action,
        family: _failures,
      ),
      action: action,
    );
  }

  @override
  Future<InstalledPlugin> install(PluginInstallRequest request) async {
    const action = 'Plugin install';
    final body = {
      'sha256': request.sha256,
      'shownRisks': [
        for (final risk in request.shownRisks)
          {
            'permissionSlug': risk.permissionSlug,
            'riskLevel': risk.riskLevel.wireName,
          },
      ],
      'locale': request.locale,
      // What was not confirmed is left out: the server refuses a skip that it
      // didn't ask for.
      if (request.confirmCriticalSlugs.isNotEmpty)
        'confirmCriticalSlugs': request.confirmCriticalSlugs,
      if (request.acknowledgeForbiddenImports.isNotEmpty)
        'acknowledgeForbiddenImports': request.acknowledgeForbiddenImports,
      if (request.acknowledgeAdvisoryPackages.isNotEmpty)
        'acknowledgeAdvisoryPackages': request.acknowledgeAdvisoryPackages,
      if (request.confirmAdvisorySkip) 'confirmAdvisorySkip': true,
    };
    final response = await sendPluginRequest(
      () => _dio.post<String>(
        '/api/plugins/install',
        data: body,
        options: _options(receiveTimeout: _installReceiveTimeout),
      ),
      action: action,
      family: _failures,
    );
    return sendForParsed(
      () async => response,
      action: action,
      family: _failures,
      map: (body) =>
          installedPluginFromJson(requireObject(body['plugin'], 'plugin')),
    );
  }

  static Future<PluginArtifactReview> _reviewIn(
    Response<String> response, {
    required String action,
  }) => sendForParsed(
    () async => response,
    action: action,
    family: _failures,
    map: pluginArtifactReviewFromJson,
  );
}

/// Whether the caller has asked a post to stop, apart from when Dio is told.
final class _Cancellation {
  _Cancellation(Future<void>? cancelled) {
    unawaited(
      cancelled?.then((_) {
        isRequested = true;
        _requested.complete();
      }, onError: (_) {}),
    );
  }

  final CancelToken token = CancelToken();
  final Completer<void> _requested = Completer<void>();

  bool isRequested = false;

  /// Completes when the caller asks, and never otherwise.
  Future<void> get requested => _requested.future;

  /// Tells Dio.
  void end() => token.cancel();
}
