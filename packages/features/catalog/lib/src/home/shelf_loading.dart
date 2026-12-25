import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Lets one loading shelf speak for a page of them (#1410).
///
/// Put around the page's shelves. Of the [ShelfLoading]s under it, one that
/// starts loading while no announced one is loading is announced, and the rest
/// are quiet, so that a screen reader hears it once however many shelves are
/// loading, and whichever of them the page shows. With no scope above it, each
/// is announced.
class ShelfLoadingScope extends StatefulWidget {
  const ShelfLoadingScope({required this.child, super.key});

  final Widget child;

  @override
  State<ShelfLoadingScope> createState() => _ShelfLoadingScopeState();
}

class _ShelfLoadingScopeState extends State<ShelfLoadingScope> {
  /// The announced shelf that is loading now, or null with none. The quiet
  /// ones aren't kept: one of them still loading mustn't leave a shelf that
  /// takes the announced one's place quiet too.
  Object? _speaker;

  /// Makes [shelf] the announced one if there is none, and says whether it is.
  bool claim(Object shelf) => identical(_speaker ??= shelf, shelf);

  void release(Object shelf) {
    if (identical(_speaker, shelf)) _speaker = null;
  }

  @override
  Widget build(BuildContext context) =>
      _ShelfLoadingMarker(scope: this, child: widget.child);
}

class _ShelfLoadingMarker extends InheritedWidget {
  const _ShelfLoadingMarker({required this.scope, required super.child});

  final _ShelfLoadingScopeState scope;

  @override
  bool updateShouldNotify(_ShelfLoadingMarker oldWidget) =>
      scope != oldWidget.scope;
}

/// The spinner that stands in for a home page row while its first read runs.
///
/// Whether it is announced when it appears is the [ShelfLoadingScope]'s to
/// say, and is settled as it appears: a quiet one stays quiet though the one
/// that spoke has gone. An announced one goes quiet only if it is moved, and
/// another takes its place on the way. A quiet spinner can still be read by
/// moving to it.
class ShelfLoading extends StatefulWidget {
  const ShelfLoading({super.key});

  @override
  State<ShelfLoading> createState() => _ShelfLoadingState();
}

class _ShelfLoadingState extends State<ShelfLoading> {
  _ShelfLoadingScopeState? _scope;

  /// Whether this is announced. Null until it has asked the scope.
  bool? _live;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_live != null) return;
    _scope = context
        .getInheritedWidgetOfExactType<_ShelfLoadingMarker>()
        ?.scope;
    _live = _scope?.claim(this) ?? true;
  }

  // Released here and not in dispose, which comes at the end of the frame: a
  // section reading for a new count replaces its spinner, and the new one asks
  // while the frame is still being built.
  @override
  void deactivate() {
    _scope?.release(this);
    super.deactivate();
  }

  // Moved, and not replaced: it takes its place back. Where another shelf was
  // built on the way and has taken it, that one speaks, and this goes quiet.
  @override
  void activate() {
    super.activate();
    if (_live ?? false) _live = _scope?.claim(this) ?? true;
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: BgeTokens.of(context).spaceLg),
    child: Center(
      child: Semantics(
        liveRegion: _live,
        label: GameCatalogLocalizations.of(context).catalogBrowseLoading,
        child: const ExcludeSemantics(child: CircularProgressIndicator()),
      ),
    ),
  );
}
