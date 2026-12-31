import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

/// A platform that opens addresses by noting them (#526).
class FakeUrlLauncher extends UrlLauncherPlatform {
  /// Every address launched, whether or not it opened.
  final List<String> launched = [];

  /// How each of [launched] was to open.
  final List<PreferredLaunchMode> modes = [];

  /// Every address asked about, to see whether an app opens it.
  final List<String> asked = [];

  /// The schemes an installed app opens.
  Set<String> installed = {};

  /// Whether an address opens. May throw, as a platform does.
  bool Function(String url) opens = (_) => true;

  /// While set, an answer about an installed app waits for it.
  Completer<void>? holdCanLaunch;

  /// While set, a launch is noted, and then waits for it.
  Completer<void>? holdLaunch;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async {
    asked.add(url);
    await holdCanLaunch?.future;
    return installed.contains(url.split(':').first);
  }

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    modes.add(options.mode);
    await holdLaunch?.future;
    return opens(url);
  }
}

/// Installs a [FakeUrlLauncher] for the test, and puts the old one back after
/// it.
FakeUrlLauncher useFakeUrlLauncher() {
  final before = UrlLauncherPlatform.instance;
  addTearDown(() => UrlLauncherPlatform.instance = before);
  final fake = FakeUrlLauncher();
  UrlLauncherPlatform.instance = fake;
  return fake;
}
