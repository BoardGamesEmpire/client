import 'package:models/domain.dart';
import 'package:test/test.dart';

PluginConsentEntry _entry(PluginConsentKind kind, {bool required = true}) =>
    PluginConsentEntry(
      slug: 'game:read',
      kind: kind,
      required: required,
      riskLevel: RiskLevel.low,
      reason: 'To read games',
    );

PluginUnitRow _row({
  bool anchored = false,
  PluginConsentStanding consent = const PluginConsentStanding(),
  String? displayName = 'BoardGameGeek',
}) => PluginUnitRow(
  id: 'plugin-1',
  slug: 'alice.bgg',
  category: PluginCategory.dataGateway,
  scope: PluginScope.server,
  serverEnabled: true,
  anchored: anchored,
  enabled: false,
  displayName: displayName,
  standing: PluginUnitStanding(state: PluginUnitState.off, consent: consent),
);

/// Which plugins a user has a say in, and whose turn a review is (#801).
void main() {
  test('a plugin is called by its slug when its manifest can not be read', () {
    expect(_row().label, 'BoardGameGeek');
    expect(_row(displayName: null).label, 'alice.bgg');
  });

  test('a plugin concerns the user once they have switched it on, whatever it '
      'asks now', () {
    expect(_row().concernsUser, isFalse);
    expect(_row(anchored: true).concernsUser, isTrue);
  });

  test('a plugin concerns the user when it asks something of them, required '
      'or not, and not when it only waits for somebody else', () {
    for (final kind in PluginConsentKind.values) {
      final concerns = kind != PluginConsentKind.outstandingElsewhere;
      expect(
        _row(
          consent: PluginConsentStanding(outstanding: [_entry(kind)]),
        ).concernsUser,
        concerns,
        reason: '$kind, required',
      );
      expect(
        _row(
          consent: PluginConsentStanding(
            optionalOff: [_entry(kind, required: false)],
          ),
        ).concernsUser,
        concerns,
        reason: '$kind, optional',
      );
    }
  });

  test('a review waits for the unit while one thing that holds it is the '
      "unit's to answer", () {
    bool waits({
      List<PluginConsentKind> outstanding = const [],
      List<PluginConsentKind> optionalOff = const [],
    }) => PluginConsentStanding(
      outstanding: [for (final kind in outstanding) _entry(kind)],
      optionalOff: [
        for (final kind in optionalOff) _entry(kind, required: false),
      ],
    ).waitsForUnit;

    expect(
      waits(
        outstanding: [
          PluginConsentKind.outstandingElsewhere,
          PluginConsentKind.ungrantable,
        ],
      ),
      isFalse,
    );
    for (final kind in [
      PluginConsentKind.neverAsked,
      PluginConsentKind.refused,
      PluginConsentKind.riskRaised,
      // Not known to be anybody else's.
      PluginConsentKind.unknown,
    ]) {
      expect(
        waits(outstanding: [PluginConsentKind.outstandingElsewhere, kind]),
        isTrue,
        reason: '$kind',
      );
    }
    // An optional one holds the unit in review only when its risk went up.
    expect(waits(optionalOff: [PluginConsentKind.riskRaised]), isTrue);
    expect(
      waits(
        optionalOff: [PluginConsentKind.neverAsked, PluginConsentKind.refused],
      ),
      isFalse,
    );
  });
}
