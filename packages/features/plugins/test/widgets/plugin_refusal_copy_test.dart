import 'package:flutter_test/flutter_test.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations_en.dart';
import 'package:plugins/plugins.dart';

void main() {
  final l10n = PluginsLocalizationsEn();

  String copy(
    PluginRefusalCode code, {
    String? reason,
    String? subject,
    List<String> names = const [],
    List<PluginManifestIssue> issues = const [],
  }) => pluginRefusalCopy(
    l10n,
    PluginRefusal(
      code: code,
      reason: reason,
      subject: subject,
      names: names,
      issues: issues,
    ),
  );

  /// The refusals that all mean the review is out of date.
  const outOfDate = {
    PluginRefusalCode.advisoryConfirmation,
    PluginRefusalCode.criticalConfirmation,
    PluginRefusalCode.staticAnalysis,
    PluginRefusalCode.consentStale,
    PluginRefusalCode.consentLocale,
    PluginRefusalCode.installConflict,
    PluginRefusalCode.reinstallConflict,
  };

  /// As [outOfDate], for what was answered after the install.
  const answersOutOfDate = {
    PluginRefusalCode.consentRequiredSet,
    PluginRefusalCode.consentAnswer,
    PluginRefusalCode.unitOff,
  };

  test('every code has words of its own, but for those that mean what was '
      'read is out of date', () {
    final own = [
      for (final code in PluginRefusalCode.values)
        if (!outOfDate.contains(code) && !answersOutOfDate.contains(code))
          copy(code),
    ];

    expect(own.where((text) => text.trim().isEmpty), isEmpty);
    expect(own.toSet(), hasLength(own.length));
    expect(outOfDate.map(copy).toSet(), hasLength(1));
    expect(own, isNot(contains(copy(PluginRefusalCode.consentStale))));
    expect(answersOutOfDate.map(copy).toSet(), hasLength(1));
    expect(own, isNot(contains(copy(PluginRefusalCode.unitOff))));
  });

  for (final (code, reasons) in [
    (
      PluginRefusalCode.archiveRefused,
      [
        'not-gzip',
        'corrupt',
        'entry-type',
        'unsafe-path',
        'top-level',
        'entry-count',
        'extracted-size',
        'required-file',
        'manifest-slug',
        'manifest-size',
      ],
    ),
    (
      PluginRefusalCode.linkRefused,
      [
        'invalid-link',
        'blocked-by-policy',
        'redirect-blocked',
        'too-many-redirects',
      ],
    ),
    (
      PluginRefusalCode.downloadFailed,
      ['upstream-status', 'unreachable', 'timeout'],
    ),
  ]) {
    test('$code says which of its reasons it is, and has words for one it '
        "doesn't know", () {
      final texts = [
        for (final reason in [...reasons, 'something-new'])
          copy(code, reason: reason, subject: '404'),
      ];

      expect(texts.toSet(), hasLength(texts.length));
      expect(texts.last, copy(code));
    });
  }

  test('names what the refusal is about', () {
    expect(
      copy(
        PluginRefusalCode.downloadFailed,
        reason: 'upstream-status',
        subject: '404',
      ),
      contains('404'),
    );
    expect(
      copy(PluginRefusalCode.dataGatewayNameConflict, subject: 'BGG'),
      'Another DataGateway is already named BGG. Rename it, then come back '
      'here.',
    );
    expect(
      copy(PluginRefusalCode.unknownCorePermission, names: ['a:b', 'c:d']),
      contains('a:b, c:d'),
    );
    expect(
      copy(PluginRefusalCode.tooLarge, subject: '52428800'),
      contains('50 MiB'),
    );
    expect(copy(PluginRefusalCode.tooLarge), contains('100 MiB'));
  });

  test('only the server is told to do what a server admin can (#801)', () {
    String at(PluginUnit unit, PluginRefusalCode code) =>
        pluginRefusalCopyAt(l10n, PluginRefusal(code: code), unit);
    const unusable = PluginRefusalCode.settingsUnusable;

    expect(
      at(const PluginServerUnit(), unusable),
      l10n.pluginRefusedSettingsUnusable,
    );
    for (final unit in const [
      PluginHouseholdUnit('household-1'),
      PluginUserUnit(),
    ]) {
      expect(at(unit, unusable), l10n.pluginUnitSettingsUnusable);
      expect(
        at(unit, PluginRefusalCode.settingsInvalid),
        l10n.pluginRefusedSettingsInvalid,
      );
    }
  });

  for (final (code, words) in [
    (
      PluginRefusalCode.serverSettingsRequired,
      "A server admin has to fix this plugin's settings first.",
    ),
    (
      PluginRefusalCode.unitSettingsRequired,
      'This plugin needs settings before you can switch it on.',
    ),
    (PluginRefusalCode.settingsInvalid, 'Some settings need fixing.'),
    (
      PluginRefusalCode.settingsUndeclared,
      'This version of the plugin has no settings.',
    ),
    (
      PluginRefusalCode.settingsUnusable,
      "This version's settings can't be used. Another version has to be "
          'installed.',
    ),
    (
      PluginRefusalCode.pluginChanged,
      'This plugin changed while you were editing. Check its settings and '
          'save again.',
    ),
    (
      PluginRefusalCode.manifestUnreadable,
      "The server can't read this plugin. A server admin has to fix that.",
    ),
    (
      PluginRefusalCode.neverSwitchedOn,
      'Switch this plugin on first. Its settings are saved with that.',
    ),
  ]) {
    test('words $code (#1241)', () {
      expect(copy(code), words);
    });
  }

  for (final (code, words) in [
    for (final code in answersOutOfDate)
      (
        code,
        'This plugin changed while you were reading. Check it and choose '
            'again.',
      ),
    (
      PluginRefusalCode.consentUngrantable,
      "A permission can't be allowed here. A server admin or a plugin update "
          'has to fix it.',
    ),
    (
      PluginRefusalCode.consentNoUserScope,
      "This plugin asks nothing of you, so there's nothing to switch on.",
    ),
    (
      PluginRefusalCode.unitScope,
      "This plugin works for the whole server, so a household can't decide "
          'about it.',
    ),
  ]) {
    test('words $code (#237)', () {
      expect(copy(code), words);
    });
  }

  test("lists what is wrong with a manifest, in the server's words", () {
    expect(
      copy(
        PluginRefusalCode.manifestInvalid,
        issues: const [
          PluginManifestIssue(
            code: 'EXECUTION_MODE_UNSUPPORTED',
            path: 'executionMode',
            message:
                'This plugin asks to run in its own process, and plugins of '
                "the 'storage-driver' category can't run that way yet.",
          ),
        ],
      ),
      "This plugin's manifest can't be used on this server:\n"
      '• This plugin asks to run in its own process, and plugins of the '
      "'storage-driver' category can't run that way yet. (executionMode, "
      'EXECUTION_MODE_UNSUPPORTED)',
    );
  });

  test('counts the manifest problems past the tenth', () {
    final text = copy(
      PluginRefusalCode.manifestInvalid,
      issues: [
        for (var i = 0; i < 12; i++)
          PluginManifestIssue(code: 'C$i', path: 'p$i', message: 'm$i'),
      ],
    );

    expect(text, contains('m9 (p9, C9)'));
    expect(text, isNot(contains('m10')));
    expect(text, endsWith('2 more problems'));
  });

  test('a file size is rounded up to a tenth', () {
    const limit = PluginArtifactRemoteDataSource.maxArtifactBytes;

    expect(pluginFileSize(l10n, 1), '1 byte');
    expect(pluginFileSize(l10n, 1023), '1023 bytes');
    expect(pluginFileSize(l10n, 1536), '1.5 KiB');
    expect(pluginFileSize(l10n, limit), '100 MiB');
    expect(pluginFileSize(l10n, limit + 1), '100.1 MiB');
  });
}
