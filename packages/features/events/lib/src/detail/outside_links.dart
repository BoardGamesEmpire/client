/// Opening an event's venue in a maps app, and its link outside the app
/// (#526).
///
/// A venue is free text, so it opens as a search, never as directions: those
/// to "the kitchen table" would lead somewhere meaningless. Each platform
/// gets its own maps app:
///
/// - Android a `geo:` search, which the user's own choice of maps app takes,
///   and Google Maps in the browser where there is none;
/// - macOS Apple Maps;
/// - iOS Apple Maps, or the app the user picks from [mapsAppsToAskBetween],
///   since iOS has no address that opens whichever one they prefer;
/// - Windows, Linux and the web Google Maps in the browser.
///
/// On the web nothing may be awaited between a press and its launch: a
/// browser opens a new tab only for a recent press. So [openVenueInMaps] and
/// [openOutside] launch in the turn they are called in, and [asksForMapsApp]
/// says without waiting whether there is anything to look up first.
///
/// The web is asked about before the platform everywhere here: a browser on
/// an iPhone reports iOS.
library;

import 'package:events/src/create/event_link.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:observability/observability.dart';
import 'package:url_launcher/url_launcher.dart';

final BgeLogger _log = BgeLogger('bge.events.outside_links');

/// The maps apps an iPhone's user is asked between, in the order they are
/// offered.
enum MapsApp {
  /// Apple Maps, always there to open: in a browser where it was removed.
  apple,

  /// Google Maps, where installed.
  google,

  /// Waze, where installed.
  waze,
}

/// Whether [mapsAppsToAskBetween] needs asking at all: on iOS, and not in a
/// browser there.
bool asksForMapsApp({@visibleForTesting bool web = kIsWeb}) =>
    !web && defaultTargetPlatform == TargetPlatform.iOS;

/// The maps apps to ask between; empty where there is nothing to ask, as
/// where only Apple Maps is installed.
///
/// iOS answers only for the schemes the app's `Info.plist` names under
/// `LSApplicationQueriesSchemes`, so an app added here is added there.
Future<List<MapsApp>> mapsAppsToAskBetween({
  @visibleForTesting bool web = kIsWeb,
}) async {
  if (!asksForMapsApp(web: web)) return const [];

  final (google, waze) = await (
    _isInstalled('comgooglemaps://'),
    _isInstalled('waze://'),
  ).wait;
  if (!google && !waze) return const [];
  return [
    MapsApp.apple,
    if (google) MapsApp.google,
    if (waze) MapsApp.waze,
  ];
}

/// Whether an app that opens [scheme] is installed. A lookup that fails
/// counts as no.
Future<bool> _isInstalled(String scheme) async {
  final uri = Uri.parse(scheme);
  try {
    return await canLaunchUrl(uri);
  } on Object catch (error, stackTrace) {
    _logFailure(
      'Looking for a maps app failed',
      error,
      stackTrace,
      uri,
    );
    return false;
  }
}

/// Searches for [venue] in a maps app, and answers whether something opened.
///
/// [app] is the user's answer on iOS; elsewhere it is ignored. [venue] must
/// have something in it. One too long for an address is cut to what fits.
///
/// [isStillWanted] is asked before the browser is tried in place of a missing
/// maps app: the wait to find that out is long enough to leave the page in.
/// Where it says no, nothing more opens, and the answer is true, since there
/// is no failure left to tell anyone about.
Future<bool> openVenueInMaps(
  String venue, {
  MapsApp? app,
  bool Function()? isStillWanted,
  @visibleForTesting bool web = kIsWeb,
}) {
  assert(venue.trim().isNotEmpty, 'A blank venue has nowhere to open.');
  // Line breaks and runs of spaces are how it was typed, not what it says.
  final words = venue.trim().replaceAll(_whitespace, ' ');

  if (web) return openOutside(_search(_google, words));
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => _openOnAndroid(words, isStillWanted),
    TargetPlatform.iOS => openOutside(
      _search(switch (app) {
        MapsApp.apple || null => _apple,
        MapsApp.google => _googleOnIos,
        MapsApp.waze => _waze,
      }, words),
    ),
    TargetPlatform.macOS => openOutside(_search(_apple, words)),
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.fuchsia => openOutside(_search(_google, words)),
  };
}

Future<bool> _openOnAndroid(
  String words,
  bool Function()? isStillWanted,
) async {
  if (await openOutside(_search(_geo, words))) return true;
  // No maps app is installed.
  if (!(isStillWanted?.call() ?? true)) return true;
  return openOutside(_search(_google, words));
}

/// [text] as a link the app may open, trimmed, or null: only a full http or
/// https one ([isFullLink]). The server, or an older client, may hold
/// anything as an event's link.
Uri? openableLinkOf(String text) {
  final link = text.trim();
  return isFullLink(link) ? Uri.parse(link) : null;
}

/// Opens [uri] in the platform's own app for it, and answers whether
/// something opened. A browser can't tell, and always answers that it did.
///
/// A failure is logged without [uri], which says where the user is going. A
/// platform's error may quote it, so only the error's kind is logged.
Future<bool> openOutside(Uri uri) async {
  try {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) {
      _log.info('Nothing opened an address', context: _schemeOf(uri));
    }
    return opened;
  } on Object catch (error, stackTrace) {
    _logFailure('Opening an address failed', error, stackTrace, uri);
    return false;
  }
}

void _logFailure(
  String message,
  Object error,
  StackTrace stackTrace,
  Uri uri,
) => _log.warn(
  message,
  stackTrace: stackTrace,
  context: {
    ..._schemeOf(uri),
    'error': '${error.runtimeType}',
    if (error is PlatformException) 'code': error.code,
  },
);

/// All of [uri] that a log may hold.
Map<String, dynamic> _schemeOf(Uri uri) => {'scheme': uri.scheme};

const _geo = 'geo:0,0?q=';
const _google = 'https://www.google.com/maps/search/?api=1&query=';
const _googleOnIos = 'comgooglemaps://?q=';

/// The older form of Apple's address. The one it documents now needs iOS 18.4
/// or macOS 15.4, and the app runs on earlier ones.
const _apple = 'https://maps.apple.com/?q=';
const _waze = 'https://waze.com/ul?q=';

/// The longest address Google Maps takes, kept to for all of them.
const _longestAddress = 2048;

final _whitespace = RegExp(r'\s+');

/// The address that searches for [words] at [address], cut at a whole
/// character where it would be too long.
///
/// Built from the start up to the limit: dropping from the end and encoding
/// again would take far too long on a huge venue, and the server sets no
/// limit on one.
Uri _search(String address, String words) {
  final built = StringBuffer(address);
  for (final rune in words.runes) {
    final encoded = _encode(String.fromCharCode(rune));
    if (built.length + encoded.length > _longestAddress) break;
    built.write(encoded);
  }
  return Uri.parse(built.toString());
}

/// [character] percent-encoded, parentheses too: bare ones mark a label in a
/// `geo:` address.
String _encode(String character) => switch (character) {
  '(' => '%28',
  ')' => '%29',
  _ => Uri.encodeComponent(character),
};
