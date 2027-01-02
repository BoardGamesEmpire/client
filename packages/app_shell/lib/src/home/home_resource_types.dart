import 'package:models/domain.dart' show ResourceType;

/// The resource types the default home page's editor asks the caller-access
/// reader about (#1371).
///
/// The composition roots hand this to `CallerAccessInstaller`, so the session
/// asks the server once about exactly the types its admin dashboard section
/// gates on.
const Set<ResourceType> homeResourceTypes = {ResourceType.defaultHomeLayout};
