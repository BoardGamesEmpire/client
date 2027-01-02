import 'dart:async';

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/home/home_layout_resolution.dart';
import 'package:app_shell/src/home/home_section_access.dart';
import 'package:app_shell/src/screens/home_screen.dart';
import 'package:app_shell/src/screens/home_sections.dart';
import 'package:flutter/widgets.dart';
import 'package:game_catalog/game_catalog.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:observability/observability.dart';

/// Home, in the order the signed-in user's layout gives (#1369).
///
/// Reads [repository] itself, rather than through a `StreamBuilder`, which
/// keeps the last stream's value until a new one emits: a user switched in
/// place would see the previous user's layout. A new repository starts from
/// "not known" again, and until it has said what it holds Home draws no
/// sections and no welcome line, so a user who customized never sees the
/// default first. A read that fails before the first layout arrives is
/// logged and shown as no layout: the default, never a blank page. One that
/// fails later is logged and keeps the layout already shown, rather than
/// swapping a customized Home for the default. Neither is rethrown, which
/// would open the crash report.
///
/// With no [repository], as for a session that keeps no layouts, Home shows
/// the default order at once and offers no Customize.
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
    this.notice,
    this.onCustomize,
    this.headerAction,
    super.key,
  });

  /// The user's layout, or null for none: the default order at once, and
  /// no Customize.
  final HomeLayoutRepository? repository;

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

  StreamSubscription<HomeLayout?>? _subscription;

  /// Whether the layout is known: the repository has said what it holds,
  /// failed to, or there is none.
  bool _known = false;

  /// The saved layout, null for none.
  HomeLayout? _saved;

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
      _subscribe();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _subscribe() {
    _subscription = null;
    _saved = null;
    final repository = widget.repository;
    if (repository == null) {
      _known = true;
      return;
    }
    _known = false;
    late final StreamSubscription<HomeLayout?> subscription;
    subscription = repository.watchOwn().listen(
      (layout) {
        if (!mounted || !identical(_subscription, subscription)) return;
        setState(() {
          _known = true;
          _saved = layout;
        });
      },
      onError: (Object error, StackTrace stackTrace) {
        _log.warn(
          _known
              ? "Couldn't read the home layout; keeping the one shown"
              : "Couldn't read the home layout; showing the default",
          error: error,
          stackTrace: stackTrace,
        );
        if (!mounted || !identical(_subscription, subscription) || _known) {
          return;
        }
        setState(() => _known = true);
      },
    );
    _subscription = subscription;
  }

  // One loading shelf speaks for the page, whichever shelves it shows
  // (#1410).
  @override
  Widget build(BuildContext context) => ShelfLoadingScope(child: _home());

  Widget _home() {
    final onCustomize = widget.repository == null ? null : widget.onCustomize;
    if (!_known) {
      return HomeScreen(
        notice: widget.notice,
        sections: null,
        onCustomize: onCustomize,
        headerAction: widget.headerAction,
      );
    }
    final entries = homePageEntries(
      saved: _saved,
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
      everySectionHidden: homeEverySectionHidden(
        saved: _saved,
        known: widget.known,
        access: widget.access,
      ),
      onCustomize: onCustomize,
      headerAction: widget.headerAction,
    );
  }
}
