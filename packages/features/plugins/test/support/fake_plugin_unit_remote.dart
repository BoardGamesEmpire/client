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
}
