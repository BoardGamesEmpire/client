import 'dart:async';

import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/admin/admin_section.dart';
import 'package:flutter/material.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The admin dashboard at `/admin` (#684): the sections the caller's access
/// shows, each opening its own screens beneath it.
///
/// Decoupled from DI like the feature screens: the composition hands in the
/// [sections], already localized and routed, and the session's [access].
///
/// ## What it shows
///
/// - **Each section whose action is all** ([visibleAdminSections]), which is
///   `read` for most, as a row with its icon, title and summary, in the order
///   given. No counts: each section has a screen of its own.
/// - **While the answer is unknown, loading**, and it asks [access] again,
///   once. The drawer hides its entry until the answer is known, so this is
///   reached only from a deep link, a web reload, or a session whose answer
///   hasn't landed. If that ask ends and the answer is still unknown, it says
///   it couldn't check, with a retry that asks again.
/// - **Once the answer is known and shows no section, a refusal** with a way
///   home. So does a composition with no [access] to ask, which shows none.
///
/// It follows [access] as its answer changes, so a section comes and goes
/// while the dashboard is open.
///
/// ## Focus
///
/// A row that leaves with keyboard focus hands it on, rather than leaving it
/// to fall back on whatever had it before: to the next row still listed,
/// else the row before it, else the page's heading, which is no Tab stop but
/// is always there. The last row leaving shows the refusal, with focus on
/// the heading.
///
/// A row usually leaves while its section covers the dashboard: the section
/// is refused, asks the access again, and the answer takes the row away
/// underneath. When the row the page would give focus back to has left, the
/// return hands focus on the same way, once the section has gone. So does
/// the row opened, when the page has no row to give focus back to: a screen
/// reader's double tap opens a row without focusing it. Focus the user moves
/// on the way back is left where they put it.
///
/// Retry, which goes with the failure as the ask starts, hands its focus to
/// the heading.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({
    required this.sections,
    required this.onGoHome,
    this.access,
    super.key,
  });

  static const Key loadingKey = Key('admin_dashboard.loading');
  static const Key failedKey = Key('admin_dashboard.failed');
  static const Key refusedKey = Key('admin_dashboard.refused');

  /// Per-entry key: `admin_dashboard.entry_<id>`.
  ///
  /// Held by the wrapper [BgeKeyedSliverList] puts around each row, not by
  /// the row, so a finder by it reaches the whole row (#549).
  static Key entryKey(String id) => Key('admin_dashboard.entry_$id');

  /// Every section the composition offers, in the order to list them. Only
  /// those [access] shows are listed.
  final List<AdminSection> sections;

  /// The session's access, or null for a composition without one, which
  /// shows no section.
  final CallerAccessRepository? access;

  /// Leaves for home, from the refusal.
  final void Function(BuildContext context) onGoHome;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

/// What the page shows in place of, or as, its list.
enum _Shows { loading, failed, refused, sections }

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  /// On the page's heading, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'admin dashboard heading',
    skipTraversal: true,
  );

  /// Each listed row's own node, by section id.
  final BgeFocusNodeRegistry<String> _entries = BgeFocusNodeRegistry(
    debugLabel: 'admin entry',
  );

  /// On the entry whose section covers the page. The usual way an entry
  /// leaves: its section is refused, asks the access again, and the answer
  /// takes the entry away underneath.
  late final BgeOpenedRowWatch<String> _watch = BgeOpenedRowWatch(
    page: this,
    standingOf: (id) => _listed.any((section) => section.id == id)
        ? BgeRowStanding.listed
        : BgeRowStanding.gone,
    target: _firstBuilt,
    focusedRow: _returningRow,
  );

  StreamSubscription<CallerAccess>? _changes;

  /// The latest answer from [AdminDashboardScreen.access].
  CallerAccess _answer = const CallerAccess.unknown();

  /// Whether an ask this screen made is still out.
  bool _asking = false;

  /// Counts the asks this screen made, so only the latest one's end counts.
  int _asks = 0;

  @override
  void initState() {
    super.initState();
    _follow(widget.access);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch.didChangeDependencies();
  }

  @override
  void didUpdateWidget(AdminDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // [widget] is the new one already.
    final before = visibleAdminSections(_answer, oldWidget.sections);
    final access = widget.access;
    if (access != oldWidget.access) {
      unawaited(_changes?.cancel());
      _follow(access);
    }
    _handOff(from: before);
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    _watch.dispose();
    _heading.dispose();
    _entries.dispose();
    super.dispose();
  }

  /// Reads [access]'s answer, follows it from here on, and asks it again if
  /// it doesn't know yet.
  void _follow(CallerAccessRepository? access) {
    _changes = access?.changes.listen(
      (answer) => _change(() => _answer = answer),
    );
    _answer = access?.current ?? const CallerAccess.unknown();
    // An ask made of a repository this screen no longer follows is dropped.
    _asks++;
    _asking = false;
    if (access != null && !_answer.isKnown) _ask(access);
  }

  /// Asks [access] again. The answer arrives through its changes, or is
  /// there to read when the ask ends; if it still isn't, the page says so.
  void _ask(CallerAccessRepository access) {
    final ask = ++_asks;
    _asking = true;
    unawaited(
      access.refresh().then((_) {
        if (!mounted || ask != _asks) return;
        _change(() {
          _asking = false;
          _answer = access.current;
        });
      }),
    );
  }

  void _retry() {
    final access = widget.access;
    if (access == null) return;
    // Retry goes as the ask starts, and would take focus with it.
    _heading.requestFocus();
    setState(() => _ask(access));
  }

  /// The sections listed now.
  List<AdminSection> get _listed =>
      visibleAdminSections(_answer, widget.sections);

  _Shows get _shows {
    if (widget.access == null) return _Shows.refused;
    if (_answer.isKnown) {
      return _listed.isEmpty ? _Shows.refused : _Shows.sections;
    }
    return _asking ? _Shows.loading : _Shows.failed;
  }

  /// Applies [change], and hands on the focus of a row it takes away.
  void _change(VoidCallback change) {
    final before = _listed;
    setState(change);
    _handOff(from: before);
  }

  /// When a row in [from] is no longer listed and has keyboard focus, hands
  /// it on after the frame that takes the row away, and forgets the nodes of
  /// rows gone by then.
  ///
  /// Runs before that frame, while the row still has focus. Not if the user
  /// has moved focus meanwhile, nor if the row is listed again by then.
  ///
  /// While a route covers the page, no row has focus, and a row that leaves
  /// is [_watch]'s.
  void _handOff({required List<AdminSection> from}) {
    final listed = {for (final section in _listed) section.id};
    if (from.every((section) => listed.contains(section.id))) return;

    final before = [for (final section in from) section.id];
    _watch.listChanged(before: before);
    _entries.keepOnly(() => {for (final section in _listed) section.id});
    final gone = before
        .where((id) => !listed.contains(id))
        .where((id) => _entries[id]?.hasFocus ?? false)
        .firstOrNull;
    if (gone == null) return;

    final candidates = rowsAround(before, gone);
    final focused = FocusManager.instance.primaryFocus;
    handFocusOnAfterFrame(
      context,
      untouched: focused,
      to: () {
        // Back before this frame, so it never went, and kept its focus.
        if (_listed.any((section) => section.id == gone)) return null;
        return _firstBuilt(candidates);
      },
    );
  }

  /// The node of the first of [ids] that is listed and built, else the
  /// heading's. A row's node takes focus only while the row is built.
  FocusNode _firstBuilt(Iterable<String> ids) {
    final now = {for (final section in _listed) section.id};
    return ids
            .where(now.contains)
            .map((id) => _entries[id])
            .firstWhere((node) => node?.parent != null, orElse: () => null) ??
        _heading;
  }

  /// The entry the page would give focus back to on return.
  String? _returningRow() {
    final returning = FocusScope.of(
      context,
      createDependency: false,
    ).focusedChild;
    // An entry never built has no node, which null must not match.
    if (returning == null) return null;
    return _listed
        .map((section) => section.id)
        .where((id) => identical(_entries[id], returning))
        .firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ShellLocalizations.of(context);
    final listed = _listed;
    final shows = _shows;

    return BgePage.slivers(
      title: Focus(focusNode: _heading, child: Text(l10n.adminDashboardTitle)),
      width: BgePageWidth.pane,
      semanticChildCount: shows == _Shows.sections ? listed.length : null,
      slivers: [
        switch (shows) {
          _Shows.loading => BgeStateSliver(
            child: BgeLoadingState(
              key: AdminDashboardScreen.loadingKey,
              label: l10n.adminDashboardLoading,
            ),
          ),
          _Shows.failed => BgeStateSliver(
            child: BgeErrorState(
              key: AdminDashboardScreen.failedKey,
              icon: Icons.cloud_off_outlined,
              title: l10n.adminDashboardFailedTitle,
              body: l10n.adminDashboardFailedBody,
              retryLabel: l10n.adminDashboardRetry,
              onRetry: _retry,
            ),
          ),
          _Shows.refused => BgeStateSliver(
            child: BgeEmptyState(
              key: AdminDashboardScreen.refusedKey,
              icon: Icons.lock_outline,
              title: l10n.adminDashboardRefused,
              action: FilledButton(
                onPressed: () => widget.onGoHome(context),
                child: Text(l10n.adminDashboardGoHome),
              ),
            ),
          ),
          _Shows.sections => BgeKeyedSliverList<AdminSection>(
            items: listed,
            keyOf: (section) => AdminDashboardScreen.entryKey(section.id),
            itemBuilder: (context, section) => _Entry(
              section: section,
              focusNode: _entries.of(section.id),
              onOpen: (context) {
                _watch.open(
                  section.id,
                  focused: _entries[section.id]?.hasFocus ?? false,
                );
                section.onOpen(context);
              },
            ),
          ),
        },
      ],
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.section,
    required this.focusNode,
    required this.onOpen,
  });

  final AdminSection section;

  /// The row's own, which a row that leaves hands its focus to.
  final FocusNode focusNode;

  /// Opens [section], noting which row opened it.
  final void Function(BuildContext context) onOpen;

  @override
  Widget build(BuildContext context) => BgeRowFocusRing(
    focusNode: focusNode,
    builder: (context, row) => ListTile(
      focusNode: row.focusNode,
      onFocusChange: row.onFocusChange,
      focusColor: row.focusColor,
      leading: Icon(section.icon),
      title: Text(section.title),
      subtitle: Text(section.summary),
      onTap: row.onTap(() => onOpen(context)),
    ),
  );
}
