/// What kind of thing a plugin adds (#238).
///
/// Mirrors the backend's `PluginCategory`. A plugin manifest spells the same
/// names in kebab case.
enum PluginCategory {
  dataGateway,
  notificationChannel,
  storageDriver,
  mediaIntegration,
  feedbackSink,
  analyticsSink,
  observability,
  backupSink,
  calendarSync,
  recommendationEngine,
  eventHook,

  /// A category this client does not know.
  unknown;

  /// Reads the inventory's spelling or a manifest's, degrading to [unknown]
  /// for a name this client does not know.
  static PluginCategory fromWire(String? name) => switch (name) {
    'DataGateway' || 'data-gateway' => PluginCategory.dataGateway,
    'NotificationChannel' ||
    'notification-channel' => PluginCategory.notificationChannel,
    'StorageDriver' || 'storage-driver' => PluginCategory.storageDriver,
    'MediaIntegration' ||
    'media-integration' => PluginCategory.mediaIntegration,
    'FeedbackSink' || 'feedback-sink' => PluginCategory.feedbackSink,
    'AnalyticsSink' || 'analytics-sink' => PluginCategory.analyticsSink,
    'Observability' || 'observability' => PluginCategory.observability,
    'BackupSink' || 'backup-sink' => PluginCategory.backupSink,
    'CalendarSync' || 'calendar-sync' => PluginCategory.calendarSync,
    'RecommendationEngine' ||
    'recommendation-engine' => PluginCategory.recommendationEngine,
    'EventHook' || 'event-hook' => PluginCategory.eventHook,
    _ => PluginCategory.unknown,
  };
}

/// Whether a plugin serves the whole server or each household that switches it
/// on (#238).
enum PluginScope {
  server,
  household,

  /// A scope this client does not know.
  unknown;

  /// Reads the inventory's spelling or a manifest's, degrading to [unknown].
  static PluginScope fromWire(String? name) => switch (name) {
    'Server' || 'server' => PluginScope.server,
    'Household' || 'household' => PluginScope.household,
    _ => PluginScope.unknown,
  };
}

/// One of the server's processes that loads plugins (#238).
enum PluginProcessRole {
  api,
  coordinator,

  /// A process this client does not know.
  unknown;

  static PluginProcessRole fromWire(String? name) => switch (name) {
    'api' => PluginProcessRole.api,
    'coordinator' => PluginProcessRole.coordinator,
    _ => PluginProcessRole.unknown,
  };
}

/// How a plugin's code is run (#1267): inside the server's own process, or in
/// a child process of the server's. A separate process is not a security
/// boundary.
enum PluginExecutionMode {
  inProcess,
  separateProcess,

  /// A mode this client does not know.
  unknown;

  static PluginExecutionMode fromWire(String? name) => switch (name) {
    'InProcess' => PluginExecutionMode.inProcess,
    'SeparateProcess' => PluginExecutionMode.separateProcess,
    _ => PluginExecutionMode.unknown,
  };

  /// The mode as the server spells it.
  ///
  /// [unknown] has none and throws: a client must not send a mode it could not
  /// read.
  String get wireName => switch (this) {
    PluginExecutionMode.inProcess => 'InProcess',
    PluginExecutionMode.separateProcess => 'SeparateProcess',
    PluginExecutionMode.unknown => throw StateError(
      'An unknown execution mode has no wire name',
    ),
  };
}

/// Where a plugin stands for the whole server: the server's own reading of the
/// Server switch, the permissions agreed to and the settings (#238).
enum PluginUnitState {
  /// The Server switch is off, or the plugin is uninstalled.
  off,
  on,

  /// Running on what was agreed, with a permission left to review.
  reviewPending,

  /// Switched on, and missing a setting or secret it can't run without.
  needsConfiguration,

  /// Switched on, but the server can't use its manifest or its settings.
  unavailable,

  /// A state this client does not know.
  unknown;

  static PluginUnitState fromWire(String? code) => switch (code) {
    'off' => PluginUnitState.off,
    'on' => PluginUnitState.on,
    'review_pending' => PluginUnitState.reviewPending,
    'needs_configuration' => PluginUnitState.needsConfiguration,
    'unavailable' => PluginUnitState.unavailable,
    _ => PluginUnitState.unknown,
  };
}

/// What keeps a plugin from running at a unit whatever the switches say
/// (#237).
enum PluginDormancy {
  /// The server can't run it there, which only a server admin can change.
  unavailable,

  /// It lacks a setting or secret it can't run without.
  needsConfiguration,

  /// A cause this client does not know.
  unknown;

  static PluginDormancy fromWire(String? code) => switch (code) {
    'unavailable' => PluginDormancy.unavailable,
    'needs_configuration' => PluginDormancy.needsConfiguration,
    _ => PluginDormancy.unknown,
  };
}

/// Why a plugin doesn't have a permission it asks for, seen from one unit
/// (#237, #801).
enum PluginConsentKind {
  /// Nobody has answered yet.
  neverAsked,

  /// The unit said no.
  refused,

  /// No answer can give it, until a server admin or a plugin update changes
  /// something.
  ungrantable,

  /// The unit allowed it, and its risk has risen since.
  riskRaised,

  /// Somebody else decides it: a server admin, seen from a household or a
  /// user.
  outstandingElsewhere,

  /// A reason this client does not know.
  unknown;

  static PluginConsentKind fromWire(String? code) => switch (code) {
    'never_asked' => PluginConsentKind.neverAsked,
    'refused' => PluginConsentKind.refused,
    'ungrantable' => PluginConsentKind.ungrantable,
    'risk_raised' => PluginConsentKind.riskRaised,
    'outstanding_elsewhere' => PluginConsentKind.outstandingElsewhere,
    _ => PluginConsentKind.unknown,
  };
}

/// Where the answer to one permission stands, seen from one unit (#237).
enum PluginConsentDecision {
  granted,
  denied,

  /// There is no answer that holds: none was given, or the one that was no
  /// longer covers the permission.
  pending,

  /// Each unit of another kind answers for itself, so there is no one answer
  /// from here.
  perUnit,

  /// An answer this client does not know.
  unknown;

  static PluginConsentDecision fromWire(String? code) => switch (code) {
    'granted' => PluginConsentDecision.granted,
    'denied' => PluginConsentDecision.denied,
    'pending' => PluginConsentDecision.pending,
    'per-unit' => PluginConsentDecision.perUnit,
    _ => PluginConsentDecision.unknown,
  };
}

/// Who agrees to a permission a plugin asks for (#236).
enum PluginConsentScope {
  /// A server admin, by installing the plugin.
  server,

  /// Each household, when it switches the plugin on.
  household,

  /// Each user, when they switch the plugin on.
  user,

  /// A scope this client does not know.
  unknown;

  static PluginConsentScope fromWire(String? name) => switch (name) {
    'server' => PluginConsentScope.server,
    'household' => PluginConsentScope.household,
    'user' => PluginConsentScope.user,
    _ => PluginConsentScope.unknown,
  };
}

/// What an advisory check came to (#236).
enum PluginAdvisoryOutcome {
  /// The list of known problems was read.
  checked,

  /// The plugin artifact doesn't say which versions it uses.
  noLockfile,

  /// It uses nothing the check looks up.
  nothingToCheck,

  /// The check could not run.
  failed,

  /// An outcome this client does not know.
  unknown;

  static PluginAdvisoryOutcome fromWire(String? name) => switch (name) {
    'Checked' => PluginAdvisoryOutcome.checked,
    'NoLockfile' => PluginAdvisoryOutcome.noLockfile,
    'NothingToCheck' => PluginAdvisoryOutcome.nothingToCheck,
    'Failed' => PluginAdvisoryOutcome.failed,
    _ => PluginAdvisoryOutcome.unknown,
  };
}

/// How bad a known security problem is, as its advisory rates it (#236).
enum PluginAdvisorySeverity {
  info,
  low,
  moderate,
  high,
  critical,

  /// A severity this client does not know.
  unknown;

  static PluginAdvisorySeverity fromWire(String? name) => switch (name) {
    'info' => PluginAdvisorySeverity.info,
    'low' => PluginAdvisorySeverity.low,
    'moderate' => PluginAdvisorySeverity.moderate,
    'high' => PluginAdvisorySeverity.high,
    'critical' => PluginAdvisorySeverity.critical,
    _ => PluginAdvisorySeverity.unknown,
  };
}

/// Whether a plugin with a plugin artifact's slug is on the server (#236).
enum PluginInstallState {
  /// It never was.
  none,
  installed,
  uninstalled,

  /// A state this client does not know.
  unknown;

  static PluginInstallState fromWire(String? name) => switch (name) {
    'none' => PluginInstallState.none,
    'installed' => PluginInstallState.installed,
    'uninstalled' => PluginInstallState.uninstalled,
    _ => PluginInstallState.unknown,
  };
}
