import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:l10n_test_support/l10n_test_support.dart';

/// The #33 key-coverage check for the plugin feature's ARB files, on the same
/// policy as every other feature package (see l10n_test_support's README):
/// template descriptions and locale declarations are hard failures, unknown
/// keys are hard failures, partial coverage is allowed and reported.
void main() {
  group('plugins ARB coverage', () {
    late ArbCoverageReport report;

    setUpAll(() {
      report = analyzeArbDirectory('lib/l10n', templateFileName: 'intl_en.arb');
    });

    test('the template defines a line for every place a plugin can stand '
        '(#238)', () {
      expect(
        report.templateKeys,
        containsAll(<String>[
          'pluginStateUninstalled',
          'pluginStateOff',
          'pluginStateOn',
          'pluginStateReviewPending',
          'pluginStateNeedsConfiguration',
          'pluginStateUnavailable',
        ]),
      );
    });

    // A separate process is not a security boundary, and no copy may read as
    // though it were one (#1267).
    test('no copy calls a plugin sandboxed, secure or isolated', () {
      final arb = jsonDecode(
        File('lib/l10n/intl_en.arb').readAsStringSync(),
      ) as Map<String, dynamic>;
      final claims = RegExp('sandbox|secure|isolat', caseSensitive: false);

      expect([
        for (final MapEntry(:key, :value) in arb.entries)
          if (!key.startsWith('@') && claims.hasMatch(value as String)) key,
      ], isEmpty);
    });

    test('every template key carries a translator description', () {
      expect(report.keysMissingDescription, isEmpty, reason: report.describe());
    });

    test('no non-template locale carries keys the template lacks', () {
      for (final locale in report.locales) {
        expect(locale.unknownKeys, isEmpty, reason: report.describe());
      }
    });

    test('declared @@locale values agree with their file names', () {
      for (final locale in report.locales) {
        expect(
          locale.declaredLocaleMatchesFileName,
          isTrue,
          reason: '${locale.fileName} declares ${locale.declaredLocale}',
        );
      }
    });
  });
}
