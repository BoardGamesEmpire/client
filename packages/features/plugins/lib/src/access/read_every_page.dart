import 'package:network_interface/network_interface.dart';

/// A bound on how many pages one read of a plugin list follows.
///
/// A server has few plugins, so a real list is one page; this only stops a
/// server that always says `hasMore` from looping forever. Reaching it is a
/// failed read, not a partial list.
const int pluginListMaxPages = 50;

/// Every item of a plugin list, which [fetch] reads a page at a time.
///
/// Null once [dropped] says, after a page, that nobody waits for the list any
/// more. Throws [StateError] when it still has more after
/// [pluginListMaxPages] pages.
Future<List<T>?> readEveryPage<T>(
  Future<PaginatedResult<T>> Function(int page) fetch, {
  required bool Function() dropped,
}) async {
  final items = <T>[];
  for (var page = 1; page <= pluginListMaxPages; page++) {
    final result = await fetch(page);
    if (dropped()) return null;
    items.addAll(result.items);
    if (!result.meta.hasMore) return items;
  }
  throw StateError('the list still had more after $pluginListMaxPages pages');
}
