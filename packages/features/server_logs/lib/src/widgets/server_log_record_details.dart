import 'package:flutter/material.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/record/server_log_details.dart';
import 'package:server_logs/src/record/server_log_text.dart';
import 'package:server_logs/src/wire/server_log_frame.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Everything in an open record (#1527): its message, its copy button, a
/// labelled part for each thing a reader looks for first, and the rest as
/// JSON. Nothing the server sent is left out.
class ServerLogRecordDetails extends StatelessWidget {
  const ServerLogRecordDetails({required this.record, super.key});

  final ServerLogRecord record;

  @override
  Widget build(BuildContext context) {
    final l10n = ServerLogsLocalizations.of(context);
    final theme = Theme.of(context);
    final tokens = BgeTokens.of(context);
    final ServerLogDetails(:error, :request, :traceId, :rest) = record.details;
    final message = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface,
    );

    return Padding(
      padding: EdgeInsets.only(
        left: tokens.spaceSm,
        right: tokens.spaceSm,
        bottom: tokens.spaceMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CopyableText(
            record.message ?? l10n.serverLogsRecordNoMessage,
            style: message,
          ),
          const BgeGap.sm(),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BgeCopyAction.lazy(
              textOf: () => serverLogRecordText(record),
              copiedMessage: l10n.serverLogsRecordCopied,
              failedMessage: l10n.serverLogsRecordCopyFailed,
              builder: (context, copy) => OutlinedButton.icon(
                onPressed: copy,
                icon: const Icon(Icons.copy_outlined),
                label: Text(l10n.serverLogsRecordCopy),
              ),
            ),
          ),
          if (record.truncated) ...[
            const BgeGap.sm(),
            BgeNoteText(l10n.serverLogsRecordTruncated, live: false),
          ],
          _Part(l10n.serverLogsRecordTime, serverLogTime(record.time)),
          if (record.instance.isNotEmpty)
            _Part(l10n.serverLogsRecordInstance, record.instance),
          if (error?.text case final text?)
            _Part(l10n.serverLogsRecordError, text),
          if (request != null) _Part(l10n.serverLogsRecordRequest, request),
          if (traceId != null) _Part(l10n.serverLogsRecordTrace, traceId),
          if (error?.stack case final stack?)
            _Part(l10n.serverLogsRecordStack, stack, code: true),
          if (rest.isNotEmpty)
            _Part(l10n.serverLogsRecordMore, serverLogJson(rest), code: true),
        ],
      ),
    );
  }
}

/// A part of a record under its label. The value's own node is named by the
/// label, so the two are read together.
class _Part extends StatelessWidget {
  const _Part(this.label, this.value, {this.code = false});

  final String label;
  final String value;

  /// Whether [value]'s spaces and line breaks say something, as a stack's do.
  final bool code;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface,
      fontFamily: code ? BgeTypography.monospaceFamily : null,
    );

    return Padding(
      padding: EdgeInsets.only(top: BgeTokens.of(context).spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          _CopyableText(value, label: label, style: style),
        ],
      ),
    );
  }
}

/// Text that can be selected on every platform: in the app's own selection
/// region where there is one, so that one drag can take in several parts, and
/// by a long press where there isn't.
class _CopyableText extends StatelessWidget {
  const _CopyableText(this.text, {this.label, this.style});

  final String text;

  /// What a screen reader calls it, or null for the text alone.
  final String? label;

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final inRegion = BgeSelection.isEnabledOn(Theme.of(context).platform);
    final node = Semantics(
      container: true,
      label: label,
      child: inRegion
          ? Text(text, style: style)
          : SelectableText(text, style: style),
    );
    if (inRegion) return node;

    // At least a tap target tall, for one line that is long-pressed.
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: BgeTokens.of(context).minTapTarget,
      ),
      child: node,
    );
  }
}
