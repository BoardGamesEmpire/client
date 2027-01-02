import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// A [PluginUnitRemoteDataSource] whose every answer the test scripts.
///
/// Each method records its call in [calls] and then runs the matching
/// handler. An unscripted call throws [StateError].
class FakePluginUnitRemote implements PluginUnitRemoteDataSource {
  final List<String> calls = [];

  /// What each save sent.
  final List<PluginSettingsWrite> writes = [];

  Future<PluginSettings?> Function()? onFetch;
  Future<void> Function(PluginSettingsWrite write)? onSave;

  /// The surface and the answers of each toggle and review.
  final List<(PluginConsentSurface, List<PluginConsentAnswer>)> answered = [];

  Future<PluginConsentSurface> Function()? onFetchConsent;
  Future<PluginUnitFeatures> Function()? onFetchFeatures;
  Future<void> Function(PluginConsentAnswer answer)? onToggle;
  Future<void> Function(List<PluginConsentAnswer> answers)? onReview;

  Future<PaginatedResult<PluginUnitRow>> Function(int page)? onFetchPage;

  @override
  Future<PaginatedResult<PluginUnitRow>> fetchPage(
    PluginUnit unit, {
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
  }) {
    calls.add('fetchPage($page)');
    final handler =
        onFetchPage ?? (throw StateError('unscripted call: fetchPage'));
    return handler(page);
  }

  @override
  Future<PluginSettings?> fetchSettings(PluginUnit unit, String slug) {
    calls.add('fetchSettings($slug)');
    final handler =
        onFetch ?? (throw StateError('unscripted call: fetchSettings'));
    return handler();
  }

  @override
  Future<void> saveSettings(
    PluginUnit unit,
    String slug,
    PluginSettingsWrite write,
  ) {
    calls.add('saveSettings($slug)');
    writes.add(write);
    final handler =
        onSave ?? (throw StateError('unscripted call: saveSettings'));
    return handler(write);
  }

  @override
  Future<PluginConsentSurface> fetchConsent(
    PluginUnit unit,
    String slug, {
    bool staged = false,
  }) {
    calls.add('fetchConsent($slug${staged ? ', staged' : ''})');
    final handler =
        onFetchConsent ?? (throw StateError('unscripted call: fetchConsent'));
    return handler();
  }

  @override
  Future<PluginUnitFeatures> fetchFeatures(PluginUnit unit, String slug) {
    calls.add('fetchFeatures($slug)');
    final handler =
        onFetchFeatures ?? (throw StateError('unscripted call: fetchFeatures'));
    return handler();
  }

  @override
  Future<void> toggleConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    PluginConsentAnswer answer,
  ) {
    calls.add('toggleConsent(${answer.slug}, ${answer.granted})');
    answered.add((shown, [answer]));
    final handler =
        onToggle ?? (throw StateError('unscripted call: toggleConsent'));
    return handler(answer);
  }

  @override
  Future<void> reviewConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers,
  ) {
    calls.add(
      'reviewConsent(${[for (final a in answers) a.slug].join(', ')})',
    );
    answered.add((shown, answers));
    final handler =
        onReview ?? (throw StateError('unscripted call: reviewConsent'));
    return handler(answers);
  }
}
