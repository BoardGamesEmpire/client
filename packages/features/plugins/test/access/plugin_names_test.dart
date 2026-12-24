import 'package:flutter_test/flutter_test.dart';
import 'package:plugins/plugins.dart';

import '../support/fake_plugin_remote.dart';

void main() {
  late FakePluginRemote remote;

  setUp(() => remote = FakePluginRemote());

  test('names every plugin by id, the slug where it has no name, '
      'over every page', () async {
    remote.onFetchPage = (page, {required includeUninstalled}) async => pageOf(
      page == 1 ? [plugin('bgg')] : [plugin('broken', displayName: null)],
      hasMore: page == 1,
    );

    final names = await readPluginNames(remote);

    expect(names, {'id-bgg': 'BoardGameGeek', 'id-broken': 'broken'});
    expect(remote.calls, ['fetchPage(1, true)', 'fetchPage(2, true)']);
  });

  // The server keeps an uninstalled plugin's DataGateway.
  test('names an uninstalled plugin too', () async {
    remote.listing([
      plugin('bgg'),
      plugin('gone', displayName: 'Gone', uninstalledAt: DateTime.utc(2026)),
    ]);

    final names = await readPluginNames(remote);

    expect(names, {'id-bgg': 'BoardGameGeek', 'id-gone': 'Gone'});
  });

  test('a list that never ends is a failed read', () async {
    remote.onFetchPage = (page, {required includeUninstalled}) async =>
        pageOf([plugin('p$page')], hasMore: true);

    await expectLater(readPluginNames(remote), throwsStateError);
  });
}
