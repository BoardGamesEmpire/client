import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/bloc/game_import_bloc.dart';
import 'package:game_catalog/src/bloc/game_import_event.dart';
import 'package:game_catalog/src/bloc/game_import_state.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_cubit.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_state.dart';
import 'package:game_catalog/src/families/family_checklist_sections.dart';
import 'package:game_catalog/src/families/family_checklists_cubit.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:game_catalog/src/import/import_batch_views.dart';
import 'package:game_catalog/src/search/data_gateway_search_grant.dart';
import 'package:game_catalog/src/widgets/game_import_group_footer.dart';
import 'package:game_catalog/src/widgets/game_import_group_sections.dart';
import 'package:game_catalog/src/widgets/game_import_progress.dart';
import 'package:game_catalog/src/widgets/import_too_many_banner.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Imports a search result into the server, with the expansions and the games
/// of its families the user chooses, and follows the import in place (#713,
/// #824, #1047).
///
/// It draws nothing of its own. It holds the import over [child], and two
/// parts under it draw from what it holds, each in a slot of its own
/// (#1037):
///
/// - [GameImportSection], in the scroll view: the [FamilyChecklistSections]
///   when [mayChooseExpansions], and the progress in their place once the
///   import has started.
/// - [GameImportButton], pinned under the scroll view: the import button,
///   which counts what is ticked, on screen wherever a long checklist is
///   scrolled to. Once the import has started it draws nothing, or, for
///   several games, their summary.
///
/// So the button and the checklist give way together to the progress, whose
/// status takes focus and is scrolled into view.
///
/// A quick look takes this as its `host`, a [GameImportSection] among its
/// `sections` and a [GameImportButton] as its `footer`. The host stays one
/// element whatever the quick look draws under it, so the expansions ticked
/// and an import being followed outlive the answer of the quick look's own
/// read. The quick look pins the button in its footer; a page can pin it in
/// its `BgePage.footer` (#712).
///
/// The import takes the expansions ticked at [gatewayId]. While the
/// checklist loads, or after it failed, there are none, and the button
/// imports the game alone.
///
/// ## Families
///
/// With [mayChooseExpansions] the games of each family the game is in are
/// read too, as the panel arrives, and listed under Expansions, none ticked.
/// A game the expansions read lists is taken out of them, and a tick on it
/// moves to the expansions, so it is imported once. Only the expansions of
/// [gatewayId] count.
///
/// ## One game or several
///
/// With no family game ticked the import is the one game, with its ticked
/// expansions, followed by one [GameImportBloc], and the game's page opens
/// when it completes.
///
/// With any ticked it is several games in one request ([GameImportGroup]):
/// the searched game with its ticked expansions, then each family game
/// alone. Each has a section of its own ([GameImportGroupSections]), one
/// summary stands where the button was ([GameImportGroupFooter]), and nothing
/// opens by itself: there is no one page to open.
///
/// A server that refuses either start for its number of games puts the panel
/// back to choosing, with every tick, and a banner above Import says so until
/// the next press or a change of ticks ([ImportTooManyBanner]).
///
/// ## Stopping
///
/// The import stops being followed once the route this panel is in has left:
/// closed by the user, dropped by the router, or removed when the imported
/// game's page has arrived over it. Each completes the route's `popped`,
/// where a router's drop never reaches a `PopScope`. A route on its way out
/// stays mounted through its exit, so waiting for `dispose` would leave
/// it followed, and a read could finish the import and open a page from a
/// quick look that has gone. The server finishes the import anyway.
/// Several games' imports are stopped the same way.
///
/// Then, if an import was started, the caller hears which of its games the
/// server holds so far ([onFinished]).
///
/// An import that completes while something covers the quick look, such as
/// a dialog, is held: a page opened then would land on top of whatever
/// covers it. [onImported] runs once the quick look is uncovered, unless the
/// import was stopped meanwhile.
///
/// An import whose section has been taken away goes on being followed
/// here, until it ends or the route leaves. A quick look takes the section
/// and the button away when the server refuses the game (#1040), which can
/// be after Import was pressed. With no progress drawn, nothing is opened
/// when that import completes. Nor when the refusal and the completion land
/// in one frame: the completion is handed over once that frame is built,
/// and only while the progress that told of it is still drawn.
class GameImportPanel extends StatefulWidget {
  const GameImportPanel({
    required this.remote,
    required this.gatewayId,
    required this.hit,
    required this.mayChooseExpansions,
    required this.onImported,
    required this.child,
    this.liveTopics,
    this.onFinished,
    this.grant,
    this.sourceNames = const {},
    super.key,
  });

  /// The import button.
  static const Key importKey = Key('catalog_import.import');

  /// The banner saying the server takes fewer games at once.
  static const Key tooManyKey = Key('catalog_import.too_many');

  final GamesRemoteDataSource remote;

  /// The session's live topics, which an import is followed on (#1131).
  /// Null, as on a server with no socket, follows it by polling.
  final LiveTopics? liveTopics;

  /// The DataGateway [hit] came from.
  final String gatewayId;

  final GameSearchHit hit;

  /// Whether to read the game's expansions and families and offer their
  /// games to tick. Without it there is no checklist, nothing is read, and
  /// the import takes the game alone.
  final bool mayChooseExpansions;

  /// The session's search grant, which a refusal of the expansions or
  /// families read is recorded on, so nothing asks again this session.
  final DataGatewaySearchGrant? grant;

  /// DataGateway names by id, for the checklist's headings and notes.
  final Map<String, String> sourceNames;

  /// Called with this panel's context and the imported game's id, once the
  /// import completes, or when the user opens a game imported in part. Null
  /// where nothing opens a game: no Open is offered, and an import ends in
  /// place.
  final void Function(BuildContext context, String gameId)? onImported;

  /// Called once, as the route this panel is in leaves after an import was
  /// started, with the id of every game asked for that the server holds by
  /// then. Expansions chosen with a game aren't among them.
  final void Function(Map<ImportGameKey, String> heldGameIds)? onFinished;

  /// What holds the [GameImportSection] and the [GameImportButton]: the
  /// quick look's layout. A page can hold them too (#712).
  final Widget child;

  @override
  State<GameImportPanel> createState() => _GameImportPanelState();
}

class _GameImportPanelState extends State<GameImportPanel> {
  /// The expansions to choose from, when the panel may read them.
  ExpansionChecklistCubit? _checklist;

  /// The families' games to choose from, when the panel may read them.
  FamilyChecklistsCubit? _families;

  /// What the sections have folded, kept while an import takes them down.
  final FamilySectionFolds _folds = FamilySectionFolds();

  /// What hears the ticks.
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// The expansions and the family games ticked, as last heard.
  List<String> _tickedExpansions = const [];
  Set<String> _tickedFamilyGames = const {};

  /// The import of the one game, once started.
  GameImportBloc? _import;

  /// What hears that import refused for too many games.
  StreamSubscription<GameImportState>? _importSubscription;

  /// The imports of several games, once started.
  GameImportGroup? _group;

  /// What hears the imports refused for too many games.
  StreamSubscription<GameImportGroupState>? _groupSubscription;

  /// The most games the server takes, while the banner says it.
  int? _tooMany;

  /// The group summary's focus node. It takes focus as Import goes, and is
  /// no Tab stop.
  final FocusNode _summaryFocus = FocusNode(
    debugLabel: 'GameImportPanel summary',
    skipTraversal: true,
  );

  /// The too-many banner's focus node. It takes focus as the summary goes,
  /// and is no Tab stop.
  final FocusNode _tooManyFocus = FocusNode(
    debugLabel: 'GameImportPanel too many games',
    skipTraversal: true,
  );

  /// Import's focus node. It takes focus as the too-many banner goes.
  final FocusNode _importFocus = FocusNode(
    debugLabel: 'GameImportPanel Import',
  );

  /// On the group's sections, to bring them into view as they arrive.
  final GlobalKey _groupKey = GlobalKey(debugLabel: 'GameImportPanel group');

  /// The expansions' titles when the import started, for the progress.
  Map<String, String> _titles = const {};

  /// The route this panel is in, once it has been read.
  ModalRoute<Object?>? _route;

  /// Has the import read again as the app comes back to the foreground: no
  /// frame is heard while it is suspended (#1131).
  late final AppLifecycleListener _lifecycle;

  /// Whether that route has left: see "Stopping".
  bool _stopped = false;

  /// The game an import completed with, until it is handed to
  /// [GameImportPanel.onImported] once the frame is built, or once the
  /// route is uncovered: see "Stopping".
  String? _held;

  /// The progress that told of [_held]. Once it is no longer drawn, [_held]
  /// is dropped: see "Stopping".
  BuildContext? _heldFrom;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _import?.lookAgain();
        _group?.lookAgain();
      },
    );
    if (widget.mayChooseExpansions) {
      final checklist = ExpansionChecklistCubit(
        remote: widget.remote,
        target: GameExpansionsTarget.dataGateway(
          gatewayId: widget.gatewayId,
          externalId: widget.hit.externalId,
        ),
        tickOnServer: widget.hit.isOnServer,
        grant: widget.grant,
      );
      _checklist = checklist;
      final families = FamilyChecklistsCubit(
        remote: widget.remote,
        gatewayId: widget.gatewayId,
        externalId: widget.hit.externalId,
        grant: widget.grant,
      );
      _families = families;
      _subscriptions
        ..add(checklist.stream.listen(_onExpansions))
        ..add(families.stream.listen((_) => _onTicks()));
      unawaited(checklist.load());
      unawaited(families.load());
    }
  }

  /// Takes the games the expansions read lists out of the families, moving a
  /// tick on one to the expansions.
  void _onExpansions(ExpansionChecklistState state) {
    final checklist = _checklist;
    final families = _families;
    if (state is ExpansionChecklistReady &&
        checklist != null &&
        families != null) {
      // Those of this DataGateway alone: another's ids name other games.
      final ticked = families.hideExpansions({
        for (final GameSearchHit(:externalId)
            in state.results.byDataGateway[widget.gatewayId] ?? const [])
          externalId,
      });
      for (final externalId in ticked) {
        checklist.toggle(widget.gatewayId, externalId);
      }
    }
    _onTicks();
  }

  /// Takes the too-many banner down where the ticks have changed: it was
  /// about the import as it was. A fold changes none.
  void _onTicks() {
    final expansions = _checklist?.tickedIn(widget.gatewayId) ?? const [];
    final familyGames = switch (_families?.state) {
      FamilyChecklistsReady(:final ticked) => ticked,
      _ => const <String>{},
    };
    final changed =
        !listEquals(expansions, _tickedExpansions) ||
        !setEquals(familyGames, _tickedFamilyGames);
    _tickedExpansions = expansions;
    _tickedFamilyGames = familyGames;
    if (changed) _retireTooMany();
  }

  /// Takes the too-many banner down. Focus on it goes to Import, or, where
  /// Import is disabled, to what holds Import's place. Called before the
  /// frame that takes it.
  void _retireTooMany() {
    if (_tooMany == null || !mounted) return;
    if (_tooManyFocus.hasFocus) {
      BgeFocusPark.orParked(_importFocus)?.requestFocus();
    }
    setState(() => _tooMany = null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Called again whenever the route's status changes: each route is
    // listened to once, and only the latest one stops the import.
    final route = ModalRoute.of(context);
    if (route != null && !identical(route, _route)) {
      _route = route;
      unawaited(
        route.popped.then((_) {
          if (identical(_route, route)) _stop();
        }),
      );
    }
    // Uncovered, perhaps: a held completion is handed over once this frame
    // is built, since no page can be opened during a build.
    if (_held != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handOver());
    }
  }

  @override
  void dispose() {
    _stop();
    _lifecycle.dispose();
    unawaited(_checklist?.close());
    unawaited(_families?.close());
    _summaryFocus.dispose();
    _tooManyFocus.dispose();
    _importFocus.dispose();
    super.dispose();
  }

  /// Stops following the import, for good, and tells the caller what it came
  /// to: see "Stopping".
  void _stop() {
    if (_stopped) return;
    _stopped = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final import = _import;
    final group = _group;
    if (import == null && group == null) return;
    final held = {
      if (import != null)
        (gatewayId: import.gatewayId, externalId: import.externalId):
            ?import.state.heldGameId,
      ...?group?.heldGameIds,
    };
    _closeImport();
    _closeGroup();
    widget.onFinished?.call(held);
  }

  void _closeImport() {
    unawaited(_importSubscription?.cancel());
    _importSubscription = null;
    unawaited(_import?.close());
  }

  void _closeGroup() {
    unawaited(_groupSubscription?.cancel());
    _groupSubscription = null;
    unawaited(_group?.close());
  }

  /// Imports the game, with the expansions ticked, and with it every family
  /// game ticked: see "One game or several".
  void _start() {
    if (_import != null || _group != null || _stopped) return;
    final checklist = _checklist;
    final expansions = checklist?.tickedIn(widget.gatewayId) ?? const [];
    final titles = checklist?.titlesByExternalId ?? const {};
    final familyGames = _families?.tickedGames ?? const <GameSearchHit>[];
    if (familyGames.isNotEmpty) {
      _startGroup([
        (
          game: ImportGame(
            gatewayId: widget.gatewayId,
            externalId: widget.hit.externalId,
            expansionExternalIds: expansions,
          ),
          title: widget.hit.title,
          titlesByExternalId: titles,
        ),
        for (final game in familyGames)
          (
            game: ImportGame(
              gatewayId: widget.gatewayId,
              externalId: game.externalId,
            ),
            title: game.title,
            titlesByExternalId: const {},
          ),
      ]);
      return;
    }
    final import = GameImportBloc(
      remote: widget.remote,
      gatewayId: widget.gatewayId,
      externalId: widget.hit.externalId,
      expansionExternalIds: expansions,
      liveTopics: widget.liveTopics,
    );
    _importSubscription = import.stream.listen((state) {
      if (state is GameImportTooLarge) _chooseAgain(state.max);
    });
    import.add(const GameImportRequested());
    setState(() {
      _import = import;
      _titles = titles;
      _tooMany = null;
    });
  }

  /// Starts every one of [games] in one request, and turns the sections into
  /// their progress.
  void _startGroup(List<GroupedGame> games) {
    final group = GameImportGroup(
      remote: widget.remote,
      games: games,
      liveTopics: widget.liveTopics,
    );
    _groupSubscription = group.stream.listen((state) {
      if (state.tooManyMax case final max?) _chooseAgain(max);
    });
    group.start();
    setState(() {
      _group = group;
      _tooMany = null;
    });
    // Once the frame that takes the button away is built: a request made
    // then wins over the pop-up's focus history, and the sections are there
    // to bring into view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Refused already, where the server answered before the frame.
      if (!mounted || !identical(_group, group)) return;
      _summaryFocus.requestFocus();
      final sections = _groupKey.currentContext;
      if (sections != null) Scrollable.ensureVisible(sections);
    });
  }

  /// Goes back to choosing where the server has refused the import for its
  /// number of games, of which it takes [max].
  void _chooseAgain(int max) {
    if (!mounted || _stopped) return;
    _closeImport();
    _closeGroup();
    setState(() {
      _import = null;
      _group = null;
      _tooMany = max;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tooMany != null) _tooManyFocus.requestFocus();
    });
  }

  /// Opens the game [gameId] of a group from the quick look, unless a page it
  /// opened is still on its way. Only ever a press of a game's Open.
  void _open(BuildContext _, String gameId) {
    final onImported = widget.onImported;
    if (onImported == null || _stopped) return;
    void open() => onImported(context, gameId);
    if (_route case final BgeRemoveWhenCovered<Object?> route) {
      route.openPage(open);
    } else {
      open();
    }
  }

  /// Hands the imported game, told of by the progress at [from], to the
  /// caller from this panel's context, once this frame is built or once
  /// the route is uncovered: see "Stopping".
  ///
  /// Not at once: a quick look the server has just refused takes the
  /// progress away in the frame to come (#1040).
  void _imported(BuildContext from, String gameId) {
    _held = gameId;
    _heldFrom = from;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _handOver())
      // A post-frame callback asks for no frame of its own.
      ..ensureVisualUpdate();
  }

  /// Hands [_held] to the caller, unless the route has left or is covered,
  /// or the progress is no longer drawn. Left, the user has gone elsewhere,
  /// and a page opened now would land on top of wherever that is. Covered,
  /// it waits. With no progress, the import ends unseen.
  void _handOver() {
    final gameId = _held;
    if (gameId == null || !mounted || _stopped) return;
    if (!(_heldFrom?.mounted ?? false)) {
      _held = null;
      _heldFrom = null;
      return;
    }
    final route = _route;
    if (route != null && !route.isCurrent) return;
    _held = null;
    _heldFrom = null;
    widget.onImported?.call(context, gameId);
  }

  @override
  Widget build(BuildContext context) => _GameImportScope(
    panel: this,
    hit: widget.hit,
    gatewayId: widget.gatewayId,
    sourceNames: widget.sourceNames,
    checklist: _checklist,
    families: _families,
    import: _import,
    group: _group,
    tooMany: _tooMany,
    titles: _titles,
    opens: widget.onImported != null,
    child: widget.child,
  );
}

/// What a [GameImportPanel] holds, for the [GameImportSection] and the
/// [GameImportButton] under it.
class _GameImportScope extends InheritedWidget {
  const _GameImportScope({
    required this.panel,
    required this.hit,
    required this.gatewayId,
    required this.sourceNames,
    required this.checklist,
    required this.families,
    required this.import,
    required this.group,
    required this.tooMany,
    required this.titles,
    required this.opens,
    required super.child,
  });

  /// The panel's state, for starting the import and handing over its game.
  final _GameImportPanelState panel;
  final GameSearchHit hit;
  final String gatewayId;
  final Map<String, String> sourceNames;

  /// The expansions to choose from, or null where the panel reads none.
  final ExpansionChecklistCubit? checklist;

  /// The families' games to choose from, or null where the panel reads none.
  final FamilyChecklistsCubit? families;

  /// The import of the one game, once started.
  final GameImportBloc? import;

  /// The imports of several games, once started.
  final GameImportGroup? group;

  /// The most games the server takes, while the banner says it.
  final int? tooMany;

  /// The expansions' titles when the import started.
  final Map<String, String> titles;

  /// Whether the panel's caller opens a game ([GameImportPanel.onImported]).
  final bool opens;

  /// The scope above [context], which rebuilds with it. Throws where there
  /// is none: a part away from its panel has no import to draw.
  static _GameImportScope of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_GameImportScope>();
    if (scope == null) {
      throw FlutterError(
        '${context.widget.runtimeType} has no GameImportPanel above it. The '
        'panel holds the import that the section and the button share, so '
        'it goes around what holds them both: for a quick look, as its host.',
      );
    }
    return scope;
  }

  @override
  bool updateShouldNotify(_GameImportScope oldWidget) =>
      !identical(import, oldWidget.import) ||
      !identical(checklist, oldWidget.checklist) ||
      !identical(families, oldWidget.families) ||
      !identical(group, oldWidget.group) ||
      tooMany != oldWidget.tooMany ||
      !identical(titles, oldWidget.titles) ||
      hit != oldWidget.hit ||
      gatewayId != oldWidget.gatewayId ||
      opens != oldWidget.opens ||
      !mapEquals(sourceNames, oldWidget.sourceNames);
}

/// The scrolling part of the import under a [GameImportPanel] (#1037): the
/// [FamilyChecklistSections] while the user chooses, where the panel may read
/// them, and once the import has started the [GameImportProgress] in their
/// place, or for several games the [GameImportGroupSections]. The one game's
/// status takes focus as it arrives.
///
/// Not a scrollable: the quick look's scroll view hosts it, among its
/// sections. With nothing to choose from it draws nothing until the import
/// starts.
class GameImportSection extends StatelessWidget {
  const GameImportSection({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = _GameImportScope.of(context);
    final group = scope.group;
    if (group != null) {
      return KeyedSubtree(
        key: scope.panel._groupKey,
        child: GameImportGroupSections(
          group: group,
          onOpen: scope.opens ? scope.panel._open : null,
          // The quick look's scroll view insets them already.
          inset: 0,
        ),
      );
    }
    final import = scope.import;
    if (import != null) {
      return BlocProvider<GameImportBloc>.value(
        value: import,
        child: GameImportProgress(
          requestedTitle: scope.hit.title,
          titlesByExternalId: scope.titles,
          onImported: scope.opens ? scope.panel._imported : null,
          autofocus: true,
        ),
      );
    }

    final checklist = scope.checklist;
    final families = scope.families;
    if (checklist == null || families == null) return const SizedBox.shrink();
    return FamilyChecklistSections(
      expansions: checklist,
      families: families,
      sourceNames: scope.sourceNames,
      subject: scope.hit.title,
      folds: scope.panel._folds,
    );
  }
}

/// The import button under a [GameImportPanel], counting what is ticked in
/// its [GameImportSection] (#1037, #1047).
///
/// For a pinned footer, so the count and the action stay on screen down a
/// checklist of any length: the quick look's, and a page can pin it in its
/// `BgePage.footer` (#712). A direct write: offline it is disabled and says
/// why (#49), with the same tree as online. It is inset from its box by a
/// focus ring's reach ([GameImportGroupFooter.reachOf]).
///
/// Once one game's import has started it draws nothing, and has no size: the
/// progress in the section has taken over from it and the checklists
/// together (#824). For several games their summary takes its place
/// ([GameImportGroupFooter]).
class GameImportButton extends StatelessWidget {
  const GameImportButton({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = _GameImportScope.of(context);
    final group = scope.group;
    if (group != null) {
      return GameImportGroupFooter(
        group: group,
        summaryFocus: scope.panel._summaryFocus,
      );
    }
    if (scope.import != null) return const SizedBox.shrink();

    final checklist = scope.checklist;
    final families = scope.families;
    if (checklist == null || families == null) {
      return _choosing(context, scope, expansions: 0, familyGames: 0);
    }
    return BlocBuilder<ExpansionChecklistCubit, ExpansionChecklistState>(
      bloc: checklist,
      builder: (context, _) =>
          BlocBuilder<FamilyChecklistsCubit, FamilyChecklistsState>(
            bloc: families,
            builder: (context, _) => _choosing(
              context,
              scope,
              expansions: checklist.tickedIn(scope.gatewayId).length,
              familyGames: families.tickedGames.length,
            ),
          ),
    );
  }

  /// Import, under the banner of an import refused for its number of games.
  Widget _choosing(
    BuildContext context,
    _GameImportScope scope, {
    required int expansions,
    required int familyGames,
  }) {
    final l10n = GameCatalogLocalizations.of(context);
    final offline = BgeConnectivityScope.offlineOf(context);
    final reach = GameImportGroupFooter.reachOf(BgeTokens.of(context));
    final again = scope.hit.isOnServer;
    final label = switch ((again, expansions, familyGames)) {
      (false, 0, 0) => l10n.catalogImportAction,
      (true, 0, 0) => l10n.catalogReimportAction,
      (false, _, 0) => l10n.catalogImportWithExpansions(expansions),
      (true, _, 0) => l10n.catalogReimportWithExpansions(expansions),
      // With family games the searched one counts among those imported,
      // where it isn't on the server already.
      (false, 0, _) => l10n.catalogPicksImport(1 + familyGames),
      (true, 0, _) => l10n.catalogReimportWithGames(familyGames),
      (false, _, _) => l10n.catalogPicksImportWithExpansions(
        1 + familyGames,
        expansions,
      ),
      (true, _, _) => l10n.catalogReimportWithExpansionsAndGames(
        expansions,
        familyGames,
      ),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (scope.tooMany case final max?)
          ImportTooManyBanner(
            max: max,
            focusNode: scope.panel._tooManyFocus,
            bannerKey: GameImportPanel.tooManyKey,
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: reach),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            // As tall as the button, not as the footer's cap.
            heightFactor: 1,
            child: BgeOnlineOnly(
              child: FilledButton(
                key: GameImportPanel.importKey,
                focusNode: scope.panel._importFocus,
                onPressed: offline ? null : scope.panel._start,
                // Where it wraps, each line is centred in the button.
                child: Text(label, textAlign: TextAlign.center),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
