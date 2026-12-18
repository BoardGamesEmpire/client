import 'package:dio/dio.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// [PrivacyPolicyRemoteDataSource] over a **per-server** Dio instance (#593).
///
/// The route answers anyone, so the Dio it is given must work before sign-in:
/// the network installers pass the server scope's own Dio (on the web, the
/// origin Dio rather than the signed-out copy that sends nothing). The body is
/// asked for as a `String` with the response type pinned, and `sendForParsed`
/// decodes it after the status is read and classifies a failure through
/// [_failures]. It does not build or own its Dio; the network installer
/// constructs it from the per-server container.
///
/// Failure taxonomy per the [PrivacyPolicyRemoteDataSource] contract.
class PrivacyPolicyRemoteDataSourceImpl
    implements PrivacyPolicyRemoteDataSource {
  const PrivacyPolicyRemoteDataSourceImpl(this._dio);

  final Dio _dio;

  /// See `GameCollectionRemoteDataSourceImpl._plainBody`: `Response<String>`
  /// alone is not enough when the injected Dio's own response type is
  /// `bytes` or `stream`. A fresh instance per call, because `Options` is
  /// mutable.
  static Options _plainBody({String? acceptLanguage}) => Options(
    responseType: ResponseType.plain,
    headers: {'Accept-Language': ?acceptLanguage},
  );

  @override
  Future<PrivacyPolicy> fetchPrivacyPolicy({
    required String endpoint,
    String? lang,
    String? acceptLanguage,
  }) async {
    // A path that names a host would send the request, and the Accept-Language
    // header, somewhere other than the server.
    if (!endpoint.startsWith('/') || endpoint.startsWith('//')) {
      throw ArgumentError.value(
        endpoint,
        'endpoint',
        'must be a root-relative path',
      );
    }
    if (lang != null &&
        lang.length > PrivacyPolicyRemoteDataSource.langMaxLength) {
      throw ArgumentError.value(
        lang,
        'lang',
        'must be at most ${PrivacyPolicyRemoteDataSource.langMaxLength} '
            'characters (the server rejects a longer one)',
      );
    }

    return sendForParsed(
      () => _dio.get<String>(
        endpoint,
        options: _plainBody(acceptLanguage: acceptLanguage),
        queryParameters: {'lang': ?lang},
      ),
      action: 'Privacy policy read',
      family: _failures,
      map: (body) => PrivacyPolicy.fromJson(
        body['privacyPolicy'] as Map<String, dynamic>,
      ),
    );
  }
}

/// How the privacy policy source builds its failures for the shared
/// classifier.
const _failures = _PrivacyPolicyFailures();

/// The route allows anonymous reads and is never absent for a caller who
/// reached it, so the source claims no refusal of its own. A 404 takes the
/// shared default, transient: an older server does not have the route, and a
/// later attempt may find it does.
final class _PrivacyPolicyFailures
    extends RemoteFailureFamily<PrivacyPolicyRemoteException> {
  const _PrivacyPolicyFailures()
    : super(
        transient: PrivacyPolicyRemoteTransientException.new,
        permanent: PrivacyPolicyRemotePermanentException.new,
      );
}
