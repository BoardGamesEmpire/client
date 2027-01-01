import 'package:flutter/material.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/record/server_log_details.dart';
import 'package:server_logs/src/record/server_log_text.dart';
import 'package:server_logs/src/widgets/server_log_level_label.dart';
import 'package:server_logs/src/widgets/server_log_line.dart';
import 'package:server_logs/src/widgets/server_log_record_details.dart';
import 'package:server_logs/src/wire/server_log_frame.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The most lines of a message a closed row shows.
const int _closedLines = 3;

/// The most lines of a request's path it shows.
const int _closedPathLines = 2;

/// One log record in the list (#1527): closed, enough to find it by, and open,
/// everything in it.
///
/// The closed row is one button. Open, the button is the line at its top, and
/// the message goes under it with the details: text in a button can't be
/// selected on a phone, as the button takes the long press.
class ServerLogRow extends StatefulWidget {
  const ServerLogRow({
    required this.record,
    required this.open,
    required this.onToggle,
    this.focusNode,
    this.onScreenReader,
    super.key,
  });

  final ServerLogRecord record;
  final bool open;

  /// Opens the row, or closes it.
  final VoidCallback onToggle;

  /// The button's focus node, or null for one of its own.
  final FocusNode? focusNode;

  /// Told true as a screen reader comes to the button or to anything in the
  /// open record, and false as it leaves them.
  final ValueChanged<bool>? onScreenReader;

  @override
  State<ServerLogRow> createState() => _ServerLogRowState();
}

class _ServerLogRowState extends State<ServerLogRow> {
  /// The part of the record a screen reader is on.
  Object? _screenReaderOn;

  void _onScreenReader(Object part, {required bool on}) {
    // Stepping from one part to the next, it can say that it came to the
    // second before it says that it left the first.
    if (!on && part != _screenReaderOn) return;
    _screenReaderOn = on ? part : null;
    widget.onScreenReader?.call(on);
  }

  @override
  Widget build(BuildContext context) {
    final ServerLogRow(:record, :open, :onToggle, :focusNode) = widget;
    final l10n = ServerLogsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final ServerLogDetails(:asked, :answered) = record.details;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgeRowFocusRing(
          focusNode: focusNode,
          builder: (context, row) => ServerLogRecordPart(
            onScreenReader: _onScreenReader,
            child: Semantics(
              button: true,
              expanded: open,
              child: InkWell(
                focusNode: row.focusNode,
                onFocusChange: row.onFocusChange,
                focusColor: row.focusColor,
                borderRadius: BgeOutlinedRow.borderRadiusOf(context),
                onTap: row.onTap(onToggle),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: tokens.minTapTarget),
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceSm),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: tokens.spaceMd,
                                runSpacing: tokens.spaceXs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  ServerLogLevelLabel(record.level),
                                  Text(
                                    serverLogRoleName(l10n, record.processRole),
                                    style: quiet,
                                  ),
                                  if (record.details.context
                                      case final context?)
                                    Text(context, style: quiet),
                                  Text(
                                    serverLogClock(record.time),
                                    style: quiet?.copyWith(
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              open ? Icons.expand_less : Icons.expand_more,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        if (!open) ...[
                          const BgeGap.xs(),
                          Text(
                            // Trimmed, as a database error starts with a
                            // blank line.
                            switch (record.message?.trim()) {
                              null || '' => l10n.serverLogsRecordNoMessage,
                              final message => message,
                            },
                            maxLines: _closedLines,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          // Most of a server's records are of a request, and
                          // many have the same message.
                          if (asked != null) ...[
                            const BgeGap.xs(),
                            Wrap(
                              spacing: tokens.spaceMd,
                              children: [
                                Text(
                                  asked,
                                  maxLines: _closedPathLines,
                                  overflow: TextOverflow.ellipsis,
                                  style: quiet,
                                ),
                                // On its own, so that a long path doesn't cut
                                // it.
                                if (answered != null)
                                  Text(answered, style: quiet),
                              ],
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (open)
          ServerLogRecordDetails(
            record: record,
            onScreenReader: _onScreenReader,
          ),
        const ServerLogSeparator(),
      ],
    );
  }
}
