import 'dart:async';

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/home/first_home_layout_read.dart';
import 'package:app_shell/src/home/home_layout_resolution.dart';
import 'package:app_shell/src/home/home_section_access.dart';
import 'package:app_shell/src/screens/home_screen.dart';
import 'package:app_shell/src/screens/home_sections.dart';
import 'package:flutter/widgets.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:hydration/hydration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

/// Home, in the order the signed-in user's layout gives (#1369), or the
/// server's default for a user without one (#1371). With neither, it is the
/// app's own order.
///
/// Reads [repository] itself, rather than through a `StreamBuilder`, which
/// keeps the last stream's value until a new one emits: a user switched in
/// place would see the previous user's layout. A new repository starts from
/// "not known" again, and until it has said what it holds Home draws no
/// sections and no welcome line, so a user who customized never sees the
/// default first. A read that fails before the first layout arrives is
/// logged and shown as no layout: the app's order, never a blank page. One
/// that fails later is logged and keeps the layout already shown, rather than
/// swapping a customized Home for the default. Neither is rethrown, which
/// would open the crash report.
///
/// With no [repository], as for a session that keeps no layouts, Home shows
/// the app's order at once and offers no Customize.
///
/// ## The server's first answer (#1371)
///
/// On a device that has never read the server, no layout may only mean that
/// it isn't known yet. Home then draws nothing until the session's first read
/// lands, fails, or has taken [firstReadWait]. What a later read brings
/// replaces the page as it lands, and a device that has read once never waits.
///
/// [FirstHomeLayoutRead] has the wait, which the Customize page shares.
///
/// Once Home has drawn, it waits for nothing more until the repository changes.
///
/// Only the sections Home draws are built: a hidden one, or any while the
/// layout isn't known, is never constructed, so none of its lookups or
/// readers start.
class HomeLayoutView extends StatefulWidget {
  const HomeLayoutView({
    required this.repository,
    required this.access,
    required this.known,
    required this.labelOf,
    required this.buildSection,
    this.hydration,
    this.firstReadWait = FirstHomeLayoutRead.defaultWait,
    this.notice,
    this.onCustomize,
    this.headerAction,
    super.key,
  });

  /// What this device knows of the user's layout, or null for a session that
  /// keeps none: the app's order at once, and no Customize.
  final HomeLayoutRepository? repository;

  /// Gives how the session's read of the server is going, a stream of its own
  /// each time. Null where nothing reads it, and then Home draws what
  /// [repository] holds.
  ///
  /// Called once for each [repository].
  final Stream<Hydration> Function()? hydration;

  /// How long Home waits for the server's first answer on a device that has
  /// never read it.
  final Duration firstReadWait;

  /// The sections this session may draw.
  final HomeSectionAccess access;

  /// Every section id the app can build, in the default order.
  final List<String> known;

  /// The section's name, or null for one this app doesn't know.
  final String? Function(BuildContext context, HomeLayoutEntry entry) labelOf;

  /// Builds an entry's section, given the settings it was saved with. Called
  /// only for the entries Home draws.
  final Widget Function(HomeLayoutEntry entry) buildSection;

  /// As [HomeScreen.notice].
  final Widget? notice;

  /// As [HomeScreen.onCustomize]. Passed on only with a [repository].
  final VoidCallback? onCustomize;

  /// As [HomeScreen.headerAction].
  final Widget? headerAction;

  @override
  State<HomeLayoutView> createState() => _HomeLayoutViewState();
}

class _HomeLayoutViewState extends State<HomeLayoutView> {
  static final BgeLogger _log = BgeLogger('bge.shell.home');

  StreamSubscription<HomeLayouts>? _subscription;

  /// What the repository last said, or null before it has said anything.
  HomeLayouts? _layouts;

  /// Whether what to draw is known, which it stays until the repository
  /// changes.
  bool _known = false;

  /// The wait for the server's first answer, for a device without one.
  late final FirstHomeLayoutRead _firstRead = FirstHomeLayoutRead(
    onGivenUp: _drawWithoutAnswer,
  );

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(HomeLayoutView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.repository, oldWidget.repository)) {
      unawaited(_subscription?.cancel());
      _firstRead.end();
      _subscribe();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _firstRead.end();
    super.dispose();
  }

  void _subscribe() {
    _subscription = null;
    _layouts = null;
    _known = false;
    final repository = widget.repository;
    if (repository == null) {
      _draw(const HomeLayouts());
      return;
    }
    _firstRead.start(widget.hydration, wait: widget.firstReadWait);
    late final StreamSubscription<HomeLayouts> subscription;
    subscription = repository.watch().listen(
      (layouts) {
        if (!mounted || !identical(_subscription, subscription)) return;
        setState(() => _hear(layouts));
      },
      onError: (Object error, StackTrace stackTrace) {
        _log.warn(
          _layouts == null
              ? "Couldn't read the home layout; showing the app's own order"
              : "Couldn't read the home layout; keeping the one shown",
          error: error,
          stackTrace: stackTrace,
        );
        if (!mounted || !identical(_subscription, subscription)) return;
        if (_layouts == null) setState(() => _draw(const HomeLayouts()));
      },
    );
    _subscription = subscription;
  }

  /// Takes the repository's word, and draws it unless only the server can say
  /// whether it is all there is.
  void _hear(HomeLayouts layouts) {
    _layouts = layouts;
    if (!_firstRead.isAwaitedBy(layouts)) _draw(layouts);
  }

  /// Draws [layouts], and whatever the repository says from here on.
  void _draw(HomeLayouts layouts) {
    _firstRead.end();
    _layouts = layouts;
    _known = true;
  }

  /// No answer came: draws what the repository has said, or will say first.
  void _drawWithoutAnswer() {
    if (_layouts case final layouts?) setState(() => _draw(layouts));
  }

  // One loading shelf speaks for the page, whichever shelves it shows
  // (#1410).
  @override
  Widget build(BuildContext context) => ShelfLoadingScope(child: _home());

  Widget _home() {
    final onCustomize = widget.repository == null ? null : widget.onCustomize;
    final layouts = _layouts;
    if (!_known || layouts == null) {
      return HomeScreen(
        notice: widget.notice,
        sections: null,
        onCustomize: onCustomize,
        headerAction: widget.headerAction,
      );
    }
    final entries = homePageEntries(
      saved: layouts.effective,
      known: widget.known,
      access: widget.access,
    );
    return HomeScreen(
      notice: widget.notice,
      sections: [
        for (final entry in entries)
          HomeSection(
            id: entry.id,
            label:
                widget.labelOf(context, entry) ??
                ShellLocalizations.of(
                  context,
                ).homeCustomizeUnknownSection(entry.id),
            child: widget.buildSection(entry),
          ),
      ],
      emptied: homeEmptied(
        layouts: layouts,
        known: widget.known,
        access: widget.access,
      ),
      onCustomize: onCustomize,
      headerAction: widget.headerAction,
    );
  }
}
