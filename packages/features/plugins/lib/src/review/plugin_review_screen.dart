import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/review/plugin_confirmations.dart';
import 'package:plugins/src/review/plugin_review_bloc.dart';
import 'package:plugins/src/review/plugin_review_event.dart';
import 'package:plugins/src/review/plugin_review_state.dart';
import 'package:plugins/src/review/widgets/advisory_section.dart';
import 'package:plugins/src/review/widgets/analysis_section.dart';
import 'package:plugins/src/review/widgets/permission_list.dart';
import 'package:plugins/src/widgets/leave_when_current.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// What a plugin is and what it asks for, before it is installed (#236).
///
/// It takes a checksum and always reads the review by it, so a reload and a
/// shared link open the same page the Add plugin page does.
///
/// ## Confirming
///
/// Whatever could harm the server is retyped, each name in a field right under
/// what it names: a critical permission, a forbidden import, a package with a
/// serious known problem. A check for those problems that could not run is a
/// box to tick instead, since there is no name to type. Install is pinned
/// under the review, and a press with something left to confirm goes to the
/// first of them.
///
/// Where nothing the admin confirms would help, there is no Install: the
/// footer says why in its place, with a button that reads the review again,
/// since what stops it can be put right elsewhere. Where that is another
/// DataGateway's name, the page leads to the DataGateways.
///
/// ## When the review changes
///
/// [PluginReviewBloc] reads it again when the server says it is out of date,
/// and when the page comes back into view. What was typed stays for each name
/// the new one still asks for.
class PluginReviewScreen extends StatelessWidget {
  const PluginReviewScreen({
    required this.remote,
    required this.sha256,
    required this.onInstalled,
    required this.onAddAgain,
    this.onOpenDataGateways,
    this.openLink = openLinkExternally,
    super.key,
  });

  static const Key loadingKey = Key('plugin_review.loading');
  static const Key deniedKey = Key('plugin_review.denied');
  static const Key failedKey = Key('plugin_review.failed');
  static const Key goneKey = Key('plugin_review.gone');
  static const Key addAgainKey = Key('plugin_review.add_again');
  static const Key blockedKey = Key('plugin_review.blocked');
  static const Key openDataGatewaysKey = Key(
    'plugin_review.open_data_gateways',
  );
  static const Key readAgainKey = Key('plugin_review.read_again');
  static const Key installKey = Key('plugin_review.install');
  static const Key outcomeKey = Key('plugin_review.outcome');

  static final BgeLogger _logger = BgeLogger('bge.plugins.review.link');

  final PluginArtifactRemoteDataSource remote;

  /// The posted plugin artifact's checksum.
  final String sha256;

  /// Opens the installed plugin's page. Called once this page is on top, and
  /// not at all once the user has left it.
  final void Function(BuildContext context, String slug) onInstalled;

  /// Opens the Add plugin page, for a plugin artifact the server no longer
  /// holds.
  final void Function(BuildContext context) onAddAgain;

  /// Opens the DataGateways over this page, to rename the one that has the
  /// plugin's name. Null where there is no such page.
  final void Function(BuildContext context)? onOpenDataGateways;

  /// Opens a security advisory outside the app.
  final Future<void> Function(Uri uri) openLink;

  /// Opens [uri] in the browser. A failure is logged, not shown: the link
  /// stays on screen.
  static Future<void> openLinkExternally(Uri uri) async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) _logger.info('No app opened an advisory link');
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Opening an advisory link failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Widget build(BuildContext context) => BlocProvider<PluginReviewBloc>(
    // Keyed on the checksum: go_router keys a page by its path pattern, so
    // going from one review straight to another rebuilds this screen in place.
    key: ValueKey<String>(sha256),
    create: (_) =>
        PluginReviewBloc(remote: remote, sha256: sha256)
          ..add(const PluginReviewLoadRequested()),
    child: Builder(
      builder: (context) => ReadAgainWhenUncovered(
        onUncovered: () => context.read<PluginReviewBloc>().add(
          const PluginReviewLoadRequested(),
        ),
        child: _PluginReviewView(
          onInstalled: onInstalled,
          onAddAgain: onAddAgain,
          onOpenDataGateways: onOpenDataGateways,
          openLink: openLink,
        ),
      ),
    ),
  );
}

class _PluginReviewView extends StatefulWidget {
  const _PluginReviewView({
    required this.onInstalled,
    required this.onAddAgain,
    required this.onOpenDataGateways,
    required this.openLink,
  });

  final void Function(BuildContext context, String slug) onInstalled;
  final void Function(BuildContext context) onAddAgain;
  final void Function(BuildContext context)? onOpenDataGateways;
  final Future<void> Function(Uri uri) openLink;

  @override
  State<_PluginReviewView> createState() => _PluginReviewViewState();
}

class _PluginReviewViewState extends State<_PluginReviewView> {
  final PluginConfirmations _confirmations = PluginConfirmations();

  /// What the form held when the review was last taken in or edited, to tell
  /// an edit from a review that asks for other names.
  Map<String, Object?> _values = const {};
  StreamSubscription<Object?>? _edits;

  /// On the app bar's title, which takes focus only when sent there: it is no
  /// Tab stop.
  final FocusNode _heading = FocusNode(
    debugLabel: 'plugin review heading',
    skipTraversal: true,
  );
  final FocusNode _advisories = FocusNode(
    debugLabel: 'plugin review advisories',
    skipTraversal: true,
  );
  final FocusNode _check = FocusNode(debugLabel: 'plugin review check again');

  @override
  void initState() {
    super.initState();
    _edits = _confirmations.form.valueChanges.listen((_) {
      final values = _confirmations.form.value;
      if (!mounted || mapEquals(values, _values)) return;
      _values = values;
      context.read<PluginReviewBloc>().add(const PluginReviewEdited());
    });
  }

  @override
  void dispose() {
    unawaited(_edits?.cancel());
    _confirmations.dispose();
    _heading.dispose();
    _advisories.dispose();
    _check.dispose();
    super.dispose();
  }

  void _onState(BuildContext context, PluginReviewState state) {
    if (state is PluginReviewReady) {
      _confirmations.follow(state.review);
      _values = _confirmations.form.value;
    }

    // What had focus can go with the state it was for: Check again once the
    // check has run, or the whole review.
    final onCheck = BgeFocusPark.hasFocusOf(_check);
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !_isOnPage(focused)) return;
    handFocusOnAfterFrame(
      this.context,
      untouched: focused,
      to: () {
        if (nodeTakesFocus(focused)) return null;
        return onCheck && nodeTakesFocus(_advisories) ? _advisories : _heading;
      },
    );
  }

  /// Whether [node] is a control of this page, and not a route's scope or a
  /// control elsewhere.
  bool _isOnPage(FocusNode node) {
    if (node is FocusScopeNode) return false;
    final at = node.context;
    return at != null &&
        at.mounted &&
        at.findAncestorStateOfType<_PluginReviewViewState>() == this;
  }

  void _install() {
    // A press that can't send marks nothing touched.
    if (BgeConnectivityScope.offlineOf(context)) return;
    final form = _confirmations.form;
    if (!form.valid) {
      form.rejectSubmit();
      return;
    }
    context.read<PluginReviewBloc>().add(const PluginReviewInstallRequested());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final inset = BgeTokens.of(context).spaceLg;

    return BlocConsumer<PluginReviewBloc, PluginReviewState>(
      listener: _onState,
      builder: (context, state) => BgePage.slivers(
        title: Focus(focusNode: _heading, child: Text(l10n.pluginReviewTitle)),
        width: BgePageWidth.pane,
        // The bottom inset ends the sliver instead: round an empty footer it
        // would be a band with nothing in it.
        padding: EdgeInsets.fromLTRB(inset, inset, inset, 0),
        // In every state, so the page keeps one tree.
        footer: _footer(context, state),
        slivers: [
          switch (state) {
            PluginReviewLoading() => BgeStateSliver(
              child: BgeLoadingState(
                key: PluginReviewScreen.loadingKey,
                label: l10n.pluginDetailLoading,
              ),
            ),
            PluginReviewDenied() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginReviewScreen.deniedKey,
                icon: Icons.lock_outline,
                title: l10n.pluginDeniedTitle,
                body: l10n.pluginDeniedBody,
              ),
            ),
            PluginReviewGone() => BgeStateSliver(
              child: BgeEmptyState(
                key: PluginReviewScreen.goneKey,
                icon: Icons.search_off_outlined,
                title: l10n.pluginReviewGoneTitle,
                body: l10n.pluginReviewGoneBody,
                action: FilledButton(
                  key: PluginReviewScreen.addAgainKey,
                  onPressed: () => widget.onAddAgain(context),
                  child: Text(l10n.pluginReviewAddAgain),
                ),
              ),
            ),
            PluginReviewFailed(:final refusal) => BgeStateSliver(
              child: BgeErrorState(
                key: PluginReviewScreen.failedKey,
                icon: refusal == null
                    ? Icons.cloud_off_outlined
                    : Icons.error_outline,
                title: l10n.pluginReviewErrorTitle,
                body: refusal == null
                    ? l10n.pluginListErrorBody
                    : pluginRefusalCopy(l10n, refusal),
                retryLabel: l10n.pluginRetry,
                onRetry: () => context.read<PluginReviewBloc>().add(
                  const PluginReviewLoadRequested(),
                ),
              ),
            ),
            // One box, not a sliver for each section: a rejected Install
            // goes to the first field in reading order, and slivers past the
            // view all report the same place.
            PluginReviewReady() => SliverToBoxAdapter(
              child: ReactiveForm(
                formGroup: _confirmations.form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _sections(context, state),
                ),
              ),
            ),
          },
        ],
      ),
    );
  }

  List<Widget> _sections(BuildContext context, PluginReviewReady state) {
    final l10n = PluginsLocalizations.of(context);
    final review = state.review;
    final blockers = PluginInstallBlocker.of(review);
    final checking = state.activity == PluginReviewActivity.checking;
    final openDataGateways = widget.onOpenDataGateways;
    final canCheck =
        (!state.held || checking) && !BgeConnectivityScope.offlineOf(context);

    return [
      PluginSection(children: _about(context, review)),
      if (blockers.isNotEmpty)
        PluginSection(
          key: PluginReviewScreen.blockedKey,
          heading: l10n.pluginReviewBlockedHeading,
          children: [
            for (final blocker in blockers) ...[
              Text(_blockerCopy(l10n, review, blocker)),
              if (blocker is PluginDataGatewayNameTaken &&
                  openDataGateways != null)
                OutlinedButton(
                  key: PluginReviewScreen.openDataGatewaysKey,
                  onPressed: () => openDataGateways(context),
                  child: Text(l10n.pluginReviewOpenDataGateways),
                ),
            ],
          ],
        ),
      PluginSection(
        heading: l10n.pluginReviewPermissionsHeading,
        children: [
          PermissionList(
            review: review,
            confirmations: _confirmations,
            readOnly: state.held,
          ),
        ],
      ),
      PluginSection(
        heading: l10n.pluginReviewAdvisoriesHeading,
        headingFocus: _advisories,
        children: [
          AdvisorySection(
            check: review.advisoryCheck,
            confirmations: _confirmations,
            readOnly: state.held,
            checking: checking,
            checkFocus: _check,
            onCheckAgain: canCheck
                ? () => context.read<PluginReviewBloc>().add(
                    const PluginReviewCheckRequested(),
                  )
                : null,
            openLink: widget.openLink,
          ),
        ],
      ),
      if (AnalysisSection.isNeeded(review))
        PluginSection(
          heading: l10n.pluginReviewCodeHeading,
          children: [
            AnalysisSection(
              review: review,
              confirmations: _confirmations,
              readOnly: state.held,
            ),
          ],
        ),
      if (review.warnings.isNotEmpty)
        PluginSection(
          heading: l10n.pluginReviewNotesHeading,
          children: [
            for (final warning in review.warnings)
              Text(
                warning.code == 'IN_PROCESS_REQUESTED'
                    ? l10n.pluginReviewNoteInProcess
                    : pluginManifestIssueLine(l10n, warning),
              ),
          ],
        ),
      if (state.activity == PluginReviewActivity.installed)
        LeaveWhenCurrent(
          onLeave: (context) => widget.onInstalled(context, review.slug),
        ),
    ];
  }

  /// What the plugin is: its name, what it says of itself, where it came from
  /// and what it reaches.
  List<Widget> _about(BuildContext context, PluginArtifactReview review) {
    final l10n = PluginsLocalizations.of(context);
    final domains = review.outboundDomains;
    // Each setting it takes a host from, by what its field is called.
    final settings = [
      for (final PluginDomainSetting(:setting, :title)
          in review.outboundDomainSettings)
        if (title == null || title.isEmpty) setting else title,
    ];

    return [
      BgeHeading(
        review.displayName,
        headingLevel: 2,
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const BgeGap.sm(),
      if (review.description.isNotEmpty) Text(review.description),
      Text(l10n.pluginVersion(review.version)),
      Text(pluginCategoryLabel(l10n, review.category)),
      Text(
        l10n.pluginReviewSize(pluginFileSize(l10n, review.compressedBytes)),
      ),
      Text(pluginProvenanceLine(l10n, url: review.url)),
      const BgeGap.sm(),
      PluginChecksum(review.sha256),
      if (review.features.isNotEmpty) ...[
        const BgeGap.sm(),
        BgeHeading(
          l10n.pluginAddsHeading,
          headingLevel: 3,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final feature in review.features)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(feature.displayName),
            subtitle: Text(feature.description),
          ),
      ],
      const BgeGap.sm(),
      if (domains.isNotEmpty)
        Text(l10n.pluginReviewContacts(domains.join(', ')))
      else if (settings.isEmpty)
        Text(l10n.pluginReviewContactsNone),
      for (final name in settings)
        Text(
          domains.isEmpty
              ? l10n.pluginReviewContactsSetting(name)
              : l10n.pluginReviewContactsAlsoSetting(name),
        ),
      Text(l10n.pluginReviewKeptUntil(review.expiresAt.toLocal())),
    ];
  }

  String _blockerCopy(
    PluginsLocalizations l10n,
    PluginArtifactReview review,
    PluginInstallBlocker blocker,
  ) => switch (blocker) {
    PluginAlreadyInstalled() => l10n.pluginReviewBlockedInstalled(
      [review.displayName, ?review.installedVersion].join(' '),
    ),
    PluginDataGatewayNameTaken(:final name) => l10n.pluginRefusedGatewayNamed(
      name,
    ),
    PluginPermissionUnknown(:final slug) => l10n.pluginReviewBlockedPermission(
      slug,
    ),
  };

  /// Install, or why there is none, under what the last press came to.
  Widget _footer(BuildContext context, PluginReviewState state) {
    if (state is! PluginReviewReady) return const SizedBox.shrink();
    final l10n = PluginsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final review = state.review;
    final blocker = PluginInstallBlocker.of(review).firstOrNull;
    final installing =
        state.activity == PluginReviewActivity.installing ||
        state.activity == PluginReviewActivity.installed;

    return Padding(
      padding: EdgeInsets.only(top: tokens.spaceSm, bottom: tokens.spaceLg),
      child: BgeFormActions(
        failure: _failure(l10n, state.outcome),
        action: blocker != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The section above says it too. This one announces it.
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: Text(_blockerCopy(l10n, review, blocker)),
                  ),
                  const BgeGap.sm(),
                  _readAgainButton(context, state),
                ],
              )
            : BgeOnlineOnly(
                enabled: !state.held,
                child: BgeSubmitButton(
                  key: PluginReviewScreen.installKey,
                  label: l10n.pluginReviewInstall,
                  progressLabel: l10n.pluginReviewInstalling,
                  submitting: installing,
                  onPressed:
                      state.held || BgeConnectivityScope.offlineOf(context)
                      ? null
                      : _install,
                ),
              ),
      ),
    );
  }

  /// Asks whether what stops the install still does. It keeps focus through
  /// its own read.
  Widget _readAgainButton(BuildContext context, PluginReviewReady state) {
    final l10n = PluginsLocalizations.of(context);
    final reading = state.activity == PluginReviewActivity.reading;
    final waits = state.held && !reading;
    final label = reading
        ? l10n.pluginReviewReadingAgain
        : l10n.pluginReviewReadAgain;

    return BgeOnlineOnly(
      enabled: !waits,
      child: BgeInertButton(
        inert: reading,
        label: label,
        onPressed: waits || BgeConnectivityScope.offlineOf(context)
            ? null
            : () => context.read<PluginReviewBloc>().add(
                const PluginReviewLoadRequested(),
              ),
        builder: (context, focusNode, onPressed) => OutlinedButton.icon(
          key: PluginReviewScreen.readAgainKey,
          focusNode: focusNode,
          onPressed: onPressed,
          style: reading
              ? BgeInertButton.heldStyle(context, muted: false)
              : null,
          icon: reading ? const BgeSpinner() : const Icon(Icons.refresh),
          label: Text(label),
        ),
      ),
    );
  }

  BgeFormFailure? _failure(
    PluginsLocalizations l10n,
    PluginReviewOutcome? outcome,
  ) {
    if (outcome == null) return null;
    final failed = l10n.pluginReviewFailedTitle;
    final (title, message) = switch (outcome) {
      PluginReviewUnanswered() => (null, l10n.pluginReviewUnanswered),
      PluginReviewChanged() => (null, l10n.pluginRefusedChanged),
      PluginReviewReadFailed() => (null, l10n.pluginReviewReadFailed),
      PluginReviewRefused(:final refusal) => (
        failed,
        pluginRefusalCopy(l10n, refusal),
      ),
      PluginReviewForbidden() => (failed, l10n.pluginRefusedAuthority),
      PluginReviewInstallFailed() => (failed, l10n.pluginReviewFailedBody),
      PluginReviewCheckFailed() => (null, l10n.pluginReviewCheckFailed),
      PluginReviewCheckRefused(:final refusal) => (
        null,
        pluginRefusalCopy(l10n, refusal),
      ),
    };
    return BgeFormFailure(
      key: PluginReviewScreen.outcomeKey,
      title: title,
      message: message,
    );
  }
}
