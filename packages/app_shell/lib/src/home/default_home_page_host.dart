import 'dart:async';

import 'package:app_shell/src/home/default_home_layout_editing.dart';
import 'package:app_shell/src/home/home_layout_editing.dart';
import 'package:flutter/widgets.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Holds the editor of the server's default home page while its page is open
/// (#1371).
///
/// A route is built again and again while its page is up, and an editor made
/// there would take a save still to be sent with it.
///
/// As the page is left, what waits is sent at once, and as the app is hidden,
/// since it may be closed or killed from there with nothing more said. Once a
/// save has landed, or may have, the admin's own home page is read again
/// ([refreshOwn]): without a layout of their own, it is the one they have just
/// changed.
class DefaultHomePageHost extends StatefulWidget {
  const DefaultHomePageHost({
    required this.remote,
    required this.confirmSession,
    required this.refreshOwn,
    required this.builder,
    super.key,
  });

  /// Where the default is read and saved.
  final HomeLayoutRemoteDataSource remote;

  /// Whether the session is still the admin's who opened the page, asked
  /// before each request. Null is always yes.
  final Future<bool> Function()? confirmSession;

  /// Reads the admin's own home page again. Called once at most, after the
  /// page is left, and only if the server took a save made on it, or may have.
  /// An error is logged: nobody is left to hear it.
  final Future<void> Function() refreshOwn;

  /// Builds the page over its editor.
  final Widget Function(BuildContext context, HomeLayoutEditing editing)
  builder;

  @override
  State<DefaultHomePageHost> createState() => _DefaultHomePageHostState();
}

class _DefaultHomePageHostState extends State<DefaultHomePageHost> {
  static final BgeLogger _log = BgeLogger('bge.home_layout.default');

  late final DefaultHomeLayoutEditing _editing;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _editing = DefaultHomeLayoutEditing(
      remote: widget.remote,
      confirmSession: widget.confirmSession,
    );
    _lifecycle = AppLifecycleListener(onHide: _editing.sendNow);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_leave(widget.refreshOwn));
    super.dispose();
  }

  Future<void> _leave(Future<void> Function() refreshOwn) async {
    try {
      if (await _editing.close()) await refreshOwn();
    } on Object catch (error, stackTrace) {
      _log.warn(
        "Couldn't read the admin's own home page after the default changed",
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _editing);
}
