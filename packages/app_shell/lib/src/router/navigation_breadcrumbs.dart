import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:observability/observability.dart';

/// Logs each change of page on [router] to `bge.shell.navigation` (#622), so
/// a report's breadcrumbs say which screen was up and how the user got there.
///
/// Each record holds the route's template, such as
/// `/household/:householdId`, and whether pages were opened, closed or
/// replaced. It never holds the location, an id or a query. An address that
/// matches no route is recorded as `not found`, without the address.
///
/// The router's delegate also notifies when the page hasn't changed: when
/// bootstrap reports a state again, or a query changes. A notification that
/// leaves the same page on top, at the same depth, logs nothing.
///
/// This listens to the delegate rather than observing a navigator, which
/// would report dialogs too, most of them with no name to log.
///
/// The listener lives as long as the router's delegate.
void logNavigation(GoRouter router, {BgeLogger? logger}) {
  final log = logger ?? BgeLogger('bge.shell.navigation');
  final delegate = router.routerDelegate;
  var last = const <_Page>[];
  delegate.addListener(() {
    final before = last;
    final pages = last = _pagesOf(delegate.currentConfiguration);
    final samePage =
        pages.length == before.length && pages.lastOrNull == before.lastOrNull;
    if (samePage) return;
    final change = _changeOf(from: before, to: pages);
    log.info(
      'Navigated',
      context: {'route': _templateOf(router), 'change': change},
    );
  });
}

/// What tells one open page from another. Compared, and never logged.
///
/// Both halves are needed. A page's key is its route's template unless it was
/// pushed, so on its own it can't tell one household from the next.
typedef _Page = (ValueKey<String>? key, String location);

/// The open pages, the one on top last.
List<_Page> _pagesOf(RouteMatchList configuration) => configuration.isEmpty
    ? [(null, configuration.uri.path)]
    : [..._leavesOf(configuration.matches)];

/// The pages among [matches], from inside each shell. A shell is not a page.
Iterable<_Page> _leavesOf(List<RouteMatchBase> matches) sync* {
  for (final match in matches) {
    if (match is ShellRouteMatch) {
      yield* _leavesOf(match.matches);
    } else {
      yield (match.pageKey, match.matchedLocation);
    }
  }
}

/// Counting the pages would not do. A household's page is nested under the
/// household list's, so going to one from home adds a page and still leaves
/// nothing of what was open.
String _changeOf({required List<_Page> from, required List<_Page> to}) {
  if (_startsWith(to, from)) return 'opened';
  if (_startsWith(from, to)) return 'closed';
  return 'replaced';
}

bool _startsWith(List<_Page> pages, List<_Page> start) =>
    pages.length >= start.length &&
    listEquals(pages.sublist(0, start.length), start);

/// The template of the page on top.
String _templateOf(GoRouter router) {
  final configuration = router.routerDelegate.currentConfiguration;
  // Before the state is read: reading it throws when nothing matched.
  if (configuration.isEmpty || configuration.isError) return _notFound;
  // The state's own path, since the configuration's leaves out a pushed page.
  // It is empty for a pushed address that matches no route.
  final template = router.state.fullPath ?? '';
  return template.isEmpty ? _notFound : template;
}

const _notFound = 'not found';
