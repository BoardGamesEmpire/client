import 'package:models/domain.dart';
import 'package:test/test.dart';

const _permission = PluginRequestedPermission(
  slug: 'game:read',
  required: true,
  consentScope: PluginConsentScope.server,
  decidableByUnit: true,
  decision: PluginConsentDecision.pending,
  riskLevel: RiskLevel.critical,
  staleRisk: false,
  grantable: true,
  reason: 'To read games',
);

/// What a unit can answer, and with what (#237).
void main() {
  test('a permission can be answered only by who decides it, where allowing it '
      'can do something, at a risk the client can read', () {
    expect(_permission.answerable, isTrue);
    expect(_permission.copyWith(decidableByUnit: false).answerable, isFalse);
    expect(_permission.copyWith(grantable: false).answerable, isFalse);
    expect(
      _permission.copyWith(riskLevel: RiskLevel.unknown).answerable,
      isFalse,
    );
  });

  test('an answer carries the risk the permission was shown at', () {
    expect(
      PluginConsentAnswer.to(_permission, granted: false),
      const PluginConsentAnswer(
        slug: 'game:read',
        granted: false,
        shownRisk: RiskLevel.critical,
      ),
    );
  });
}
