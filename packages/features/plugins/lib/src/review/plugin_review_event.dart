sealed class PluginReviewEvent {
  const PluginReviewEvent();
}

/// Reads what installing the plugin means: as the page opens, after a read that
/// failed, and again over a review on screen, which stays meanwhile.
final class PluginReviewLoadRequested extends PluginReviewEvent {
  const PluginReviewLoadRequested();
}

/// Runs the advisory check again.
final class PluginReviewCheckRequested extends PluginReviewEvent {
  const PluginReviewCheckRequested();
}

/// Installs the plugin. Sent only once every name the review asks for has been
/// retyped, and the box that goes on without the advisory check ticked where
/// there is one.
final class PluginReviewInstallRequested extends PluginReviewEvent {
  const PluginReviewInstallRequested();
}

/// Something was typed or ticked, so what was said of the last press is done
/// with.
final class PluginReviewEdited extends PluginReviewEvent {
  const PluginReviewEdited();
}
