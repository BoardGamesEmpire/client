import 'package:app_shell/app_shell.dart';
import 'package:bge_test_support/domain.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:interfaces/repositories.dart';
import 'package:ui/ui.dart' show BgeOpenInAppBanner;

import '../support/active_server_fakes.dart';
import '../support/fake_browser_history.dart';
import '../support/fake_platform_bootstrap.dart';

/// A web page as a test loads it.
typedef _WebPage = ({
  FakeBrowserHistory history,
  FakeAuthRepository repo,
  AppBootstrapCubit cubit,
  List<Uri> opened,
});

/// Someone who opens a shared link in a browser is offered the app (#525).
///
/// The page is loaded as `web_cold_load_resume_test.dart` loads it: the
/// composition is web's, with the address the page was loaded at as the
/// router's first location.
void main() {
  const eventLink = '/server/s1/event/e-0';
  const gameLink = '/server/s1/game/g1';
  const message =
      "You can open this in the Board Games Empire app, if it's installed.";

  Future<void> noopHydrated(PlatformBootstrap _) async {}

  /// Loads the page at [location] and starts bootstrap. Signed out unless
  /// [signedIn]. [openAppLink] replaces the opener that records the link.
  /// With [startedFirst], bootstrap has finished before the app is built,
  /// so its first build already has a server.
  Future<_WebPage> loadAt(
    WidgetTester tester,
    String location, {
    bool signedIn = false,
    bool startedFirst = false,
    Future<void> Function(Uri link)? openAppLink,
  }) async {
    final history = FakeBrowserHistory.install(tester);
    final holder = PendingDeepLinkHolder();
    addTearDown(holder.dispose);
    final repo = FakeAuthRepository(
      initialSession: signedIn ? testAuthResponse() : null,
    );
    final cubit = AppBootstrapCubit(
      platformBootstrap: FakePlatformBootstrap(
        activeServerScope: FakeActiveServerScope(buildActiveServer(repo)),
      ),
      hydratedStorageInitializer: noopHydrated,
    );
    addTearDown(cubit.close);
    final dispatcher = tester.binding.platformDispatcher
      ..defaultRouteNameTestValue = location;
    addTearDown(dispatcher.clearDefaultRouteNameTestValue);
    final opened = <Uri>[];
    if (startedFirst) await cubit.initialize();
    await tester.pumpWidget(
      BgeApp(
        bootstrapCubit: cubit,
        pendingDeepLinkHolder: holder,
        browserOwnsBack: true,
        openAppLink: openAppLink ?? (link) async => opened.add(link),
      ),
    );
    if (!startedFirst) await cubit.initialize();
    await tester.pumpAndSettle();
    return (history: history, repo: repo, cubit: cubit, opened: opened);
  }

  Future<void> signIn(WidgetTester tester, FakeAuthRepository repo) async {
    repo.emitAuthState(AuthStateAuthenticated(session: testAuthResponse()));
    await tester.pumpAndSettle();
  }

  GoRouter routerOf(WidgetTester tester) =>
      GoRouter.of(tester.element(find.byType(Navigator).first));

  final banner = find.text(message);
  final open = find.byKey(BgeOpenInAppBanner.openKey);
  final dismiss = find.byKey(BgeOpenInAppBanner.dismissKey);

  for (final (name, link, landed) in [
    ('an event', eventLink, '/events/e-0'),
    ('a game', gameLink, '/games/g1'),
  ]) {
    testWidgets('signed out at a link to $name, the banner shows over '
        'sign-in, and over the page after it', (tester) async {
      final page = await loadAt(tester, link);
      expect(page.cubit.state, isA<AppBootstrapNeedsAuth>());
      expect(routerOf(tester).state.uri.toString(), AppRoutes.auth);

      expect(banner, findsOneWidget);
      expect(find.text('Open in app'), findsOneWidget);
      expect(find.byTooltip('Dismiss'), findsOneWidget);

      await signIn(tester, page.repo);

      expect(routerOf(tester).state.uri.toString(), landed);
      expect(banner, findsOneWidget);
    });

    testWidgets('signed in at a link to $name, the banner shows over the '
        'page', (tester) async {
      await loadAt(tester, link, signedIn: true);

      expect(routerOf(tester).state.uri.toString(), landed);
      expect(banner, findsOneWidget);
    });
  }

  for (final signedIn in [false, true]) {
    testWidgets('an app whose first build already has a server shows the '
        'banner, signed ${signedIn ? 'in' : 'out'}', (tester) async {
      // The router tells of its first location as it is first built, under
      // the banner's host, which is then already listening.
      final page = await loadAt(
        tester,
        eventLink,
        signedIn: signedIn,
        startedFirst: true,
      );

      expect(tester.takeException(), isNull);
      expect(banner, findsOneWidget);

      if (!signedIn) await signIn(tester, page.repo);
      expect(routerOf(tester).state.uri.toString(), '/events/e-0');
      expect(banner, findsOneWidget);

      // It landed, so leaving ends it.
      routerOf(tester).go(AppRoutes.home);
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
    });
  }

  testWidgets("Open hands over the app's link, by the id the server gives "
      'itself, and the banner stays', (tester) async {
    // The address says s1. The server's own id is what another app knows
    // it by, so the link names that.
    final page = await loadAt(tester, eventLink, signedIn: true);
    expect(testServerIdentity().serverId, isNot('s1'));

    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(page.opened, [
      Uri.parse(
        'bge://server/${testServerIdentity().serverId}/event/e-0'
        '?address=${Uri.encodeQueryComponent(testServerUrl)}',
      ),
    ]);
    expect(page.opened.single.queryParametersAll['address'], [testServerUrl]);
    // Nothing says whether the app opened.
    expect(banner, findsOneWidget);
  });

  testWidgets("Open on a game's link hands over the game's", (tester) async {
    final page = await loadAt(tester, gameLink, signedIn: true);

    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(page.opened.single.scheme, 'bge');
    expect(page.opened.single.host, 'server');
    expect(page.opened.single.pathSegments, [
      testServerIdentity().serverId,
      'game',
      'g1',
    ]);
  });

  testWidgets('Open works before sign-in too', (tester) async {
    final page = await loadAt(tester, eventLink);

    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(page.opened.single.pathSegments.last, 'e-0');
    expect(banner, findsOneWidget);
  });

  testWidgets('an opener that throws raises nothing, and the banner stays', (
    tester,
  ) async {
    await loadAt(
      tester,
      eventLink,
      signedIn: true,
      openAppLink: (_) async => throw StateError('no handler'),
    );

    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(banner, findsOneWidget);
  });

  testWidgets('an opener that throws at once raises nothing either', (
    tester,
  ) async {
    await loadAt(
      tester,
      eventLink,
      signedIn: true,
      openAppLink: (_) => throw StateError('no handler'),
    );

    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(banner, findsOneWidget);
  });

  testWidgets('Dismiss hides it, and it stays hidden through sign-in', (
    tester,
  ) async {
    final page = await loadAt(tester, eventLink);
    expect(banner, findsOneWidget);

    await tester.tap(dismiss);
    await tester.pumpAndSettle();
    expect(banner, findsNothing);

    await signIn(tester, page.repo);

    expect(routerOf(tester).state.uri.toString(), '/events/e-0');
    expect(banner, findsNothing);
  });

  testWidgets("going to another page hides it, and the browser's Back to "
      "the event doesn't bring it back", (tester) async {
    final page = await loadAt(tester, eventLink, signedIn: true);
    expect(banner, findsOneWidget);

    routerOf(tester).go(AppRoutes.home);
    await tester.pumpAndSettle();
    expect(banner, findsNothing);

    await page.history.back();

    expect(routerOf(tester).state.uri.toString(), '/events/e-0');
    expect(banner, findsNothing);
  });

  testWidgets('a page of its own over the event hides it too', (tester) async {
    await loadAt(tester, eventLink, signedIn: true);

    routerOf(tester).go(AppRoutes.eventAvailabilityOf('e-0'));
    await tester.pumpAndSettle();

    expect(banner, findsNothing);
  });

  testWidgets('a tab change on the event keeps it', (tester) async {
    await loadAt(tester, eventLink, signedIn: true);
    // What the event's screen does as a tab settles: the same page, with
    // its tab in the query.
    final router = routerOf(tester)
      ..go(AppRoutes.eventDetailOf('e-0', tab: AppRoutes.eventPoolTab));
    await tester.pumpAndSettle();

    expect(router.state.uri.queryParameters, {'tab': 'pool'});
    expect(banner, findsOneWidget);
  });

  testWidgets('the pages passed through on the way to the link keep it', (
    tester,
  ) async {
    // Sign-in, then the privacy policy opened from it, then sign-in again:
    // none of them is the page the link names, which hasn't shown yet.
    final page = await loadAt(tester, eventLink);
    final router = routerOf(tester)..go(AppRoutes.privacyPolicy);
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), AppRoutes.privacyPolicy);

    router.go(AppRoutes.auth);
    await tester.pumpAndSettle();
    expect(banner, findsOneWidget);

    await signIn(tester, page.repo);

    expect(router.state.uri.toString(), '/events/e-0');
    expect(banner, findsOneWidget);
  });

  for (final location in [
    '/events/e-0',
    '/games/g1',
    '/server/s1/collection/u1',
    '/server/s1/household/h1/invite/abc',
    '/server/s1/event/e-0/rsvp/abc',
    '/household/h1',
  ]) {
    testWidgets('no banner for a page loaded at $location', (tester) async {
      final page = await loadAt(tester, location);
      expect(banner, findsNothing);

      await signIn(tester, page.repo);

      expect(banner, findsNothing);
    });
  }

  testWidgets("no banner in a browser on Windows, where the app doesn't "
      'take its links yet', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final page = await loadAt(tester, eventLink);
      expect(banner, findsNothing);

      await signIn(tester, page.repo);

      expect(routerOf(tester).state.uri.toString(), '/events/e-0');
      expect(banner, findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a native start, at the splash, shows no banner', (tester) async {
    final page = await loadAt(tester, AppRoutes.splash);
    expect(banner, findsNothing);

    await signIn(tester, page.repo);
    routerOf(tester).go('/events/e-0');
    await tester.pumpAndSettle();

    expect(banner, findsNothing);
  });

  testWidgets('a screen reader reaches the banner above the page', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await loadAt(tester, eventLink, signedIn: true);

      expect(find.bySemanticsLabel(message), findsOneWidget);
      expect(
        tester.getSemantics(open),
        isSemantics(label: 'Open in app', isButton: true, hasTapAction: true),
      );
    } finally {
      handle.dispose();
    }
  });
}
