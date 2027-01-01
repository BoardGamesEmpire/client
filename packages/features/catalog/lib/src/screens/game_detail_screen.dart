import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/bloc/game_detail_bloc.dart';
import 'package:game_catalog/src/bloc/game_detail_event.dart';
import 'package:game_catalog/src/bloc/game_detail_state.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';
import 'package:game_catalog/src/screens/game_detail_collection.dart';
import 'package:game_catalog/src/widgets/catalog_facts.dart';
import 'package:game_catalog/src/widgets/catalog_slivers.dart';
import 'package:game_catalog/src/widgets/cover_beside_title.dart';
import 'package:game_catalog/src/widgets/game_description.dart';
import 'package:game_catalog/src/widgets/game_detail_platforms.dart';
import 'package:game_catalog/src/widgets/share_game_dialog.dart';
import 'package:game_filters/game_filters.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// One game (#42): its facts, its description as Markdown (#472), and the
/// platforms it is available on.
///
/// ## The collection comes as callbacks
///
/// Each platform is a chip that says whether the user owns the game there,
/// and one button under the chips adds it on another (#708): see
/// [GameDetailPlatforms]. What the user owns, the add and the opening of an
/// owned copy all come from [collection], which the shell supplies, so the
/// catalog needs nothing of the collection feature. Null, the chips are
/// plain labels and there is no add button, as the household list offers no
/// create without a way to send one (#269). An empty list of platforms means
/// the game is on none, or the caller may not read its platform games.
///
/// ## A game found gone
///
/// A game the server no longer has, or this user may no longer read, is
/// reported to [onGone] as soon as the server says so, so the lists already
/// open can take it down: the one it was opened from, and any beneath that.
///
/// ## Editing
///
/// An Edit action in the app bar opens the game's edit page through
/// [onEdit] (#1290), for a caller [access] lets edit this game
/// ([mayEditGame], with [userId] for a game they created). It follows
/// [access] as its answer changes, and shows only on a game read from the
/// server: a copy from this device may be out of date, and the edit page
/// reads the server anyway. Unknown access, a null [access] or a null
/// [onEdit] offer no Edit.
///
/// The game's id arriving on [edited] reads the game again
/// ([GameDetailRefreshRequested]), however the edit page was reached:
/// through Edit, or straight from a link with this page built beneath it.
/// The page is left as it is until the answer comes, so focus handed back to
/// Edit stays there. The page never shows the save's own answer, which
/// lacks the game's relations.
///
/// ## Sharing
///
/// With a [shareLink], a More actions menu in the app bar, after Edit, holds
/// Share link, or Copy link where the link is copied (#1577). It shows on a
/// game from this device's copy too, since the link is built from the id
/// alone, and on no page without a game on it.
///
/// A game the user created that not everyone can see asks first
/// ([confirmShareGame]): its link opens nothing for someone its reach leaves
/// out. Anyone else's game shares at once, as does one whose creator isn't
/// known, or while [userId] names no one.
///
/// ## Links
///
/// A link in the description opens through [openLink], outside the app. The
/// default is the platform's browser or mail client (`url_launcher`); tests
/// pass their own.
class GameDetailScreen extends StatelessWidget {
  const GameDetailScreen({
    required this.gameId,
    required this.remote,
    this.cache,
    this.onGone,
    this.collection,
    this.access,
    this.userId,
    this.onEdit,
    this.edited,
    this.shareLink,
    this.openLink = openLinkExternally,
    super.key,
  });

  static const Key loadingKey = Key('catalog_detail.loading');
  static const Key unavailableKey = Key('catalog_detail.unavailable');
  static const Key errorKey = Key('catalog_detail.error');
  static const Key fromCacheBannerKey = Key('catalog_detail.from_cache');
  static const Key factsKey = Key('catalog_detail.facts');
  static const Key descriptionKey = Key('catalog_detail.description');

  /// Per-platform key: `catalog_detail.platform_<platformGameId>`.
  static Key platformKey(String platformGameId) =>
      Key('catalog_detail.platform_$platformGameId');

  /// The one add button, under the platforms.
  static const Key addKey = Key('catalog_detail.add');

  /// The Edit action in the app bar (#1290).
  static const Key editKey = Key('catalog_detail.edit');

  /// The More actions button in the app bar (#1577).
  static const Key moreActionsKey = Key('catalog_detail.more_actions');

  /// The menu's Share link item, or Copy link where the link is copied.
  static const Key shareKey = Key('catalog_detail.share');

  /// The action that goes on, in the dialog that asks before a game not
  /// everyone can see is shared.
  static const Key shareAnywayKey = Key('catalog_detail.share_anyway');

  static final BgeLogger _log = BgeLogger('bge.catalog.detail.link');

  /// Opens [uri] in the platform's own app for it: the browser for a web
  /// link, the mail client for `mailto`. A failure is logged, not shown:
  /// the link stays on screen to copy.
  static Future<void> openLinkExternally(Uri uri) async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) _log.info('No app opened a description link');
    } on Object catch (error, stackTrace) {
      _log.warn(
        'Opening a description link failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// The game's id, from the route, unvalidated. An id that cannot name a
  /// game shows the unavailable state.
  final String gameId;
  final GamesRemoteDataSource remote;

  /// The user-session games cache, or null where there is none.
  final GameRepository? cache;

  /// Told the game's id when it turns out to be gone. Null tells no one.
  final void Function(String gameId)? onGone;

  /// What the page can do with the user's collection (#708). Null offers no
  /// add and says nothing of ownership.
  final GameDetailCollection? collection;

  /// What the signed-in user may do, which decides whether Edit shows.
  /// Null offers no Edit.
  final CallerAccessRepository? access;

  /// Answers the signed-in user's id, for a game they created: see
  /// [mayEditGame]. Asked each time the page decides whether Edit shows, so
  /// a user named only after the page was built still counts. Null, or an
  /// answer of null, names no one.
  final String? Function()? userId;

  /// Opens the edit page for the game with this id. Edit is inert until
  /// this page is uncovered again, however the edit page went: by a pop, or
  /// taken by the router without one, as the browser's Back does on the web.
  /// A future that completes before then, as one that fails to open does,
  /// lets Edit go sooner. Null offers no Edit.
  final Future<void> Function(String gameId)? onEdit;

  /// The id of each game whose edits were saved, as each is saved. This
  /// game's id reads it again; any other is ignored. Null reads nothing
  /// again.
  final Stream<String>? edited;

  /// Shares a link to the game (#1577), by its id: the feature package knows
  /// neither the route table nor the server. Null offers no More actions
  /// menu.
  final BgeShareLink? shareLink;

  /// Opens a description link outside the app.
  final Future<void> Function(Uri uri) openLink;

  @override
  Widget build(BuildContext context) => BlocProvider<GameDetailBloc>(
    // Keyed on the game, as the DataGateway form is on its row: go_router
    // keys a page by its path pattern, so going from one game straight to
    // another rebuilds this screen in place, and a new id needs a new bloc.
    key: ValueKey<String>(gameId),
    create: (_) => GameDetailBloc(
      gameId: gameId,
      remote: remote,
      cache: cache,
      onGone: onGone,
    )..add(const GameDetailLoadRequested()),
    child: _GameDetailPage(
      gameId: gameId,
      collection: collection,
      access: access,
      userId: userId,
      onEdit: onEdit,
      edited: edited,
      shareLink: shareLink,
      openLink: openLink,
    ),
  );
}

class _GameDetailPage extends StatefulWidget {
  const _GameDetailPage({
    required this.gameId,
    required this.openLink,
    this.collection,
    this.access,
    this.userId,
    this.onEdit,
    this.edited,
    this.shareLink,
  });

  final String gameId;
  final GameDetailCollection? collection;
  final CallerAccessRepository? access;
  final String? Function()? userId;
  final Future<void> Function(String gameId)? onEdit;
  final Stream<String>? edited;
  final BgeShareLink? shareLink;
  final Future<void> Function(Uri uri) openLink;

  @override
  State<_GameDetailPage> createState() => _GameDetailPageState();
}

class _GameDetailPageState extends State<_GameDetailPage> {
  static final BgeLogger _log = BgeLogger('bge.catalog.detail');

  /// Whether the edit page is open from here: Edit is inert meanwhile, so a
  /// second press, landing before its route covers this page, opens nothing
  /// more. Let go once this page is uncovered, or [_GameDetailPage.onEdit]
  /// completes, whichever comes first.
  bool _editing = false;

  /// Hears [_GameDetailPage.edited], from [initState] until [dispose].
  StreamSubscription<String>? _edited;

  @override
  void initState() {
    super.initState();
    _edited = _listenForEdits(widget.edited);
  }

  @override
  void didUpdateWidget(_GameDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // `!=`, not `identical`: a controller's `stream` is a new wrapper on
    // each read, and wrappers of one controller are equal.
    if (widget.edited != oldWidget.edited) {
      unawaited(_edited?.cancel());
      _edited = _listenForEdits(widget.edited);
    }
  }

  @override
  void dispose() {
    unawaited(_edited?.cancel());
    super.dispose();
  }

  /// Reads the game again each time its id arrives on [edited].
  StreamSubscription<String>? _listenForEdits(Stream<String>? edited) =>
      edited?.listen((gameId) {
        if (!mounted || gameId != widget.gameId) return;
        context.read<GameDetailBloc>().add(const GameDetailRefreshRequested());
      });

  /// Whether Edit shows for [game], read from the server unless [fromCache].
  bool _mayEdit(Game game, {required bool fromCache}) {
    final access = widget.access;
    return !fromCache &&
        widget.onEdit != null &&
        access != null &&
        mayEditGame(access.current, game, userId: widget.userId?.call());
  }

  /// Opens the edit page, with Edit inert until it closes. A save there
  /// reads the game again through [_GameDetailPage.edited], not through
  /// this. An edit page that fails to open, or throws, is logged: an error
  /// escaping here would reach the app's crash prompt.
  ///
  /// The future is only an early release: go_router completes a push only
  /// on a pop, and the browser's Back takes a pushed page without one. So
  /// Edit is let go as this page is uncovered too ([_uncovered]).
  Future<void> _edit() async {
    final onEdit = widget.onEdit;
    if (_editing || onEdit == null) return;
    setState(() => _editing = true);
    try {
      await onEdit(widget.gameId);
    } on Object catch (error, stackTrace) {
      _log.warn(
        'Opening the game edit page failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    _uncovered();
  }

  /// Lets Edit go: the edit page has gone, however it went.
  void _uncovered() {
    if (mounted && _editing) setState(() => _editing = false);
  }

  /// Whether sharing [game] asks first (#1577): the user created it, and not
  /// everyone can see it. The user's id is asked now, as Edit's is, so a
  /// user named only after the page was built still counts. A reach this
  /// client doesn't know asks too.
  bool _asksBeforeSharing(Game game) {
    final userId = widget.userId?.call();
    return game.reach != Reach.public &&
        userId != null &&
        game.createdById == userId;
  }

  /// Shares [game]'s link, pressed on [button], the menu's button: the item
  /// went as the menu closed. [label] is the item's.
  ///
  /// Nothing is awaited between the dialog's answer and the share. The
  /// answer completes as the dialog's own button is pressed, so a copy on
  /// the web is still part of that press.
  Future<void> _share(BuildContext button, Game game, String label) async {
    final link = widget.shareLink;
    if (link == null) return;
    if (_asksBeforeSharing(game)) {
      final goOn = await confirmShareGame(
        context,
        actionLabel: label,
        actionKey: GameDetailScreen.shareAnywayKey,
      );
      // The dialog is on the root navigator, so it outlives a page the
      // router took from under it.
      if (!goOn || !mounted || !button.mounted) return;
    }
    await link.share(button, game.id);
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt as the access changes, so Edit comes and goes with it. Above
    // the states, so that every state is a BgePage in the same place, and
    // the app bar and its Back keep their elements, focus and semantics as
    // the state changes. One shape with an access to follow or without; it
    // reads the repository's current answer, never the stream's last value.
    return ReadAgainWhenUncovered(
      onUncovered: _uncovered,
      child: StreamBuilder<CallerAccess>(
        stream: widget.access?.changes,
        builder: (context, _) => BlocBuilder<GameDetailBloc, GameDetailState>(
          builder: _page,
        ),
      ),
    );
  }

  /// The app bar's actions for [game]: Edit where the user may edit it, then
  /// More actions where there is a link to share. Null for neither.
  List<Widget>? _actions(
    GameCatalogLocalizations l10n,
    Game game, {
    required bool fromCache,
  }) {
    final link = widget.shareLink;
    final shareLabel = link == null
        ? null
        : link.opensSheet
        ? l10n.catalogDetailShareLink
        : l10n.catalogDetailCopyLink;
    final actions = [
      if (_mayEdit(game, fromCache: fromCache))
        _EditAction(inert: _editing, onPressed: _edit),
      if (shareLabel != null)
        _MoreActions(
          shareLabel: shareLabel,
          onShare: (button) => unawaited(_share(button, game, shareLabel)),
        ),
    ];
    return actions.isEmpty ? null : actions;
  }

  Widget _page(BuildContext context, GameDetailState state) {
    final l10n = GameCatalogLocalizations.of(context);
    void retry() =>
        context.read<GameDetailBloc>().add(const GameDetailLoadRequested());

    return switch (state) {
      GameDetailLoading() => BgePage(
        title: Text(l10n.catalogDetailTitle),
        centerVertically: true,
        child: Center(
          child: BgeLoadingState(
            key: GameDetailScreen.loadingKey,
            label: l10n.catalogDetailLoading,
          ),
        ),
      ),
      GameDetailUnavailable() => BgePage(
        title: Text(l10n.catalogDetailTitle),
        centerVertically: true,
        child: Column(
          key: GameDetailScreen.unavailableKey,
          children: [
            Text(
              l10n.catalogDetailUnavailableTitle,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const BgeGap.sm(),
            Text(
              l10n.catalogDetailUnavailableBody,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      GameDetailFailed() => BgePage(
        title: Text(l10n.catalogDetailTitle),
        centerVertically: true,
        child: CatalogErrorState(
          key: GameDetailScreen.errorKey,
          title: l10n.catalogDetailFailedTitle,
          body: l10n.catalogDetailFailedBody,
          onRetry: retry,
        ),
      ),
      GameDetailReady(
        :final game,
        :final platformGames,
        :final fromCache,
      ) =>
        BgePage(
          title: Text(game.title),
          actions: _actions(l10n, game, fromCache: fromCache),
          // The reading measure: the description is prose, and a surface
          // mixing prose with rows takes the prose's width (STYLE_GUIDE).
          child: _GameDetailBody(
            game: game,
            platformGames: platformGames,
            fromCache: fromCache,
            onRetry: retry,
            collection: widget.collection,
            openLink: widget.openLink,
          ),
        ),
    };
  }
}

/// The app bar's More actions menu (#1577), holding Share link, or Copy
/// link where the link is copied.
///
/// Built as the event's is. The panel is held to the screen, so at 2.0 text
/// its entry wraps instead of being clipped, and the button's node says
/// whether the menu is open. The button's focus node is the menu's, and the
/// item takes focus as the menu opens: without both, the arrow keys skip
/// the open menu, and a closed one doesn't hand focus back to its button.
/// A plain [MenuAnchor], since the item doesn't wait for a connection.
class _MoreActions extends StatefulWidget {
  const _MoreActions({required this.shareLabel, required this.onShare});

  /// The item's label.
  final String shareLabel;

  /// Told the item was pressed, with the button's context: the item goes as
  /// the menu closes, and a share sheet points at what is still there.
  final void Function(BuildContext button) onShare;

  @override
  State<_MoreActions> createState() => _MoreActionsState();
}

class _MoreActionsState extends State<_MoreActions> {
  final FocusNode _buttonFocus = FocusNode(debugLabel: 'game more actions');
  final GlobalKey _button = GlobalKey(debugLabel: 'game more actions');

  @override
  void dispose() {
    _buttonFocus.dispose();
    super.dispose();
  }

  void _share() {
    final button = _button.currentContext;
    if (button != null) widget.onShare(button);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    return MenuAnchor(
      childFocusNode: _buttonFocus,
      crossAxisUnconstrained: false,
      menuChildren: [
        MenuItemButton(
          key: GameDetailScreen.shareKey,
          autofocus: true,
          overflowAxis: Axis.vertical,
          onPressed: _share,
          child: Text(widget.shareLabel),
        ),
      ],
      builder: (context, controller, _) => MergeSemantics(
        key: _button,
        child: Semantics(
          expanded: controller.isOpen,
          child: IconButton(
            key: GameDetailScreen.moreActionsKey,
            focusNode: _buttonFocus,
            icon: const Icon(Icons.more_vert),
            tooltip: l10n.catalogDetailMoreActions,
            onPressed: controller.isOpen ? controller.close : controller.open,
          ),
        ),
      ),
    );
  }
}

/// The app bar's Edit (#1290): an icon button named "Edit game", inert
/// while the edit page it opened is open (STYLE_GUIDE, "Disable, don't
/// hide"). [BgeInertButton] builds its one semantics node, named by its
/// label, so the tooltip only shows the name.
class _EditAction extends StatelessWidget {
  const _EditAction({required this.inert, required this.onPressed});

  final bool inert;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = GameCatalogLocalizations.of(context).catalogDetailEdit;
    return BgeInertButton(
      inert: inert,
      label: label,
      onPressed: onPressed,
      builder: (context, focusNode, onPressed) => IconButton(
        key: GameDetailScreen.editKey,
        focusNode: focusNode,
        onPressed: onPressed,
        tooltip: label,
        icon: const Icon(Icons.edit_outlined),
      ),
    );
  }
}

class _GameDetailBody extends StatelessWidget {
  const _GameDetailBody({
    required this.game,
    required this.platformGames,
    required this.fromCache,
    required this.onRetry,
    required this.openLink,
    this.collection,
  });

  /// The largest the game's image may be drawn.
  static const double _imageExtent = 160;

  final Game game;
  final List<PlatformGame> platformGames;
  final bool fromCache;
  final VoidCallback onRetry;
  final GameDetailCollection? collection;
  final Future<void> Function(Uri uri) openLink;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final theme = Theme.of(context);
    final facts = detailFacts(
      l10n,
      GameFiltersLocalizations.of(context),
      game,
    );
    final subtitle = game.subtitle;
    final description = game.description;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fromCache) ...[
          CatalogFromCacheBanner(
            key: GameDetailScreen.fromCacheBannerKey,
            message: l10n.catalogDetailFromCache,
            onRetry: onRetry,
          ),
          const BgeGap.md(),
        ],
        CoverBesideTitle(
          cover: BgeThumbnail(
            url: game.image ?? game.thumbnail,
            fallbackUrl: game.thumbnail,
            extent: _imageExtent,
            placeholderIcon: Icons.casino_outlined,
            whole: true,
          ),
          coverExtent: _imageExtent,
          titleFontSize:
              theme.textTheme.headlineSmall?.fontSize ??
              BgeTypography.headlineSmall,
          titles: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Under the app bar's title, which names the game too (#1101).
              BgeHeading(
                game.title,
                headingLevel: 2,
                style: theme.textTheme.headlineSmall,
              ),
              if (subtitle != null && subtitle.isNotEmpty)
                Text(subtitle, style: theme.textTheme.titleMedium),
              if (facts.isNotEmpty) ...[
                const BgeGap.sm(),
                CatalogFactList(facts, key: GameDetailScreen.factsKey),
              ],
            ],
          ),
        ),
        if (platformGames.isNotEmpty) ...[
          CatalogSectionHeading(l10n.catalogDetailAvailableOn),
          GameDetailPlatforms(
            game: game,
            platformGames: platformGames,
            collection: collection,
          ),
        ],
        if (description != null && description.trim().isNotEmpty) ...[
          CatalogSectionHeading(l10n.catalogDetailDescription),
          GameDescription(
            key: GameDetailScreen.descriptionKey,
            markdown: description,
            onOpenLink: openLink,
          ),
        ],
      ],
    );
  }
}
