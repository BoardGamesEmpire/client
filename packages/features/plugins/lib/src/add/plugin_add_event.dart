sealed class PluginAddEvent {
  const PluginAddEvent();
}

/// Asks the user for a file.
final class PluginAddFileRequested extends PluginAddEvent {
  const PluginAddFileRequested();
}

/// Posts the plugin artifact at [url], or the chosen file when there is none.
/// Also how one that was not answered is sent again.
final class PluginAddSubmitted extends PluginAddEvent {
  const PluginAddSubmitted({required this.sha256, this.url});

  /// The checksum, trimmed and in lower case.
  final String sha256;

  final String? url;
}

/// Stops the post under way.
final class PluginAddCancelled extends PluginAddEvent {
  const PluginAddCancelled();
}

/// Asks whether a post that was not answered came through after all.
final class PluginAddCheckRequested extends PluginAddEvent {
  const PluginAddCheckRequested();
}

/// The form changed, so what was said of the last post is about something
/// else.
final class PluginAddEdited extends PluginAddEvent {
  const PluginAddEdited();
}
