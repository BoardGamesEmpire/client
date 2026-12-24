import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/review/plugin_confirmations.dart';
import 'package:plugins/src/review/widgets/retype_field.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the server found in a plugin's code (#236): each forbidden import with
/// the files it is in and its field, then the rest, folded, since nothing
/// there needs confirming.
class AnalysisSection extends StatefulWidget {
  const AnalysisSection({
    required this.review,
    required this.confirmations,
    required this.readOnly,
    super.key,
  });

  static const Key othersKey = Key('plugin_review.other_findings');

  final PluginArtifactReview review;
  final PluginConfirmations confirmations;
  final bool readOnly;

  /// Whether [review] has anything for this to show.
  static bool isNeeded(PluginArtifactReview review) =>
      review.findings.isNotEmpty ||
      review.forbiddenImportsToAccept.isNotEmpty ||
      review.findingsTruncated;

  @override
  State<AnalysisSection> createState() => _AnalysisSectionState();
}

class _AnalysisSectionState extends State<AnalysisSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);
    final review = widget.review;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final forbidden = <String, Set<String>>{
      for (final specifier in review.forbiddenImportsToAccept) specifier: {},
    };
    final others = <PluginAnalysisFinding>[];
    for (final finding in review.findings) {
      final files = finding.forbidden ? forbidden[finding.specifier] : null;
      files == null ? others.add(finding) : files.add(finding.file);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (forbidden.isNotEmpty) Text(l10n.pluginReviewCodeForbidden),
        for (final MapEntry(key: specifier, value: files)
            in forbidden.entries) ...[
          const BgeGap.md(),
          BgeHeading(
            specifier,
            headingLevel: 3,
            style: theme.textTheme.titleSmall,
          ),
          for (final file in files)
            Text(l10n.pluginReviewCodeIn(file), style: quiet),
          RetypeField(
            key: ValueKey(specifier),
            confirmations: widget.confirmations,
            kind: PluginRetypeKind.import,
            expected: specifier,
            readOnly: widget.readOnly,
          ),
        ],
        if (others.isNotEmpty) ...[
          if (forbidden.isNotEmpty) const BgeGap.md(),
          BgeInertButton(
            inert: false,
            expanded: _open,
            label: _othersLabel(l10n, others.length),
            onPressed: () => setState(() => _open = !_open),
            builder: (context, focusNode, onPressed) => TextButton.icon(
              key: AnalysisSection.othersKey,
              focusNode: focusNode,
              onPressed: onPressed,
              icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
              label: Text(_othersLabel(l10n, others.length)),
            ),
          ),
          if (_open)
            for (final finding in others)
              Padding(
                padding: EdgeInsets.only(top: BgeTokens.of(context).spaceSm),
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        finding.specifier ?? l10n.pluginReviewCodeUnreadable,
                      ),
                      Text(l10n.pluginReviewCodeIn(finding.file), style: quiet),
                    ],
                  ),
                ),
              ),
        ],
        if (review.findingsTruncated) ...[
          const BgeGap.sm(),
          Text(l10n.pluginReviewCodeTruncated),
        ],
      ],
    );
  }

  String _othersLabel(PluginsLocalizations l10n, int count) => _open
      ? l10n.pluginReviewCodeHideOthers(count)
      : l10n.pluginReviewCodeShowOthers(count);
}
