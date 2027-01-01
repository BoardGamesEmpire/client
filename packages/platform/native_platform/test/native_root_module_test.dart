import 'package:di/di.dart';
import 'package:dio_network/dio_network.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/plugins.dart';
import 'package:interfaces/portability.dart';
import 'package:interfaces/services.dart';
import 'package:models/domain.dart';
import 'package:native_platform/native_platform.dart';
import 'package:native_platform/src/data_export/file_picker_user_data_export_sink.dart';
import 'package:native_platform/src/plugins/file_picker_plugin_artifact_picker.dart';
import 'package:native_platform/src/share/share_plus_link_share_sheet.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Tests for `registerNativeRootModule`'s registrations: the resolved
/// `BuildInfo` (#35), the durable `FeedbackSink` (#69), the lazy
/// device-global `ConnectivityService` (#9), and the
/// `PushNotificationService` null object (#15).
///
/// The module takes an injectable `BuildInfoReader` (defaulting to the
/// concrete `PackageInfoBuildInfoReader`) so this test drives it with a
/// stub instead of the real platform read. The reader is awaited and its
/// resolved value registered as a singleton. The connectivity factory seam
/// is injected likewise: the production `ConnectivityPlusService`
/// constructor touches the connectivity plugin, unavailable in the test VM.
class _StubBuildInfoReader implements BuildInfoReader {
  const _StubBuildInfoReader(this._info);
  final BuildInfo _info;

  @override
  Future<BuildInfo> read() async => _info;
}

class _FakeConnectivityService implements ConnectivityService, Disposable {
  bool disposed = false;

  @override
  ConnectivityState get current => ConnectivityState.online;

  @override
  Stream<ConnectivityState> watch() => Stream.value(ConnectivityState.online);

  @override
  Future<void> onDispose() async => disposed = true;
}

class _FixedDeviceInfoReader implements DeviceInfoReader {
  const _FixedDeviceInfoReader(this._info);
  final Map<String, String> _info;

  @override
  Map<String, String> read() => _info;
}

const _info = BuildInfo(
  version: '1.2.3',
  buildNumber: '42',
  appName: 'Board Games Empire',
  packageName: 'com.boardgamesempire.app',
);

void main() {
  test('registers the resolved BuildInfo into the container', () async {
    final container = DependencyContainerImpl();
    addTearDown(container.dispose);

    await registerNativeRootModule(
      container,
      buildInfoReader: const _StubBuildInfoReader(_info),
    );

    expect(container.get<BuildInfo>(), _info);
  });

  test('registers the durable FeedbackSink (#69) — lazily, no plugin '
      'call at registration', () async {
    final container = DependencyContainerImpl();
    addTearDown(container.dispose);

    await registerNativeRootModule(
      container,
      buildInfoReader: const _StubBuildInfoReader(_info),
    );

    // Registration succeeds in the plugin-less test VM because
    // FileFeedbackSink resolves its directory lazily at first persist.
    expect(container.isRegistered<FeedbackSink>(), isTrue);
    expect(container.get<FeedbackSink>(), isA<FileFeedbackSink>());
  });

  group('user data export (#48)', () {
    test('registers the export registry and a resolvable bundler', () async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
      );

      expect(container.get<UserDataExportRegistry>(), isNotNull);
      expect(container.get<UserDataExportBundler>(), isNotNull);
    });

    test('registers the collection and profile exporters, in the order the '
        'screen and the file list them (#48, #91)', () async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
      );

      expect(
        container.get<UserDataExportRegistry>().exporters.map((e) => e.key),
        ['gameCollection', 'profile'],
      );
    });

    test('registers the platform export sink (#92)', () async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
      );

      expect(
        container.get<UserDataExportSink>(),
        isA<FilePickerUserDataExportSink>(),
      );
    });
  });

  test('registers one plugin artifact picker (#236)', () async {
    final container = DependencyContainerImpl();
    addTearDown(container.dispose);

    await registerNativeRootModule(
      container,
      buildInfoReader: const _StubBuildInfoReader(_info),
    );

    final picker = container.get<PluginArtifactPicker>();
    expect(picker, isA<FilePickerPluginArtifactPicker>());
    expect(container.get<PluginArtifactPicker>(), same(picker));
  });

  group('sharing a link (#525)', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    const sheetPlatforms = {TargetPlatform.iOS, TargetPlatform.android};
    const nativePlatforms = [
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ];

    for (final platform in nativePlatforms) {
      final hasSheet = sheetPlatforms.contains(platform);

      test('${platform.name} registers the web page check, and '
          '${hasSheet ? 'the share sheet' : 'no share sheet'}', () async {
        debugDefaultTargetPlatformOverride = platform;
        final container = DependencyContainerImpl();
        addTearDown(container.dispose);

        await registerNativeRootModule(
          container,
          buildInfoReader: const _StubBuildInfoReader(_info),
        );

        final probe = container.get<WebPageProbe>();
        expect(probe, isA<WebPageProbeImpl>());
        expect(container.get<WebPageProbe>(), same(probe));
        expect(container.isRegistered<LinkShareSheet>(), hasSheet);
        if (hasSheet) {
          expect(
            container.get<LinkShareSheet>(),
            isA<SharePlusLinkShareSheet>(),
          );
        }
      });
    }
  });

  group('DeviceInfoReader registration (#324)', () {
    test('registers the native reader', () async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
      );

      expect(container.isRegistered<DeviceInfoReader>(), isTrue);
      expect(container.get<DeviceInfoReader>(), isA<NativeDeviceInfoReader>());
    });

    test('an injected reader is the one resolved', () async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);
      const injected = _FixedDeviceInfoReader({'operatingSystem': 'linux'});

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        deviceInfoReader: injected,
      );

      expect(container.get<DeviceInfoReader>(), same(injected));
    });
  });

  group('ConnectivityService registration (#9)', () {
    test('registers lazily — no construction at registration, singleton '
        'on resolution', () async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);
      var constructions = 0;

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        connectivityFactory: () {
          constructions++;
          return _FakeConnectivityService();
        },
      );

      expect(container.isRegistered<ConnectivityService>(), isTrue);
      expect(
        constructions,
        0,
        reason:
            'the plugin-touching constructor must not run at '
            'registration (defensive-module contract)',
      );

      final first = container.get<ConnectivityService>();
      final second = container.get<ConnectivityService>();

      expect(constructions, 1);
      expect(second, same(first));
    });

    test('container dispose drives Disposable.onDispose on the resolved '
        'service', () async {
      final container = DependencyContainerImpl();
      final service = _FakeConnectivityService();

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        connectivityFactory: () => service,
      );

      container.get<ConnectivityService>();
      await container.dispose();

      expect(service.disposed, isTrue);
    });

    test('an unresolved lazy registration is not constructed just to be '
        'disposed', () async {
      final container = DependencyContainerImpl();
      var constructions = 0;

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        connectivityFactory: () {
          constructions++;
          return _FakeConnectivityService();
        },
      );

      await container.dispose();

      expect(constructions, 0);
    });

    test('registers WellKnownClient lazily for server onboarding '
        '(#36)', () async {
      final container = DependencyContainerImpl();

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        connectivityFactory: _FakeConnectivityService.new,
      );

      expect(container.isRegistered<WellKnownClient>(), isTrue);
      expect(container.get<WellKnownClient>(), isA<WellKnownClientImpl>());
      expect(
        container.get<WellKnownClient>(),
        same(container.get<WellKnownClient>()),
      );
    });

    test('registers VersionNegotiator for server onboarding (#36)', () async {
      final container = DependencyContainerImpl();

      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        connectivityFactory: _FakeConnectivityService.new,
      );

      expect(container.isRegistered<VersionNegotiator>(), isTrue);
      expect(container.get<VersionNegotiator>(), isA<VersionNegotiatorImpl>());
    });
  });

  group('ServerOnboardingDeps registration (#216)', () {
    Future<DependencyContainerImpl> register() async {
      final container = DependencyContainerImpl();
      addTearDown(container.dispose);
      await registerNativeRootModule(
        container,
        buildInfoReader: const _StubBuildInfoReader(_info),
        connectivityFactory: _FakeConnectivityService.new,
      );
      return container;
    }

    test('registers ServerOnboardingDeps composed from the individual '
        'registrations', () async {
      final container = await register();

      final deps = container.get<ServerOnboardingDeps>();

      expect(deps.wellKnownClient, same(container.get<WellKnownClient>()));
      expect(deps.versionNegotiator, same(container.get<VersionNegotiator>()));
      expect(
        deps.connectivityService,
        same(container.get<ConnectivityService>()),
      );
      expect(deps.buildInfo, same(container.get<BuildInfo>()));
    });

    test('resolves the bundle once', () async {
      final container = await register();

      expect(
        container.get<ServerOnboardingDeps>(),
        same(container.get<ServerOnboardingDeps>()),
      );
    });
  });

  test('registers the PushNotificationService null object (#15) — '
      'replaced per platform by #111/#112', () async {
    final container = DependencyContainerImpl();
    addTearDown(container.dispose);

    await registerNativeRootModule(
      container,
      buildInfoReader: const _StubBuildInfoReader(_info),
      connectivityFactory: _FakeConnectivityService.new,
    );

    expect(container.isRegistered<PushNotificationService>(), isTrue);

    final service = container.get<PushNotificationService>();
    expect(service, isA<UnsupportedPushNotificationService>());
    expect(service.isPlatformSupported, isFalse);
  });
}
