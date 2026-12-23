import 'package:flutter/material.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One block of a plugin's page or of its review, with room after it.
class PluginSection extends StatelessWidget {
  const PluginSection({
    required this.children,
    this.heading,
    this.headingFocus,
    super.key,
  });

  final String? heading;

  /// Takes focus on the heading, for a control of the section that leaves with
  /// focus on it.
  final FocusNode? headingFocus;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final heading = this.heading;

    return Padding(
      padding: EdgeInsets.only(bottom: BgeTokens.of(context).spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (heading != null) ...[
            if (headingFocus == null)
              BgeHeading(heading, headingLevel: 2)
            else
              Focus(
                focusNode: headingFocus,
                child: BgeHeading(heading, headingLevel: 2),
              ),
            const BgeGap.sm(),
          ],
          ...children,
        ],
      ),
    );
  }
}

/// A plugin artifact's checksum under its label, to select and copy.
class PluginChecksum extends StatelessWidget {
  const PluginChecksum(this.sha256, {super.key});

  final String sha256;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The checksum's own node is named by the label.
        ExcludeSemantics(
          child: Text(
            l10n.pluginChecksum,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        // Selectable also on touch, where there is no app-wide selection, and
        // at least a tap target tall.
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: BgeTokens.of(context).minTapTarget,
          ),
          child: Semantics(
            label: l10n.pluginChecksum,
            child: SelectableText(sha256),
          ),
        ),
      ],
    );
  }
}
