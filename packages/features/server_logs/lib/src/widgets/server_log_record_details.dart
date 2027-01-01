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
  const ServerLogRecordDetails({
    required this.record,
    required this.onScreenReader,
    super.key,
  });

  final ServerLogRecord record;

  /// Told as a screen reader comes to each part of it, and leaves.
  final ServerLogPartCallback onScreenReader;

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
            onScreenReader: onScreenReader,
          ),
          const BgeGap.sm(),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BgeCopyAction.lazy(
              textOf: () => serverLogRecordText(record),
              copiedMessage: l10n.serverLogsRecordCopied,
              failedMessage: l10n.serverLogsRecordCopyFailed,
              builder: (context, copy) => ServerLogRecordPart(
                onScreenReader: onScreenReader,
                child: OutlinedButton.icon(
                  onPressed: copy,
                  icon: const Icon(Icons.copy_outlined),
                  label: Text(l10n.serverLogsRecordCopy),
                ),
              ),
            ),
          ),
          if (record.truncated) ...[
            const BgeGap.sm(),
            ServerLogRecordPart(
              onScreenReader: onScreenReader,
              child: BgeNoteText(l10n.serverLogsRecordTruncated, live: false),
            ),
          ],
          for (final (label, value, code) in [
            (l10n.serverLogsRecordTime, serverLogTime(record.time), false),
            if (record.instance.isNotEmpty)
              (l10n.serverLogsRecordInstance, record.instance, false),
            if (error?.text case final text?)
              (l10n.serverLogsRecordError, text, false),
            if (request != null) (l10n.serverLogsRecordRequest, request, false),
            if (traceId != null) (l10n.serverLogsRecordTrace, traceId, false),
            if (error?.stack case final stack?)
              (l10n.serverLogsRecordStack, stack, true),
            if (rest.isNotEmpty)
              (l10n.serverLogsRecordMore, serverLogJson(rest), true),
          ])
            _LabelledValue(
              label,
              value,
              code: code,
              onScreenReader: onScreenReader,
            ),
        ],
      ),
    );
  }
}

/// Told that a screen reader came to [part] of a record, or that it isn't on
/// it. Each part is the same object for as long as it is on the page.
typedef ServerLogPartCallback = void Function(Object part, {required bool on});

/// One thing in a record that a screen reader stops at: [child], as one
/// semantics node that tells [onScreenReader] as it comes and goes.
///
/// It says so too when it is taken off the page, as closing the record does,
/// since no screen reader says that it left what is no longer there.
class ServerLogRecordPart extends StatefulWidget {
  const ServerLogRecordPart({
    required this.onScreenReader,
    required this.child,
    super.key,
  });

  final ServerLogPartCallback onScreenReader;
  final Widget child;

  @override
  State<ServerLogRecordPart> createState() => _ServerLogRecordPartState();
}

class _ServerLogRecordPartState extends State<ServerLogRecordPart> {
  @override
  void dispose() {
    widget.onScreenReader(this, on: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      onDidGainAccessibilityFocus: () => widget.onScreenReader(this, on: true),
      onDidLoseAccessibilityFocus: () => widget.onScreenReader(this, on: false),
      child: widget.child,
    ),
  );
}

/// A part of a record under its label. The value's own node is named by the
/// label, so the two are read together.
class _LabelledValue extends StatelessWidget {
  const _LabelledValue(
    this.label,
    this.value, {
    required this.code,
    required this.onScreenReader,
  });

  final String label;
  final String value;

  /// Whether [value]'s spaces and line breaks say something, as a stack's do.
  final bool code;

  final ServerLogPartCallback onScreenReader;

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
          _CopyableText(
            value,
            label: label,
            style: style,
            onScreenReader: onScreenReader,
          ),
        ],
      ),
    );
  }
}

/// Text that can be selected on every platform: in the app's own selection
/// region where there is one, so that one drag can take in several parts, and
/// by a long press where there isn't.
class _CopyableText extends StatelessWidget {
  const _CopyableText(
    this.text, {
    required this.onScreenReader,
    this.label,
    this.style,
  });

  final String text;

  /// What a screen reader calls it, or null for the text alone.
  final String? label;

  final TextStyle? style;
  final ServerLogPartCallback onScreenReader;

  @override
  Widget build(BuildContext context) {
    final inRegion = BgeSelection.isEnabledOn(Theme.of(context).platform);
    final node = ServerLogRecordPart(
      onScreenReader: onScreenReader,
      child: Semantics(
        label: label,
        child: inRegion
            ? Text(text, style: style)
            : SelectableText(text, style: style),
      ),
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
