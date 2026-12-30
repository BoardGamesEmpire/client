import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/bloc/game_search_state.dart';
import 'package:game_catalog/src/expansions/expansion_checklist.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_cubit.dart';
import 'package:game_catalog/src/expansions/expansion_checklist_state.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:game_catalog/src/import/import_batch_poller.dart';
import 'package:game_catalog/src/picks/import_picks_cubit.dart';
import 'package:game_catalog/src/picks/import_picks_state.dart';
import 'package:game_catalog/src/widgets/catalog_fold_section.dart';
import 'package:game_catalog/src/widgets/game_import_group_footer.dart';
import 'package:game_catalog/src/widgets/game_import_group_sections.dart';
import 'package:game_catalog/src/widgets/import_too_many_banner.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens the pop-up that imports the games picked on the search screen
/// (#595), through [showBgePopup]: a sheet on a phone and a dialog on a wider
/// window, on the root navigator. See [ImportPicksPopup] for what it shows.
///
/// It lists [picks]' games as they are when it opens, and first has [picks]
/// fold the unread ones where there are many
/// ([ImportPicksCubit.foldUnread]). [mayChooseExpansions] is whether the
/// session may ask the DataGateways, read by the caller as the pop-up opens:
/// with it each game has its checklist of expansions, [picks]' own, so one
/// ticked here is still ticked when the pop-up opens again. [sourceNames]
/// names the DataGateways for those checklists.
///
/// [onOpen] opens a game an import has made, from the pop-up's context: the
/// page arrives over the pop-up, which removes itself once it has. Null
/// opens nothing, and no game offers Open.
///
/// [onFinished] is called once, when the pop-up's route has left after
/// Import was pressed, with the id of every game the server holds by then,
/// by its pick. It is never called for a pop-up closed before Import, which
/// leaves [picks] as they were.
///
/// The imports are followed on [liveTopics], and by polling where there are
/// none (#1131).
///
/// [newPoller] makes the poller the imports are followed through, for a test
/// that sets its clock. [liveTopics] are then its own to follow, and go
/// unused here.
Future<void> showImportPicksPopup(
  BuildContext context, {
  required ImportPicksCubit picks,
  required GamesRemoteDataSource remote,
  required bool mayChooseExpansions,
  required Map<String, String> sourceNames,
  required void Function(BuildContext popup, String gameId)? onOpen,
  required void Function(Map<ImportPickKey, String> importedGameIds) onFinished,
  LiveTopics? liveTopics,
  ImportBatchPoller Function()? newPoller,
}) {
  picks.foldUnread();
  return showBgePopup<void>(
    context,
    semanticLabel: GameCatalogLocalizations.of(
      context,
    ).catalogPicksPopupLabel(picks.state.picks.length),
    builder: (_) => ImportPicksPopup(
      picks: picks,
      remote: remote,
      mayChooseExpansions: mayChooseExpansions,
      sourceNames: sourceNames,
      onOpen: onOpen,
      onFinished: onFinished,
      liveTopics: liveTopics,
      newPoller: newPoller,
    ),
  );
}

/// The games picked on the search screen, each under a heading of its own,
/// with one button that imports them all, and then how each import goes
/// (#595).
///
/// Host it through [showImportPicksPopup]: it brings its own scroll view,
/// and needs the bounded box a pop-up gives it.
///
/// It is laid out as a quick look is: a title at the head of a scroll view,
/// and a footer pinned under it ([BgePinnedFooter]), which holds whatever
/// has to stay in view however long the list.
///
/// ## Choosing
///
/// The title counts the games. Under it, one section for each game, in the
/// order picked, headed by the game's title. Where the session may ask the
/// DataGateways, the heading folds the game's [ExpansionChecklist] away and
/// back ([CatalogFoldSection]), open at first, so a user ticks one game's
/// expansions, folds it and moves to the next. A screen reader hears the
/// heading with how many expansions it lists, once they have been read.
///
/// With more than [sectionsOpenUpTo] games the sections start folded
/// instead, and a game's checklist is asked for, and so read, only once its
/// section is first unfolded (#1047). Until then its heading says its title
/// alone, and it imports without expansions.
///
/// The checklists and the folds are the [ImportPicksCubit]'s, so they are
/// there again, with nothing read again, when a pop-up closed before Import
/// opens again.
///
/// Where the session may not ask the DataGateways, the pop-up lists the
/// games alone, as plain titles: a heading that folded nothing would be a
/// button that does nothing. A game whose checklist the server refuses
/// after the pop-up opened becomes one too, and still imports alone.
///
/// **Import is pinned in the footer**, as a quick look's is, counting the
/// games and the expansions ticked across them all. It is a direct write:
/// offline it is disabled and says why, in the same tree as online.
/// Everything else here only reads or chooses, and works offline.
///
/// ## Importing
///
/// Import sends every game, with the expansions ticked under it, in one
/// request, and the games are followed as one batch ([GameImportGroup],
/// #1047). Each section becomes its game's progress
/// ([GameImportGroupSections]), unfolded, or folded with more than
/// [sectionsOpenUpTo] games, the list back at its first game.
///
/// **One summary says how the imports stand**, in the footer, where the
/// button was, with Try again and Check again for them all
/// ([GameImportGroupFooter]). It is the pop-up's one live region. It is
/// pinned because a live region scrolled out of view isn't heard on Android,
/// and the list is long. It is in the footer, not in a band of its own over
/// the list, because the footer is the one pinned place whose height is
/// capped: at most half the pop-up, scrolling within itself past that, so at
/// a large text size in a short window the list still has room. It takes
/// focus as the button goes, in the button's place, and is no Tab stop: Tab
/// goes on into the games.
///
/// **Nothing opens by itself**: with several games there is no one page to
/// open. Each game imported offers Open, which opens its page over the
/// pop-up, and the pop-up removes itself once the page has arrived. A press
/// while a page is on its way opens no second one.
///
/// ## Too many games
///
/// The server takes at most so many games in one import, the expansions
/// chosen with them counted too. Refused for more, the pop-up goes back to
/// choosing, with its games, folds and ticks, and says so in a banner above
/// Import, until the next press or a change of picks or ticks, which edits
/// what was refused (STYLE_GUIDE §4). A fold leaves it. The banner takes the
/// focus, and hands it on to Import where it goes while holding it. Nothing
/// was imported, so closing then changes nothing either.
///
/// ## Leaving
///
/// The imports stop being followed once the pop-up's route has left:
/// closed, dropped by the router, or removed under a game's page. Each
/// completes the route's `popped`, which is what this listens to: a route
/// on its way out stays mounted through its exit, and polls left running
/// until `dispose` would be sent for a pop-up nobody can see. The group is
/// closed there, and a request still out then ends without a word. The
/// server finishes the imports anyway.
///
/// Then, if Import was pressed, the caller hears which games the server
/// holds so far ([onFinished]).
class ImportPicksPopup extends StatefulWidget {
  const ImportPicksPopup({
    required this.picks,
    required this.remote,
    required this.mayChooseExpansions,
    required this.sourceNames,
    required this.onOpen,
    required this.onFinished,
    this.liveTopics,
    this.newPoller,
    super.key,
  });

  /// The Import button, pinned under the list until it is pressed.
  static const Key importKey = Key('import_picks_popup.import');

  /// The banner saying the server takes fewer games at once.
  static const Key tooManyKey = Key('import_picks_popup.too_many');

  /// The section of the picked game [key], heading and all, while choosing.
  /// Importing, it is [GameImportGroupSections.sectionKey].
  static Key sectionKey(ImportPickKey key) =>
      Key('import_picks_popup.section.${key.gatewayId}.${key.externalId}');

  /// The search screen's picks: the games listed, their checklists and
  /// which sections are folded.
  final ImportPicksCubit picks;

  final GamesRemoteDataSource remote;

  /// Whether each game has its checklist of expansions. Without it nothing
  /// is read, and each game imports alone.
  final bool mayChooseExpansions;

  /// DataGateway names by id, for the checklists' headings and notes.
  final Map<String, String> sourceNames;

  /// Opens a game an import made, by its id, from this pop-up's context.
  /// Null opens nothing, and no game offers Open.
  final void Function(BuildContext popup, String gameId)? onOpen;

  /// Called once the pop-up's route has left after Import was pressed, with
  /// every game the server holds by then, by its pick.
  final void Function(Map<ImportPickKey, String> importedGameIds) onFinished;

  /// The session's live topics, which the imports are followed on (#1131).
  /// Null, as on a server with no socket, follows them by polling.
  final LiveTopics? liveTopics;

  /// Makes the poller the imports are followed through, in place of
  /// [liveTopics]. Null makes the group's own.
  final ImportBatchPoller Function()? newPoller;

  @override
  State<ImportPicksPopup> createState() => _ImportPicksPopupState();
}

/// One game the pop-up lists: a pick, as it was when the pop-up opened.
typedef _Listed = ({ImportPickKey key, GameSearchSourceHit pick});

class _ImportPicksPopupState extends State<ImportPicksPopup> {
  /// The games listed, in the order picked. Read once, as the pop-up opens:
  /// what the pop-up lists and imports doesn't change under the user.
  late final List<_Listed> _games;

  /// The checklist of each game asked for so far: every game's at once, or,
  /// past [sectionsOpenUpTo] games, each as its section is first unfolded.
  final Map<ImportPickKey, ExpansionChecklistCubit> _checklists = {};

  /// What redraws the pop-up while choosing: the picks' folds and each
  /// checklist's ticks.
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// The imports, once Import has been pressed.
  GameImportGroup? _group;

  /// What hears the imports refused for too many games.
  StreamSubscription<GameImportGroupState>? _groupSubscription;

  /// The most games the server takes, while the banner says it.
  int? _tooMany;

  /// The summary's focus node. It takes focus as Import goes, and is no
  /// Tab stop.
  final FocusNode _summaryFocus = FocusNode(
    debugLabel: 'ImportPicksPopup summary',
    skipTraversal: true,
  );

  /// The too-many banner's focus node. It takes focus as the summary goes,
  /// and is no Tab stop.
  final FocusNode _tooManyFocus = FocusNode(
    debugLabel: 'ImportPicksPopup too many games',
    skipTraversal: true,
  );

  /// Import's focus node. It takes focus as the too-many banner goes.
  final FocusNode _importFocus = FocusNode(
    debugLabel: 'ImportPicksPopup Import',
  );

  /// On the list's content, to find the scroll view it is in.
  final GlobalKey _listKey = GlobalKey(debugLabel: 'ImportPicksPopup list');

  /// The route this pop-up is in, once it has been read.
  ModalRoute<Object?>? _route;

  /// Has the imports read again as the app comes back to the foreground: no
  /// frame is heard while it is suspended (#1131).
  late final AppLifecycleListener _lifecycle;

  /// Whether that route has left: see "Leaving".
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _group?.lookAgain());
    final picks = widget.picks;
    _games = [
      for (final pick in picks.state.picks) (key: pick.pickKey, pick: pick),
    ];
    var picked = picks.state.picks;
    _subscriptions.add(
      picks.stream.listen((state) {
        // The banner was about the picks as they were.
        if (!listEquals(state.picks, picked)) _retireTooMany();
        picked = state.picks;
        // A section unfolded since asks for its checklist.
        if (_group == null) _askForShown();
        _redraw(state);
      }),
    );
    _askForShown();
  }

  /// Asks for the checklist of each game that shows one: every game's with no
  /// more than [sectionsOpenUpTo], and otherwise those asked for before and
  /// those unfolded.
  void _askForShown() {
    final picks = widget.picks;
    if (!widget.mayChooseExpansions || picks.isClosed) return;
    final many = _games.length > sectionsOpenUpTo;
    for (final game in _games) {
      if (_checklists.containsKey(game.key)) continue;
      // Before the pick is looked up, which goes through them all: with any
      // number of games, most are folded and unread.
      if (many &&
          picks.state.folded.contains(game.key) &&
          !picks.hasChecklist(game.pick)) {
        continue;
      }
      if (!picks.state.isPicked(game.pick)) continue;
      _ask(game);
    }
  }

  /// Asks the picks for [game]'s checklist, which reads its expansions the
  /// first time, and follows it.
  void _ask(_Listed game) {
    final checklist = widget.picks.checklistFor(game.pick);
    _checklists[game.key] = checklist;
    var ticked = checklist.tickedIn(game.key.gatewayId);
    _subscriptions.add(
      checklist.stream.listen((state) {
        if (state is ExpansionChecklistRefused) _parkFocusFrom(game.key);
        // The banner counted the expansions too.
        final now = checklist.tickedIn(game.key.gatewayId);
        if (!listEquals(now, ticked)) _retireTooMany();
        ticked = now;
        _redraw(state);
      }),
    );
    // Refused at once, by a grant already refused, before it could be heard.
    if (checklist.state is ExpansionChecklistRefused) _parkFocusFrom(game.key);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Called again when the route's status changes, and when the pop-up
    // changes form: each route is listened to once.
    final route = ModalRoute.of(context);
    if (route != null && !identical(route, _route)) {
      _route = route;
      unawaited(
        route.popped.then((_) {
          if (identical(_route, route)) _stop();
        }),
      );
    }
  }

  @override
  void dispose() {
    // Already done, where the route left first.
    _stop();
    _lifecycle.dispose();
    _summaryFocus.dispose();
    _tooManyFocus.dispose();
    _importFocus.dispose();
    super.dispose();
  }

  /// Gives focus held in the section of [key], while choosing, to the
  /// pop-up itself. The section's heading goes as the server refuses its
  /// checklist, and focus would otherwise fall back to whatever the pop-up
  /// focused last. Called before the frame that takes it.
  void _parkFocusFrom(ImportPickKey key) {
    if (!mounted || _group != null) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return;
    final section = ImportPicksPopup.sectionKey(key);
    var inside = false;
    focused.visitAncestorElements((element) {
      inside = element.widget.key == section;
      return !inside;
    });
    if (!inside) return;
    FocusScope.of(context, createDependency: false).requestScopeFocus();
  }

  /// Takes the too-many banner down, the user having edited what it was
  /// about. Focus on it goes to Import, or, where Import is disabled, to
  /// what holds Import's place. Called before the frame that takes it.
  void _retireTooMany() {
    if (_tooMany == null) return;
    if (_tooManyFocus.hasFocus) {
      BgeFocusPark.orParked(_importFocus)?.requestFocus();
    }
    _tooMany = null;
  }

  void _redraw(Object? _) {
    if (mounted) setState(() {});
  }

  /// Stops following the imports, for good, and tells the caller what they
  /// came to: see "Leaving".
  void _stop() {
    if (_stopped) return;
    _stopped = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();

    final group = _group;
    if (group == null) return;
    final imported = group.heldGameIds;
    _closeGroup();
    widget.onFinished(imported);
  }

  void _closeGroup() {
    unawaited(_groupSubscription?.cancel());
    _groupSubscription = null;
    unawaited(_group?.close());
  }

  /// Starts every game's import, in one request, and turns the sections into
  /// progress.
  void _start() {
    if (_group != null || _stopped) return;
    final group = GameImportGroup(
      remote: widget.remote,
      games: [
        for (final game in _games)
          (
            game: ImportGame(
              gatewayId: game.key.gatewayId,
              externalId: game.key.externalId,
              // While a checklist loads, or after it failed, none are
              // ticked.
              expansionExternalIds:
                  _checklists[game.key]?.tickedIn(game.key.gatewayId) ??
                  const [],
            ),
            title: game.pick.hit.title,
            // The titles of its expansions, as its checklist had them, for
            // the progress's rows.
            titlesByExternalId:
                _checklists[game.key]?.titlesByExternalId ?? const {},
          ),
      ],
      liveTopics: widget.newPoller == null ? widget.liveTopics : null,
      newPoller: widget.newPoller,
    );
    _groupSubscription = group.stream.listen(_onGroupState);
    group.start();
    // What they would list isn't shown again, nor imported.
    widget.picks.dropWaitingReads();
    setState(() {
      _group = group;
      _tooMany = null;
    });
    // Once the frame that takes the button away is built: a request made
    // then wins over the pop-up's focus history, and the sections are as
    // tall as their progress.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Refused already, where the server answered before the frame.
      if (!mounted || !identical(_group, group)) return;
      _summaryFocus.requestFocus();
      final list = _listKey.currentContext;
      if (list != null) Scrollable.maybeOf(list)?.position.jumpTo(0);
    });
  }

  /// Goes back to choosing where the server has refused the import for its
  /// number of games: see "Too many games".
  void _onGroupState(GameImportGroupState state) {
    final max = state.tooManyMax;
    if (max == null || !mounted || _stopped) return;
    _closeGroup();
    setState(() {
      _group = null;
      _tooMany = max;
    });
    // Those still waiting as the imports started were dropped, unread.
    _checklists.removeWhere((_, checklist) => checklist.isClosed);
    _askForShown();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tooMany != null) _tooManyFocus.requestFocus();
    });
  }

  /// Opens the game [gameId] from the pop-up, unless a page it opened is
  /// still on its way.
  void _open(BuildContext _, String gameId) {
    final onOpen = widget.onOpen;
    if (onOpen == null || _stopped) return;
    void open() => onOpen(context, gameId);
    if (_route case final BgeRemoveWhenCovered<Object?> route) {
      route.openPage(open);
    } else {
      open();
    }
  }

  void _setFolded(ImportPickKey key, {required bool folded}) {
    // The pop-up hears of it from the picks, as it does of a fold made
    // anywhere else.
    if (!widget.picks.isClosed) widget.picks.setFolded(key, folded: folded);
  }

  /// How many expansions [checklist] lists, once it has been read.
  static int? _expansionCount(ExpansionChecklistCubit checklist) =>
      switch (checklist.state) {
        ExpansionChecklistReady(:final results) =>
          results.byDataGateway.values.fold<int>(
            0,
            (count, hits) => count + hits.length,
          ),
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final group = _group;
    final folded = widget.picks.state.folded;
    // How far the summary's ring reaches in from its box. The footer is
    // inset by that much less, and the button by that much more, so the
    // summary's banner starts where the list's words do.
    final reach = GameImportGroupFooter.reachOf(tokens);

    // One tree while choosing and while importing, so the list keeps its
    // scroll view as the button gives way to the summary.
    return BgePinnedFooter(
      // As tall as its content, which the pop-up is sized to.
      shrinkWrap: true,
      footerPadding: EdgeInsets.symmetric(
        horizontal: tokens.spaceMd - reach,
        vertical: tokens.spaceSm,
      ),
      // A traversal group each, as a page gives its content and its footer:
      // Tab takes the list first, wherever it is scrolled to.
      body: FocusTraversalGroup(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
          child: Column(
            key: _listKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // In the scroll view, as a quick look's title is: pinned, it
              // would take its room from the list at every text size.
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tokens.spaceMd,
                  0,
                  tokens.spaceMd,
                  tokens.spaceSm,
                ),
                // The pop-up is a page of its own, so its title is 1
                // (#1101).
                child: BgeHeading(
                  l10n.catalogPicksPopupLabel(_games.length),
                  headingLevel: 1,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (group != null)
                GameImportGroupSections(
                  group: group,
                  onOpen: widget.onOpen == null ? null : _open,
                )
              else
                for (final game in _games)
                  KeyedSubtree(
                    key: ImportPicksPopup.sectionKey(game.key),
                    child: _section(
                      context,
                      l10n,
                      tokens,
                      game,
                      folded: folded.contains(game.key),
                    ),
                  ),
            ],
          ),
        ),
      ),
      footer: FocusTraversalGroup(
        child: SingleChildScrollView(
          // Never the route's primary scroll view, which is the list's.
          primary: false,
          child: group == null
              ? _choosingFooter(context, l10n, tokens, reach)
              : GameImportGroupFooter(
                  group: group,
                  summaryFocus: _summaryFocus,
                ),
        ),
      ),
    );
  }

  /// What is pinned while choosing: Import, under the banner of an import
  /// refused for its number of games.
  Widget _choosingFooter(
    BuildContext context,
    GameCatalogLocalizations l10n,
    BgeTokens tokens,
    double reach,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_tooMany case final max?)
        ImportTooManyBanner(
          max: max,
          focusNode: _tooManyFocus,
          bannerKey: ImportPicksPopup.tooManyKey,
        ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: reach),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          // As tall as the button, not as the footer's cap.
          heightFactor: 1,
          child: _importButton(context, l10n),
        ),
      ),
    ],
  );

  /// One game's section while choosing: its checklist where there is one, and
  /// otherwise its title alone.
  Widget _section(
    BuildContext context,
    GameCatalogLocalizations l10n,
    BgeTokens tokens,
    _Listed game, {
    required bool folded,
  }) {
    final checklist = _checklists[game.key];
    final title = game.pick.hit.title;
    final inset = EdgeInsets.symmetric(horizontal: tokens.spaceMd);

    if (!widget.mayChooseExpansions ||
        checklist?.state is ExpansionChecklistRefused) {
      // As a fold's heading is drawn, with nothing to press.
      return ListTile(
        title: Text(title, style: Theme.of(context).textTheme.titleSmall),
      );
    }

    // Not asked for yet: its section is folded, and unfolding it asks.
    final count = checklist == null ? null : _expansionCount(checklist);
    return CatalogFoldSection(
      title: title,
      spokenTitle: count == null
          ? null
          : l10n.catalogPicksSectionSpoken(title, count),
      folded: folded,
      onFoldedChanged: (value) => _setFolded(game.key, folded: value),
      child: checklist == null
          ? const SizedBox.shrink()
          : Padding(
              padding: inset,
              child: BlocProvider<ExpansionChecklistCubit>.value(
                value: checklist,
                child: ExpansionChecklist(
                  sourceNames: widget.sourceNames,
                  // The section's heading is the game's, and each Select all
                  // says whose expansions it ticks.
                  showHeading: false,
                  subject: title,
                ),
              ),
            ),
    );
  }

  /// The Import button, counting the games and the expansions ticked under
  /// them all. A direct write: offline it is disabled and says why (#49),
  /// with the same tree as online.
  Widget _importButton(BuildContext context, GameCatalogLocalizations l10n) {
    final offline = BgeConnectivityScope.offlineOf(context);
    final expansions = _games.fold<int>(
      0,
      (count, game) =>
          count +
          (_checklists[game.key]?.tickedIn(game.key.gatewayId).length ?? 0),
    );
    final label = expansions == 0
        ? l10n.catalogPicksImport(_games.length)
        : l10n.catalogPicksImportWithExpansions(_games.length, expansions);
    return BgeOnlineOnly(
      child: FilledButton(
        key: ImportPicksPopup.importKey,
        focusNode: _importFocus,
        onPressed: offline ? null : _start,
        // Where it wraps, as at a large text size, each line is centred in
        // the button rather than set against its start.
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}
