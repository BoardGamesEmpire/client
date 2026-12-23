import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Says that a switched-on plugin isn't running, and why (#1267): a warning
/// icon beside words, never color alone.
///
/// The words under the title are the server's, which name what is wrong and
/// what fixes it. With [namesProcesses], each process that isn't running the
/// plugin has its own title and reason; without, one title stands over each
/// reason given, said once.
class PluginNotRunningNote extends StatelessWidget {
  const PluginNotRunningNote({
    required this.notRunning,
    this.namesProcesses = false,
    super.key,
  });

  /// Why it isn't running, one entry to a process. Not empty.
  final List<PluginNotRunning> notRunning;

  /// Whether each title names its process.
  final bool namesProcesses;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);
    final color = theme.colorScheme.error;
    final style = theme.textTheme.titleSmall;
    // Scales with the title it stands beside.
    final iconSize = MediaQuery.textScalerOf(context)
        .scale(style?.fontSize ?? 0);
    final oneLine = iconSize * (style?.height ?? 1);

    final lines = [
      if (namesProcesses)
        for (final entry in notRunning)
          (title: _title(l10n, entry.processRole), reason: entry.message)
      else
        for (final (index, reason) in {
          for (final entry in notRunning) entry.message,
        }.indexed)
          (title: index == 0 ? l10n.pluginNotRunning : null, reason: reason),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // In a slot as tall as the title's line, so it starts the words.
        ExcludeSemantics(
          child: SizedBox(
            height: oneLine,
            child: Icon(
              Icons.warning_amber_outlined,
              size: iconSize,
              color: color,
            ),
          ),
        ),
        const BgeGap.xs(axis: Axis.horizontal),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (:title, :reason) in lines) ...[
                if (title != null)
                  Text(title, style: style?.copyWith(color: color)),
                Text(reason),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// A process this client doesn't know is named by none.
  static String _title(PluginsLocalizations l10n, PluginProcessRole role) =>
      switch (role) {
        PluginProcessRole.api => l10n.pluginNotRunningApi,
        PluginProcessRole.coordinator => l10n.pluginNotRunningCoordinator,
        PluginProcessRole.unknown => l10n.pluginNotRunning,
      };
}
