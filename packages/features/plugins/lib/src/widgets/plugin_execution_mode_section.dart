import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/widgets/plugin_page_parts.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// How a plugin runs, and a server admin's choice of it (#1267).
///
/// A separate process is not a security boundary, and nothing here calls it
/// one.
///
/// The choice is offered with [onChosen]. It is a direct write, so it is
/// disabled while offline (#49) and while [enabled] is false, and held while
/// its own write is [changing]. The menu shows the choice the server last
/// answered, never the one asked for.
class PluginExecutionModeSection extends StatelessWidget {
  const PluginExecutionModeSection({
    required this.plugin,
    required this.focusNode,
    this.onChosen,
    this.enabled = true,
    this.changing = false,
    this.buttonKey,
    this.itemKey,
    super.key,
  });

  final InstalledPlugin plugin;

  /// The menu button's node.
  final FocusNode focusNode;

  /// Called with the choice picked, null to leave it to the server. Null
  /// offers no choice.
  final ValueChanged<PluginExecutionMode?>? onChosen;

  /// Whether the choice can be made now, the connection apart.
  final bool enabled;

  /// Whether a choice is on its way.
  final bool changing;

  final Key? buttonKey;

  final Key Function(PluginExecutionMode? mode)? itemKey;

  /// The server's choice, then each mode there is to choose.
  static const List<PluginExecutionMode?> _choices = [
    null,
    PluginExecutionMode.separateProcess,
    PluginExecutionMode.inProcess,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final offline = BgeConnectivityScope.offlineOf(context);
    final usable = enabled && !offline;
    final onChosen = this.onChosen;
    final effective = plugin.effectiveMode;
    final requested = plugin.requestedMode;

    return PluginSection(
      heading: l10n.pluginRunsHeading,
      children: [
        Text(switch (effective) {
          PluginExecutionMode.separateProcess => l10n.pluginRunsSeparate,
          PluginExecutionMode.inProcess => l10n.pluginRunsInServer,
          PluginExecutionMode.unknown => l10n.pluginRunsUnknown,
        }),
        // Only where both are known can they be told to differ.
        if (requested != null &&
            requested != PluginExecutionMode.unknown &&
            effective != PluginExecutionMode.unknown &&
            requested != effective)
          Text(l10n.pluginRunsAuthorAsked),
        if (plugin.overrideMode != null) Text(l10n.pluginRunsAdminChose),
        if (onChosen != null) ...[
          const BgeGap.sm(),
          BgeOnlineOnly(
            enabled: enabled,
            child: BgeChoiceMenu<PluginExecutionMode?>(
              choices: _choices,
              chosen: plugin.overrideMode,
              labelOf: (mode) => _label(l10n, mode),
              buttonLabel: (chosen) => changing
                  ? l10n.pluginModeChanging
                  : l10n.pluginModeButton(chosen),
              onChosen: onChosen,
              enabled: usable,
              inert: changing,
              focusNode: focusNode,
              buttonKey: buttonKey,
              itemKey: itemKey,
            ),
          ),
        ],
      ],
    );
  }

  static String _label(
    PluginsLocalizations l10n,
    PluginExecutionMode? mode,
  ) => switch (mode) {
    null => l10n.pluginModeServerChoice,
    PluginExecutionMode.separateProcess => l10n.pluginModeSeparate,
    PluginExecutionMode.inProcess => l10n.pluginModeInServer,
    PluginExecutionMode.unknown => l10n.pluginModeUnknown,
  };
}
