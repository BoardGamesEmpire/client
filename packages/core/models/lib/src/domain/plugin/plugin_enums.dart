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
