import 'package:models/domain.dart' show ResourceType;

/// The resource types the server logs page asks the caller-access reader
/// about (#1527).
///
/// The composition roots hand this to `CallerAccessInstaller`, so the session
/// asks the server once about exactly the types these screens gate on.
const Set<ResourceType> serverLogsResourceTypes = {ResourceType.serverLog};
