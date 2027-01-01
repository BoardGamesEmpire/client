/// Where on screen the share sheet should point, in global logical pixels.
///
/// An iPad shows the sheet as a popover and needs something to attach it to.
/// A record and not a `Rect`, because this package is pure Dart.
typedef ShareAnchor = ({double left, double top, double width, double height});

/// How a [LinkShareSheet] was left.
enum LinkShareOutcome {
  /// The link was handed to an app.
  shared,

  /// The sheet was closed without choosing anything.
  dismissed,

  /// The platform doesn't say which of the two happened. Android says so
  /// only when an app was chosen.
  unknown,
}

/// The system's share sheet, for sending a link to someone (#525).
///
/// Registered only where the platform has one worth using: iOS and Android.
/// Where it isn't registered, a link is copied instead.
abstract interface class LinkShareSheet {
  /// Opens the sheet with [link], and completes once it has closed.
  ///
  /// [anchor] is what the sheet points at where it shows as a popover.
  ///
  /// Throws when the sheet can't open.
  Future<LinkShareOutcome> share(Uri link, {ShareAnchor? anchor});
}
