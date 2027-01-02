import 'package:models/domain.dart';
import 'package:test/test.dart';

/// The inventory spells a category and a scope in PascalCase, a manifest in
/// kebab or lower case (#238).
void main() {
  test('a category reads from either spelling', () {
    const spellings = {
      PluginCategory.dataGateway: ['DataGateway', 'data-gateway'],
      PluginCategory.notificationChannel: [
        'NotificationChannel',
        'notification-channel',
      ],
      PluginCategory.storageDriver: ['StorageDriver', 'storage-driver'],
      PluginCategory.mediaIntegration: [
        'MediaIntegration',
        'media-integration',
      ],
      PluginCategory.feedbackSink: ['FeedbackSink', 'feedback-sink'],
      PluginCategory.analyticsSink: ['AnalyticsSink', 'analytics-sink'],
      PluginCategory.observability: ['Observability', 'observability'],
      PluginCategory.backupSink: ['BackupSink', 'backup-sink'],
      PluginCategory.calendarSync: ['CalendarSync', 'calendar-sync'],
      PluginCategory.recommendationEngine: [
        'RecommendationEngine',
        'recommendation-engine',
      ],
      PluginCategory.eventHook: ['EventHook', 'event-hook'],
    };
    expect(
      spellings.keys,
      {
        ...PluginCategory.values,
      }..remove(PluginCategory.unknown),
    );
    for (final MapEntry(key: category, value: names) in spellings.entries) {
      for (final name in names) {
        expect(PluginCategory.fromWire(name), category, reason: name);
      }
    }
  });

  test('a scope reads from either spelling', () {
    expect(PluginScope.fromWire('Server'), PluginScope.server);
    expect(PluginScope.fromWire('server'), PluginScope.server);
    expect(PluginScope.fromWire('Household'), PluginScope.household);
    expect(PluginScope.fromWire('household'), PluginScope.household);
  });

  test('a unit state reads from its code', () {
    expect(PluginUnitState.fromWire('off'), PluginUnitState.off);
    expect(PluginUnitState.fromWire('on'), PluginUnitState.on);
    expect(
      PluginUnitState.fromWire('review_pending'),
      PluginUnitState.reviewPending,
    );
    expect(
      PluginUnitState.fromWire('needs_configuration'),
      PluginUnitState.needsConfiguration,
    );
    expect(
      PluginUnitState.fromWire('unavailable'),
      PluginUnitState.unavailable,
    );
  });

  test('what a plugin artifact says reads from its wire names', () {
    expect(
      ['server', 'household', 'user'].map(PluginConsentScope.fromWire),
      [...PluginConsentScope.values]..remove(PluginConsentScope.unknown),
    );
    expect(
      [
        'Checked',
        'NoLockfile',
        'NothingToCheck',
        'Failed',
      ].map(PluginAdvisoryOutcome.fromWire),
      [...PluginAdvisoryOutcome.values]..remove(PluginAdvisoryOutcome.unknown),
    );
    expect(
      [
        'info',
        'low',
        'moderate',
        'high',
        'critical',
      ].map(PluginAdvisorySeverity.fromWire),
      [...PluginAdvisorySeverity.values]
        ..remove(PluginAdvisorySeverity.unknown),
    );
    expect(
      ['none', 'installed', 'uninstalled'].map(PluginInstallState.fromWire),
      [...PluginInstallState.values]..remove(PluginInstallState.unknown),
    );
  });

  test("a unit's standing reads from its codes (#237)", () {
    expect(
      ['unavailable', 'needs_configuration'].map(PluginDormancy.fromWire),
      [...PluginDormancy.values]..remove(PluginDormancy.unknown),
    );
    expect(
      [
        'never_asked',
        'refused',
        'ungrantable',
        'risk_raised',
        'outstanding_elsewhere',
      ].map(PluginConsentKind.fromWire),
      [...PluginConsentKind.values]..remove(PluginConsentKind.unknown),
    );
    expect(
      [
        'granted',
        'denied',
        'pending',
        'per-unit',
      ].map(PluginConsentDecision.fromWire),
      [...PluginConsentDecision.values]..remove(PluginConsentDecision.unknown),
    );
  });

  test('an execution mode reads from its wire name, and is sent by it '
      '(#1267)', () {
    const names = {
      PluginExecutionMode.inProcess: 'InProcess',
      PluginExecutionMode.separateProcess: 'SeparateProcess',
    };
    expect(
      names.keys,
      {...PluginExecutionMode.values}..remove(PluginExecutionMode.unknown),
    );
    for (final MapEntry(key: mode, value: name) in names.entries) {
      expect(PluginExecutionMode.fromWire(name), mode);
      expect(mode.wireName, name);
    }
    expect(
      () => PluginExecutionMode.unknown.wireName,
      throwsStateError,
    );
  });

  test('a name it does not know, or none, is unknown', () {
    for (final name in ['nonsense', null]) {
      expect(PluginCategory.fromWire(name), PluginCategory.unknown);
      expect(PluginScope.fromWire(name), PluginScope.unknown);
      expect(PluginProcessRole.fromWire(name), PluginProcessRole.unknown);
      expect(PluginExecutionMode.fromWire(name), PluginExecutionMode.unknown);
      expect(PluginUnitState.fromWire(name), PluginUnitState.unknown);
      expect(PluginConsentScope.fromWire(name), PluginConsentScope.unknown);
      expect(
        PluginAdvisoryOutcome.fromWire(name),
        PluginAdvisoryOutcome.unknown,
      );
      expect(
        PluginAdvisorySeverity.fromWire(name),
        PluginAdvisorySeverity.unknown,
      );
      expect(PluginInstallState.fromWire(name), PluginInstallState.unknown);
      expect(PluginDormancy.fromWire(name), PluginDormancy.unknown);
      expect(PluginConsentKind.fromWire(name), PluginConsentKind.unknown);
      expect(
        PluginConsentDecision.fromWire(name),
        PluginConsentDecision.unknown,
      );
    }
  });
}
