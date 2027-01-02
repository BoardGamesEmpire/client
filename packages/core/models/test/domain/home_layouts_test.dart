import 'package:models/domain.dart';
import 'package:test/test.dart';

void main() {
  final mine = HomeLayout(const [HomeLayoutEntry('core.stats')]);
  final servers = HomeLayout(const [HomeLayoutEntry('core.newest_games')]);

  group('HomeLayouts.effective', () {
    test("is the user's own when they have one", () {
      expect(HomeLayouts(own: mine, serverDefault: servers).effective, mine);
    });

    test("is the server's default when they have none", () {
      expect(HomeLayouts(serverDefault: servers).effective, servers);
    });

    test('is null, for the order the app has of its own, with neither', () {
      expect(const HomeLayouts().effective, isNull);
    });
  });

  test('a device that was never told anything knows nothing', () {
    const layouts = HomeLayouts();

    expect(layouts.own, isNull);
    expect(layouts.serverDefault, isNull);
    expect(layouts.everRead, isFalse);
    expect(layouts.adoption, 0);
    expect(layouts.dropped, 0);
  });

  test('what is known is compared by value, each field counting', () {
    final layouts = HomeLayouts(
      own: mine,
      serverDefault: servers,
      everRead: true,
      adoption: 2,
      dropped: 1,
    );
    HomeLayouts but({
      HomeLayout? own,
      HomeLayout? serverDefault,
      bool everRead = true,
      int adoption = 2,
      int dropped = 1,
    }) => HomeLayouts(
      own: own ?? HomeLayout(mine.entries),
      serverDefault: serverDefault ?? HomeLayout(servers.entries),
      everRead: everRead,
      adoption: adoption,
      dropped: dropped,
    );

    expect(but(), layouts);
    expect(but(own: servers), isNot(layouts));
    expect(but(serverDefault: mine), isNot(layouts));
    expect(but(everRead: false), isNot(layouts));
    expect(but(adoption: 3), isNot(layouts));
    expect(but(dropped: 2), isNot(layouts));
  });

  test('a version is part of a layout the server holds, and a layout with '
      'nothing to show still has one', () {
    final held = VersionedHomeLayout(layout: mine, version: 3);

    expect(
      held,
      VersionedHomeLayout(layout: HomeLayout(mine.entries), version: 3),
    );
    expect(held, isNot(VersionedHomeLayout(layout: mine, version: 4)));
    expect(
      const VersionedHomeLayout(layout: null, version: 3),
      isNot(held),
    );
  });

  test('a read that was refused the own layout differs from one that found '
      'none', () {
    final def = VersionedHomeLayout(layout: servers, version: 9);

    expect(
      HomeLayoutRead(serverDefault: def, ownWithheld: true),
      isNot(HomeLayoutRead(serverDefault: def)),
    );
    expect(
      HomeLayoutRead(serverDefault: def),
      HomeLayoutRead(serverDefault: def),
    );
  });
}
