import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/import/game_import_group.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// How the imports of [group] stand, in one summary, with Try again and Check
/// again for all of them (#1047). A host pins it under the list of the games,
/// as the outcome of an action on a long list is pinned (STYLE_GUIDE §4).
///
/// **The summary** says how many games are done while any import runs, in the
/// neutral tone, and once all have ended how many were imported and how many
/// weren't. It is the one live region for them all, so a screen reader hears
/// one line a change, not one a game: the host's progress for each game is
/// quiet (see `GameImportGroupSections`).
///
/// So it is the one place an outcome is sure to be heard and seen, and it
/// never calls a mixed end clean. It takes the success tone only when every
/// game was imported with everything else in its import. Where a game was
/// imported but another game of its import wasn't, an expansion chosen with
/// it or a base game the server added, which failed, was cancelled, or was
/// still running as the polls ran out, it is in the warning tone and says so
/// in a second sentence, as it is where any game was left out.
///
/// A game counts as imported once its import is done with the server holding
/// it, which is when its section comes to offer Open.
///
/// **The buttons** show once every import has ended. Try again, where two or
/// more games may be tried again, or where they can only be sent again all
/// together: a new import is a write, so it is disabled offline and says why.
/// One game alone is tried again from its own section. Check again, where any
/// import was still running as its polls ran out: it only reads, offline too.
///
/// A press takes its button away, so it first gives focus to the summary,
/// through [summaryFocus]. The buttons also go as a game is tried again from
/// its own section: focus on one of them then goes to the summary too
/// (STYLE_GUIDE §5), or it would fall on another game's Try again.
class GameImportGroupFooter extends StatefulWidget {
  const GameImportGroupFooter({
    required this.group,
    required this.summaryFocus,
    super.key,
  });

  /// The imports summed up. The host owns and closes it.
  final GameImportGroup group;

  /// The summary's focus node, the host's: it also gives the summary focus as
  /// the control that started the imports goes. Best skipping traversal, the
  /// summary being no Tab stop.
  final FocusNode summaryFocus;

  /// How far the summary's focus ring reaches in from its box, which the
  /// buttons are inset by too. A host that pads its footer by this much less
  /// has the summary's banner start where the words above it do.
  static double reachOf(BgeTokens tokens) =>
      tokens.focusRingGap + tokens.focusOutlineWidth;

  static const Key summaryKey = Key('import_group.summary');
  static const Key tryAgainKey = Key('import_group.try_again');
  static const Key checkAgainKey = Key('import_group.check_again');

  @override
  State<GameImportGroupFooter> createState() => _GameImportGroupFooterState();
}

class _GameImportGroupFooterState extends State<GameImportGroupFooter> {
  /// Says whether a button has focus. Takes none itself.
  final FocusNode _buttons = FocusNode(
    debugLabel: 'import group buttons',
    canRequestFocus: false,
    skipTraversal: true,
  );

  GameImportGroup get _group => widget.group;

  @override
  void dispose() {
    _buttons.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<GameImportGroup, GameImportGroupState>(
        bloc: _group,
        // Told before the frame that takes the buttons down, while focus is
        // still theirs.
        listener: (context, state) {
          if (state.done < state.total && _buttons.hasFocus) {
            widget.summaryFocus.requestFocus();
          }
        },
        builder: (context, state) {
          final l10n = GameCatalogLocalizations.of(context);
          final tokens = BgeTokens.of(context);
          final reach = GameImportGroupFooter.reachOf(tokens);
          final ended = state.done == state.total;
          final tries = ended && (state.retryable >= 2 || state.resendsAll);
          final checks = ended && state.stillRunning >= 1;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _summary(context, l10n, tokens, reach, state),
              if (tries || checks)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    reach,
                    tokens.spaceXs,
                    reach,
                    0,
                  ),
                  child: Focus(
                    focusNode: _buttons,
                    includeSemantics: false,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: tokens.spaceSm,
                      runSpacing: tokens.spaceXs,
                      children: [
                        if (checks)
                          TextButton(
                            key: GameImportGroupFooter.checkAgainKey,
                            onPressed: () => _press(_group.checkAgainAll),
                            child: Text(l10n.catalogImportCheckAgain),
                          ),
                        if (tries) _tryAgain(context, l10n, state.retryable),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );

  /// Gives focus to the summary, as the pressed button is about to go, and
  /// does what was pressed.
  void _press(VoidCallback pressed) {
    widget.summaryFocus.requestFocus();
    pressed();
  }

  Widget _tryAgain(
    BuildContext context,
    GameCatalogLocalizations l10n,
    int count,
  ) {
    final offline = BgeConnectivityScope.offlineOf(context);
    return BgeOnlineOnly(
      child: FilledButton(
        key: GameImportGroupFooter.tryAgainKey,
        onPressed: offline ? null : () => _press(_group.tryAgainAll),
        child: Text(
          l10n.catalogImportTryAllAgain(count),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  /// The summary: a banner whose tone is said by its icon and its words as
  /// well as its colour. One focus node and one merged node, a live region,
  /// through every change. Ringed while it has focus from a keyboard, with
  /// the banner [reach] inside the ring.
  Widget _summary(
    BuildContext context,
    GameCatalogLocalizations l10n,
    BgeTokens tokens,
    double reach,
    GameImportGroupState state,
  ) {
    final GameImportGroupState(:total, :done, :imported, :incomplete) = state;
    final BgeInlineBanner content;
    if (done < total) {
      content = BgeInlineBanner(
        message: l10n.catalogPicksSummary(done, total),
      );
    } else {
      final ended = l10n.catalogPicksSummaryEnded(imported, total - imported);
      content = BgeInlineBanner(
        // Success only for a clean end: every game imported, with everything
        // else in its import. Otherwise the tone asks for a look, and
        // doesn't say failure: a game left out, or another game of an
        // import, may have failed or may still be running on the server.
        tone: imported == total && incomplete == 0
            ? BgeBannerTone.success
            : BgeBannerTone.warning,
        message: incomplete == 0
            ? ended
            : l10n.catalogPicksSummaryEndedIncomplete(ended, incomplete),
      );
    }
    return BgeFocusRing(
      // The banner's corners, out by the ring's reach.
      borderRadius: BorderRadius.circular(tokens.radiusMd + reach),
      builder: (context, onFocusChange) => MergeSemantics(
        child: Focus(
          focusNode: widget.summaryFocus,
          onFocusChange: onFocusChange,
          child: KeyedSubtree(
            key: GameImportGroupFooter.summaryKey,
            child: Padding(padding: EdgeInsets.all(reach), child: content),
          ),
        ),
      ),
    );
  }
}
