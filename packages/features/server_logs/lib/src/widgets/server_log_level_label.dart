import 'package:flutter/material.dart';
import 'package:server_logs/l10n/server_logs_localizations.dart';
import 'package:server_logs/src/wire/server_log_level.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the page calls [level].
String serverLogLevelName(
  ServerLogsLocalizations l10n,
  ServerLogLevel level,
) => switch (level) {
  ServerLogLevel.fatal => l10n.serverLogsLevelFatal,
  ServerLogLevel.error => l10n.serverLogsLevelError,
  ServerLogLevel.warn => l10n.serverLogsLevelWarn,
  ServerLogLevel.info => l10n.serverLogsLevelInfo,
  ServerLogLevel.debug => l10n.serverLogsLevelDebug,
  ServerLogLevel.trace => l10n.serverLogsLevelTrace,
};

/// What the page calls the process role the server calls [role]. One this app
/// doesn't know keeps the server's name.
String serverLogRoleName(ServerLogsLocalizations l10n, String role) =>
    switch (role) {
      'api' => l10n.serverLogsRoleApi,
      'worker' => l10n.serverLogsRoleWorker,
      'gateway-worker' => l10n.serverLogsRoleGatewayWorker,
      'coordinator' => l10n.serverLogsRoleCoordinator,
      _ => role,
    };

/// A record's level: an icon and a word, which are all of a record that has a
/// colour (#1527). The icon tells the levels apart without it, and the word
/// is what a screen reader reads.
class ServerLogLevelLabel extends StatelessWidget {
  const ServerLogLevelLabel(this.level, {super.key});

  final ServerLogLevel level;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = BgeTokens.of(context);
    final fatal = level == ServerLogLevel.fatal;
    final (icon, color) = switch (level) {
      ServerLogLevel.fatal => (Icons.dangerous, scheme.onError),
      ServerLogLevel.error => (Icons.error_outline, scheme.error),
      ServerLogLevel.warn => (Icons.warning_amber, scheme.tertiary),
      ServerLogLevel.info => (Icons.info_outline, scheme.onSurface),
      ServerLogLevel.debug => (
        Icons.bug_report_outlined,
        scheme.onSurfaceVariant,
      ),
      ServerLogLevel.trace => (Icons.timeline, scheme.onSurfaceVariant),
    };
    final style = theme.textTheme.labelLarge?.copyWith(color: color);

    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: style?.fontSize, color: color, applyTextScaling: true),
        const BgeGap.xs(axis: Axis.horizontal),
        Flexible(
          child: Text(
            serverLogLevelName(ServerLogsLocalizations.of(context), level),
            style: style,
          ),
        ),
      ],
    );
    if (!fatal) return label;

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.error,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusSm),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: tokens.spaceXs),
        child: label,
      ),
    );
  }
}
