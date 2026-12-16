import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:household/household.dart';
import 'package:household/l10n/household_localizations.dart';
import 'package:models/domain.dart';

/// Pins the household and game pool reach copy (#123): every rung on the
/// ladder has a name and a line under it, and [Reach.unknown] has none.
void main() {
  group('householdReachCopy and gamePoolReachCopy', () {
    testWidgets('every ladder rung has household and game pool copy', (
      tester,
    ) async {
      late HouseholdLocalizations l10n;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: HouseholdLocalizations.localizationsDelegates,
          supportedLocales: HouseholdLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              l10n = HouseholdLocalizations.of(context);
              return const SizedBox();
            },
          ),
        ),
      );

      for (final reach in Reach.ladder) {
        for (final (name, copy) in [
          ('household', householdReachCopy(l10n, reach)),
          ('game pool', gamePoolReachCopy(l10n, reach)),
        ]) {
          expect(copy, isNotNull, reason: '$name $reach');
          expect(copy!.label, isNotEmpty, reason: '$name $reach label');
          expect(copy.detail, isNotEmpty, reason: '$name $reach detail');
        }
      }
      expect(householdReachCopy(l10n, Reach.unknown), isNull);
      expect(gamePoolReachCopy(l10n, Reach.unknown), isNull);
      expect(householdReachCopy(l10n, Reach.private)?.label, 'Members only');
      expect(
        gamePoolReachCopy(l10n, Reach.friends)?.detail,
        "Members' friends can open it too, and see only the games they could "
        'already see.',
      );
    });
  });
}
