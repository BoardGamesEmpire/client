/// [path] when it starts with `/` and not `//`, else null.
///
/// A server sends the client paths to resolve against its base URL. One that
/// names another host would send the request away from the server, so it is
/// dropped.
String? rootRelativePathOrNull(String? path) {
  if (path == null || !path.startsWith('/') || path.startsWith('//')) {
    return null;
  }
  return path;
}
