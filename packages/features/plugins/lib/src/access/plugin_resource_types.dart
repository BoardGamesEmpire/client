import 'package:models/domain.dart' show ResourceType;

/// The resource types the plugin screens ask the caller-access reader about
/// (#238).
///
/// The composition roots hand this to `CallerAccessInstaller`, so the session
/// asks the server once about exactly the types these screens gate their
/// controls on.
const Set<ResourceType> pluginResourceTypes = {ResourceType.plugin};
