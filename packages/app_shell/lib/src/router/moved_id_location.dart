import 'dart:async';

import 'package:app_shell/src/navigation/shell_modal_guard.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// What kind of record a route's id names, for [MovedIdLookup].
enum MovableId { household, event, collectionEntry }

/// The id the server gave the record [id] named on this device, or null
/// when it hasn't moved.
typedef MovedIdLookup = String? Function(MovableId kind, String id);

/// Has every page of one router in a [MovedIdLocation] ask again whether its
/// record moved. One per router, as its `ShellModalGuard` is.
class MovedIdRechecks extends ChangeNotifier {
  void ask() => notifyListeners();
}

/// Keeps the address of the page it wraps on the id the server gave its
/// record (#642, #1077).
///
/// A household, an event or a collection entry created on this device has a
/// local id until its create syncs. A page opened before then follows its
/// record to the server's id, but its address, and the browser's history
/// entry, would keep the local one. So this puts the server's id in the
/// page's location, in place of the local one, with the rest of the path and
/// the query as they were. The replace is under [Router.neglect], so on the
/// web it takes the current history entry rather than adding one. Native has
/// no address bar, and the replace changes nothing the user sees there.
///
/// ## When it asks
///
/// After the frame that built the page, which is how a history entry the
/// browser hands back is corrected: go_router runs no redirect for one. Then
/// whenever the page's own id changes, the router's location does, as when
/// the page over this one goes, or a modal over it closes; and when a screen
/// says its bloc followed a move, through [recheck]. That one is for every
/// page of the router: a page loaded at its address, such as a household's
/// invites, is built before the move is known and may follow none itself,
/// and the record's own screen beneath it is what hears of it.
///
/// ## When it waits
///
/// A replace acts on the router's top page, so a page with another over it
/// waits. So does one with a modal open over it, which [ShellModalGuard]
/// would close: it takes a page whose arguments change for one that left. A
/// modal opened between a replace and the next frame is still closed.
///
/// Moves can loop (#693), so it never goes to an id this page has had.
///
/// ## The page stays, or is built afresh
///
/// go_router keeps a page when only its id changes. After a replace of this
/// widget's own it is the same record's, so the screen stays, with whatever
/// it shows. Any other change is another record, such as a `go` from one to
/// another, and builds [child] afresh.
class MovedIdLocation extends StatefulWidget {
  const MovedIdLocation({
    required this.id,
    required this.param,
    required this.movedTo,
    required this.modals,
    required this.rechecks,
    required this.child,
    super.key,
  });

  /// The id in the page's location: the value of the path parameter [param].
  final String id;

  /// The path parameter's name, such as `AppRoutes.householdIdParam`.
  final String param;

  /// Where the record an id named has moved, or null where it hasn't. Asked
  /// at each check.
  final String? Function(String id) movedTo;

  /// The guard of the router the page is on, which says whether a modal is
  /// open.
  final ShellModalGuard modals;

  /// The router's, through which [recheck] reaches its other pages.
  final MovedIdRechecks rechecks;

  final Widget child;

  /// Asks again for every page on the router of the page around [context], as
  /// its screen does once its bloc has followed a move. Only the top one is
  /// corrected, whether or not it is the one around [context]. The others
  /// wait to be uncovered. Does nothing with no such page.
  static void recheck(BuildContext context) =>
      context.findAncestorWidgetOfExactType<MovedIdLocation>()?.rechecks.ask();

  @override
  State<MovedIdLocation> createState() => _MovedIdLocationState();
}

class _MovedIdLocationState extends State<MovedIdLocation> {
  /// What [MovedIdLocation.child] is keyed by: the id the page was opened
  /// on, through any move, until it shows another record.
  late String _identity = widget.id;

  /// Every id the page has had for the record it shows.
  late Set<String> _had = {widget.id};

  /// The id of the last replace, until the page has it.
  String? _asked;

  bool _checkScheduled = false;

  /// The router the page is on, and the page's key there, which is what
  /// tells whether it is the top one. Neither changes while the page lives.
  GoRouter? _router;
  late LocalKey _pageKey;

  @override
  void initState() {
    super.initState();
    widget.modals.modalOpen.addListener(_onModalOpen);
    widget.rechecks.addListener(_check);
    _check();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_router != null) return;
    _pageKey = GoRouterState.of(context).pageKey;
    // Not `ReadAgainWhenUncovered`: that hears a page go only where it had
    // covered this one whole, so not one gone before it had arrived.
    _router = GoRouter.of(context)..routerDelegate.addListener(_check);
  }

  @override
  void didUpdateWidget(MovedIdLocation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final id = widget.id;
    if (id == oldWidget.id) return;
    if (id == _asked) {
      _had.add(id);
    } else {
      _identity = id;
      _had = {id};
    }
    _asked = null;
    _check();
  }

  @override
  void dispose() {
    widget.modals.modalOpen.removeListener(_onModalOpen);
    widget.rechecks.removeListener(_check);
    _router?.routerDelegate.removeListener(_check);
    super.dispose();
  }

  void _onModalOpen() {
    if (!widget.modals.modalOpen.value) _check();
  }

  /// Puts the server's id in the location after the frame, if by then the id
  /// has moved and nothing is in the way.
  ///
  /// After the frame, since what asks can be in the middle of one: a build,
  /// or a navigator updating its history.
  void _check() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _checkScheduled = false;
        if (mounted) _replaceIfMoved();
      }, debugLabel: 'MovedIdLocation.check')
      // A post-frame callback asks for no frame of its own.
      ..ensureVisualUpdate();
  }

  void _replaceIfMoved() {
    final movedTo = widget.movedTo(widget.id);
    if (movedTo == null || _had.contains(movedTo)) return;
    if (widget.modals.modalOpen.value) return;

    final router = _router!;
    final configuration = router.routerDelegate.currentConfiguration;
    // The not-found page matches no route, so there is no top to read.
    if (configuration.isEmpty) return;
    final top = router.state;
    if (top.pageKey != _pageKey ||
        top.pathParameters[widget.param] != widget.id) {
      return;
    }

    _asked = movedTo;
    final replaced = configuration.last;
    final location = withPathParameter(
      top.uri,
      top.fullPath!,
      widget.param,
      movedTo,
    );
    Router.neglect(context, () {
      // A replace drops the `extra` a page was pushed with, unless it is
      // passed on.
      final popped = router.replace<Object?>(
        location.toString(),
        extra: top.extra,
      );
      // It also gives the page a future of its own, and would leave the
      // push's waiting for good: what the page pops with goes to whoever
      // pushed it, as the event's edit and invite pages' answers do.
      // A pop before the next frame, while the navigator still has the page
      // the push made, has answered it already.
      if (replaced is ImperativeRouteMatch) {
        unawaited(
          popped.then((result) {
            if (!replaced.completer.isCompleted) replaced.complete(result);
          }),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: ValueKey<String>(_identity), child: widget.child);
}

/// [uri] with the segment that [fullPath] names [param] set to [id],
/// everything else as it was, query included.
///
/// [fullPath] is the route's pattern that [uri] matched, so it has the same
/// segments. Read from the path as it is written: `Uri.pathSegments` decodes
/// each, and a path built again from them needn't be spelled the same.
@visibleForTesting
Uri withPathParameter(Uri uri, String fullPath, String param, String id) {
  final segments = uri.path.split('/');
  segments[fullPath.split('/').indexOf(':$param')] = Uri.encodeComponent(id);
  return uri.replace(path: segments.join('/'));
}
