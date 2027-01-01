import 'package:flutter/material.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/feed/server_log_entry.dart';
import 'package:server_logs/src/widgets/server_log_level_label.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A line in the list that says some records are missing, and why (#1527).
///
/// For every [ServerLogEntry] but a record, which has a row of its own.
class ServerLogLine extends StatelessWidget {
  const ServerLogLine({required this.entry, this.onScreenReader, super.key});

  final ServerLogEntry entry;

  /// Told true as a screen reader comes to the line, and false as it leaves.
  final ValueChanged<bool>? onScreenReader;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final onScreenReader = this.onScreenReader;
    final (icon, text) = switch (entry) {
      ServerLogRecordEntry() => throw ArgumentError.value(
        entry,
        'entry',
        'A record has a row of its own.',
      ),
      ServerLogDroppedEntry(:final level, :final processRole, :final count) => (
        Icons.more_horiz,
        l10n.serverLogsLineDropped(
          count,
          serverLogRoleName(l10n, processRole),
          serverLogLevelName(l10n, level),
        ),
      ),
      ServerLogGapEntry(:final level?) => (
        Icons.more_horiz,
        l10n.serverLogsLineLevelOff(serverLogLevelName(l10n, level)),
      ),
      ServerLogGapEntry() => (Icons.link_off, l10n.serverLogsLineGap),
      ServerLogSkippedEntry(:final count) => (
        Icons.more_horiz,
        l10n.serverLogsLineSkipped(count),
      ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.all(BgeTokens.of(context).spaceSm),
          child: Row(
            children: [
              Icon(icon, color: color),
              const BgeGap.sm(axis: Axis.horizontal),
              Expanded(
                child: Semantics(
                  onDidGainAccessibilityFocus: onScreenReader == null
                      ? null
                      : () => onScreenReader(true),
                  onDidLoseAccessibilityFocus: onScreenReader == null
                      ? null
                      : () => onScreenReader(false),
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(color: color),
                  ),
                ),
              ),
            ],
          ),
        ),
        const ServerLogSeparator(),
      ],
    );
  }
}

/// What parts one line of the list from the next.
class ServerLogSeparator extends StatelessWidget {
  const ServerLogSeparator({super.key});

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, color: BgeLineColors.of(context).separator);
}
