import 'dart:async';

import 'package:events/src/detail/outside_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:observability/observability.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../support/fake_url_launcher.dart';

/// Opening a venue in a maps app, and a link outside the app (#526).
void main() {
  const venue = '12 High St, Leeds';
  const encoded = '12%20High%20St%2C%20Leeds';
  const google = 'https://www.google.com/maps/search/?api=1&query=';
  const apple = 'https://maps.apple.com/?q=';
  const geo = 'geo:0,0?q=';

  late FakeUrlLauncher launcher;

  setUp(() => launcher = useFakeUrlLauncher());

  /// Runs [body] as on [platform].
  Future<void> on(TargetPlatform platform, Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// What [address] searches for, decoded.
  String searchOf(String address) =>
      Uri.decodeComponent(address.split(RegExp('(q|query)=')).last);

  /// The one address opening [venue] launches: on [platform], as [app], and
  /// in a browser where [web].
  Future<String> addressFor(
    String venue, {
    TargetPlatform platform = TargetPlatform.android,
    MapsApp? app,
    bool web = false,
  }) async {
    launcher.launched.clear();
    await on(platform, () async {
      expect(await openVenueInMaps(venue, app: app, web: web), isTrue);
    });
    return launcher.launched.single;
  }

  /// The address of [venue] everywhere there is one of its own.
  Future<List<String>> everyAddressFor(String venue) async => [
    await addressFor(venue),
    await addressFor(venue, web: true),
    for (final app in MapsApp.values)
      await addressFor(venue, platform: TargetPlatform.iOS, app: app),
  ];

  group('opens a search for the venue', () {
    for (final (platform, address) in [
      (TargetPlatform.android, geo),
      (TargetPlatform.iOS, apple),
      (TargetPlatform.macOS, apple),
      (TargetPlatform.windows, google),
      (TargetPlatform.linux, google),
    ]) {
      test('on ${platform.name}', () async {
        expect(
          await addressFor(venue, platform: platform),
          '$address$encoded',
        );
        expect(launcher.modes, [PreferredLaunchMode.externalApplication]);
      });
    }

    test('on the web, an iPhone included', () async {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
        expect(
          await addressFor(venue, platform: platform, web: true),
          '$google$encoded',
        );
      }
      expect(
        launcher.modes,
        everyElement(PreferredLaunchMode.externalApplication),
      );
    });
  });

  for (final (how, opens) in <(String, bool Function(String))>[
    ('answers false', (url) => !url.startsWith('geo:')),
    (
      'throws',
      (url) => url.startsWith('geo:')
          ? throw PlatformException(code: 'ACTIVITY_NOT_FOUND')
          : true,
    ),
  ]) {
    test('Android with no maps app opens Google Maps on the web, where geo '
        '$how', () async {
      launcher.opens = opens;
      await on(TargetPlatform.android, () async {
        expect(await openVenueInMaps(venue), isTrue);
      });
      expect(launcher.launched, ['$geo$encoded', '$google$encoded']);
    });
  }

  group('on iOS', () {
    test('with neither Google Maps nor Waze there is nothing to ask', () async {
      await on(TargetPlatform.iOS, () async {
        expect(asksForMapsApp(), isTrue);
        expect(await mapsAppsToAskBetween(), isEmpty);
      });
      expect(launcher.asked, ['comgooglemaps://', 'waze://']);
    });

    test('Apple Maps comes first, then each one installed', () async {
      await on(TargetPlatform.iOS, () async {
        launcher.installed = {'waze'};
        expect(await mapsAppsToAskBetween(), [MapsApp.apple, MapsApp.waze]);
        launcher.installed = {'comgooglemaps'};
        expect(await mapsAppsToAskBetween(), [MapsApp.apple, MapsApp.google]);
        launcher.installed = {'waze', 'comgooglemaps'};
        expect(await mapsAppsToAskBetween(), [
          MapsApp.apple,
          MapsApp.google,
          MapsApp.waze,
        ]);
      });
    });

    test('a lookup that throws counts as not installed', () async {
      launcher
        ..holdCanLaunch = (Completer<void>()
          ..completeError(PlatformException(code: 'channel-error')))
        ..installed = {'waze', 'comgooglemaps'};
      await on(TargetPlatform.iOS, () async {
        expect(await mapsAppsToAskBetween(), isEmpty);
      });
    });

    test('each app opens at its own address', () async {
      for (final (app, address) in [
        (MapsApp.apple, apple),
        (MapsApp.google, 'comgooglemaps://?q='),
        (MapsApp.waze, 'https://waze.com/ul?q='),
      ]) {
        expect(
          await addressFor(venue, platform: TargetPlatform.iOS, app: app),
          '$address$encoded',
        );
      }
    });
  });

  test('nothing is looked up anywhere else', () async {
    launcher.installed = {'waze', 'comgooglemaps'};
    for (final platform in TargetPlatform.values) {
      if (platform == TargetPlatform.iOS) continue;
      await on(platform, () async {
        expect(asksForMapsApp(), isFalse);
        expect(await mapsAppsToAskBetween(), isEmpty);
      });
    }
    await on(TargetPlatform.iOS, () async {
      expect(asksForMapsApp(web: true), isFalse);
      expect(await mapsAppsToAskBetween(web: true), isEmpty);
    });
    expect(launcher.asked, isEmpty);
  });

  test('the whole venue is sent', () async {
    const awkward = "  Ana's (upstairs) & Co #3 + ü\nLeeds ";

    for (final address in await everyAddressFor(awkward)) {
      expect(searchOf(address), "Ana's (upstairs) & Co #3 + ü Leeds");
    }
    // Decoding hides whether these were encoded, and bare ones would mark a
    // label in a geo address.
    expect(
      await addressFor(awkward),
      allOf(
        contains('%28upstairs%29'),
        isNot(contains('(')),
        isNot(contains(')')),
      ),
    );
  });

  group('a very long venue is cut to fit', () {
    for (final character in ['é', '😀']) {
      test('at a whole $character', () async {
        final long = character * 3000;
        for (final address in await everyAddressFor(long)) {
          expect(address.length, lessThanOrEqualTo(2048));
          // As much of it as fits, not some token part.
          expect(address.length, greaterThan(2048 - 12));
          final sent = searchOf(address);
          expect(long, startsWith(sent));
          expect(sent, isNot(contains('\u{fffd}')));
        }
      });
    }

    test('without holding the app up', () async {
      final watch = Stopwatch()..start();
      await addressFor('a' * 1000000);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });

  test('nothing opening answers false', () async {
    for (final opens in <bool Function(String)>[
      (_) => false,
      (_) => throw PlatformException(code: 'failed'),
    ]) {
      launcher.opens = opens;
      for (final platform in TargetPlatform.values) {
        await on(platform, () async {
          expect(await openVenueInMaps(venue), isFalse);
        });
      }
      expect(await openOutside(Uri.parse('https://example.com')), isFalse);
    }
  });

  test('a failure is logged without the venue or the link', () async {
    final records = <String>[];
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen((record) {
      final context = switch (record.object) {
        ContextLogMessage(:final context) => context,
        _ => null,
      };
      records.add('${record.message} ${record.error} $context');
    });
    addTearDown(() async {
      Logger.root.level = level;
      await subscription.cancel();
    });
    launcher.opens = (url) => throw PlatformException(
      code: 'ACTIVITY_NOT_FOUND',
      message: 'No Activity found to handle intent { $url }',
    );

    await on(TargetPlatform.android, () => openVenueInMaps(venue));
    await openOutside(Uri.parse('https://example.com/secret'));

    expect(records, isNotEmpty);
    expect(records.join(), contains('ACTIVITY_NOT_FOUND'));
    for (final private in ['High', 'Leeds', 'example.com', 'secret']) {
      expect(records.join(), isNot(contains(private)));
    }
  });

  group('openableLinkOf', () {
    test('is the link, trimmed', () {
      expect(
        openableLinkOf('https://example.com/a'),
        Uri.parse('https://example.com/a'),
      );
      expect(
        openableLinkOf('  http://example.com '),
        Uri.parse('http://example.com'),
      );
    });

    for (final text in [
      'example.com',
      'javascript:alert(1)',
      'ftp://example.com',
      'the back room',
      '',
    ]) {
      test('is null for "$text"', () => expect(openableLinkOf(text), isNull));
    }
  });

  test('a link opens outside the app', () async {
    expect(await openOutside(Uri.parse('https://example.com/a?b=c')), isTrue);
    expect(launcher.launched, ['https://example.com/a?b=c']);
    expect(launcher.modes, [PreferredLaunchMode.externalApplication]);
  });

  test('on the web the launch is in the same turn as the call', () async {
    final opened = openVenueInMaps(venue, web: true);
    expect(launcher.launched, ['$google$encoded']);
    await opened;

    final link = openOutside(Uri.parse('https://example.com'));
    expect(launcher.launched, hasLength(2));
    await link;
  });
}
