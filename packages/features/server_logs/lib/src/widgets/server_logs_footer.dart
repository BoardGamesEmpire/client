import 'package:flutter/material.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/bloc/server_logs_state.dart';
import 'package:server_logs/src/screens/server_logs_screen.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the logs page keeps in reach however far its list is scrolled
/// (#1527): how the connection stands, the pause, and the records that wait.
class ServerLogsFooter extends StatelessWidget {
  const ServerLogsFooter({
    required this.state,
    required this.showsStopped,
    required this.onRetry,
    required this.onPause,
    required this.onShowWaiting,
    super.key,
  });

  final ServerLogsState state;

  /// Whether to say here that the server stopped sending records. Without a
  /// list to keep, that is said in the list's place.
  final bool showsStopped;

  final VoidCallback onRetry;
  final VoidCallback onPause;
  final VoidCallback onShowWaiting;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    final interrupted = state.connection == ServerLogsConnection.interrupted;
    final stopped =
        showsStopped &&
        (state.standing == ServerLogsStanding.failed || state.retrying);
    final summary = state.summary;
    final pause = state.paused ? l10n.serverLogsResume : l10n.serverLogsPause;
    // It never leaves, so that it can't take focus with it: with nothing
    // waiting it is inert and says so.
    final nothingWaits = state.waiting == 0 && !state.notesWait;
    final show = switch (state.waiting) {
      0 when nothingWaits => l10n.serverLogsNothingWaiting,
      0 => l10n.serverLogsShowNotes,
      final waiting => l10n.serverLogsShowWaiting(waiting),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (interrupted || stopped) ...[
          BgeRefreshBanner(
            failedMessage: interrupted
                ? l10n.serverLogsNotConnected
                : l10n.serverLogsStopped,
            inProgressLabel: l10n.serverLogsRetrying,
            retryLabel: l10n.serverLogsRetry,
            retryKey: ServerLogsScreen.reconnectKey,
            refreshing: state.retrying,
            onRetry: onRetry,
          ),
          const BgeGap.sm(),
        ],
        LiveErrorRegion(
          message: switch (summary) {
            null => null,
            ServerLogsSummary(waiting: true, :final count) =>
              l10n.serverLogsSummaryWaiting(count),
            ServerLogsSummary(:final count) => l10n.serverLogsSummary(count),
          },
        ),
        // Here while they wait, as the list's own line on it comes below up to
        // a thousand records. Over the buttons, as the footer grows upwards and
        // they stay where they are. Not read out: the number changes all the
        // time.
        if (state.letGo > 0) ...[
          BgeNoteText(l10n.serverLogsLineSkipped(state.letGo), live: false),
          const BgeGap.sm(),
        ],
        Wrap(
          spacing: tokens.spaceSm,
          runSpacing: tokens.spaceSm,
          children: [
            BgeInertButton(
              inert: false,
              label: pause,
              onPressed: onPause,
              builder: (context, focusNode, onPressed) => OutlinedButton.icon(
                key: ServerLogsScreen.pauseKey,
                focusNode: focusNode,
                onPressed: onPressed,
                icon: Icon(state.paused ? Icons.play_arrow : Icons.pause),
                label: Text(pause),
              ),
            ),
            BgeInertButton(
              inert: nothingWaits,
              label: show,
              onPressed: onShowWaiting,
              builder: (context, focusNode, onPressed) => FilledButton.tonal(
                key: ServerLogsScreen.showWaitingKey,
                focusNode: focusNode,
                style: nothingWaits
                    ? BgeInertButton.heldStyle(context, filled: true)
                    : null,
                onPressed: onPressed,
                child: Text(show),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
