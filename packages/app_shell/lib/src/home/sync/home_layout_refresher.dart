/// One read of the user's home layout, on demand (#1371): for the Customize
/// page as it opens, and after a change was discarded.
///
/// A class of its own because it is resolved from a container by type, where
/// every feature's callback would share one.
///
/// Absent from a container that reads no home layout at all; see
/// `HomeLayoutHydrateInstaller`.
class HomeLayoutRefresher {
  /// Wraps `pass`, which the session's rehydrator also runs, so a read from
  /// either reports the same way. `afterChange` backs [refreshAfterChange];
  /// without it, that is [refresh].
  const HomeLayoutRefresher(this._pass, {this._afterChange});

  final Future<void> Function() _pass;
  final Future<void> Function()? _afterChange;

  /// Runs one read, or joins the one running. Never throws: a failure is in
  /// the shared `HomeLayoutHydrationStatus`.
  Future<void> refresh() => _pass();

  /// Runs a read that starts after this call, waiting out one that is running.
  /// Never throws.
  ///
  /// For a change just discarded: a read that started before it leaves the
  /// user's own layout alone.
  Future<void> refreshAfterChange() => (_afterChange ?? _pass)();
}
