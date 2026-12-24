import 'dart:async';

import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/review/plugin_confirmations.dart';
import 'package:plugins/src/review/widgets/retype_field.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// What the advisory check found in the packages a plugin uses (#236), with
/// what each needs: a package to retype, or a check that could not run to run
/// again or go on without.
class AdvisorySection extends StatelessWidget {
  const AdvisorySection({
    required this.check,
    required this.confirmations,
    required this.readOnly,
    required this.checking,
    required this.checkFocus,
    required this.onCheckAgain,
    required this.openLink,
    super.key,
  });

  static const Key checkAgainKey = Key('plugin_review.check_again');
  static const Key skipKey = Key('plugin_review.skip_check');

  final PluginAdvisoryCheck check;
  final PluginConfirmations confirmations;
  final bool readOnly;

  /// Whether the check is running again.
  final bool checking;

  /// On Check again, kept by the page so that it can tell when the button
  /// goes.
  final FocusNode checkFocus;

  /// Null while it can't run.
  final VoidCallback? onCheckAgain;

  final Future<void> Function(Uri uri) openLink;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final byPackage = <String, List<PluginAdvisoryFinding>>{
      // One to retype with no finding beside it still has its field.
      for (final package in check.packagesToReenter) package: [],
    };
    for (final finding in check.findings ?? const <PluginAdvisoryFinding>[]) {
      byPackage.putIfAbsent(finding.packageName, () => []).add(finding);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Said again when a new check comes to something else.
        Semantics(
          container: true,
          liveRegion: true,
          child: Text(check.message),
        ),
        for (final MapEntry(key: package, value: findings)
            in byPackage.entries) ...[
          const BgeGap.md(),
          BgeHeading(
            package,
            headingLevel: 3,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final finding in findings)
            _Finding(finding: finding, openLink: openLink),
          RetypeField(
            key: ValueKey(package),
            confirmations: confirmations,
            kind: PluginRetypeKind.package,
            expected: package,
            readOnly: readOnly,
          ),
        ],
        if (check.outcome == PluginAdvisoryOutcome.failed) ...[
          const BgeGap.sm(),
          BgeOnlineOnly(
            enabled: onCheckAgain != null,
            child: BgeInertButton(
              inert: checking,
              label: _label(l10n),
              focusNode: checkFocus,
              onPressed: onCheckAgain,
              builder: (context, focusNode, onPressed) => OutlinedButton.icon(
                key: checkAgainKey,
                focusNode: focusNode,
                onPressed: onPressed,
                style: checking
                    ? BgeInertButton.heldStyle(context, muted: false)
                    : null,
                icon: checking ? const BgeSpinner() : const Icon(Icons.refresh),
                label: Text(_label(l10n)),
              ),
            ),
          ),
        ],
        if (check.skipConfirmationRequired &&
            confirmations.form.contains(PluginConfirmations.skipControl)) ...[
          const BgeGap.sm(),
          _SkipCheck(readOnly: readOnly),
        ],
      ],
    );
  }

  String _label(PluginsLocalizations l10n) =>
      checking ? l10n.pluginReviewChecking : l10n.pluginReviewCheckAgain;
}

/// One known problem: its title, which opens the advisory, how severe it is
/// and the version it is in.
class _Finding extends StatelessWidget {
  const _Finding({required this.finding, required this.openLink});

  final PluginAdvisoryFinding finding;
  final Future<void> Function(Uri uri) openLink;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final uri = Uri.tryParse(finding.advisoryUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (uri != null && uri.isScheme('https') && uri.host.isNotEmpty)
          _AdvisoryLink(
            title: finding.title,
            onOpen: () => unawaited(openLink(uri)),
          )
        else
          Text(finding.title),
        Text(
          l10n.pluginReviewAdvisory(
            pluginSeverityLabel(l10n, finding.severity),
            finding.version,
          ),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// An advisory's title as the link to it, outside the app: a link's look, a
/// target of its own and the keyboard's ring, as the style guide has them.
class _AdvisoryLink extends StatefulWidget {
  const _AdvisoryLink({required this.title, required this.onOpen});

  final String title;
  final VoidCallback onOpen;

  @override
  State<_AdvisoryLink> createState() => _AdvisoryLinkState();
}

class _AdvisoryLinkState extends State<_AdvisoryLink>
    with BgePointerFocus<_AdvisoryLink> {
  @override
  Widget build(BuildContext context) {
    final tokens = BgeTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(tokens.radiusSm);
    final color = MediaQuery.highContrastOf(context)
        ? scheme.onSurface
        : scheme.primary;

    return MergeSemantics(
      child: Semantics(
        link: true,
        child: BgeFocusRing(
          borderRadius: radius,
          suppressed: pointerFocus,
          // The words run to the box's sides.
          outsideSides: true,
          builder: (context, onFocusChange) => Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTapDown: (details) => notePointerPress(details.kind),
              onTap: widget.onOpen,
              onFocusChange: onFocusChange,
              focusColor: pointerFocusColor,
              borderRadius: radius,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: tokens.minTapTarget,
                  minWidth: tokens.minTapTarget,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    widget.title,
                    style: TextStyle(
                      color: color,
                      decoration: TextDecoration.underline,
                      decorationColor: color,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The box that goes on without a check that could not run. A confirmation,
/// not a name to retype.
class _SkipCheck extends StatefulWidget {
  const _SkipCheck({required this.readOnly});

  final bool readOnly;

  @override
  State<_SkipCheck> createState() => _SkipCheckState();
}

class _SkipCheckState extends State<_SkipCheck> {
  final FocusNode _node = FocusNode(debugLabel: 'plugin skip check');

  /// Puts the box's node on its control, so a rejected submit finds it in
  /// reading order as it finds a field.
  late final FocusController _focus = FocusController(focusNode: _node);
  FormControl<Object?>? _control;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final form = ReactiveForm.of(context);
    if (form is! FormGroup || !form.contains(PluginConfirmations.skipControl)) {
      return;
    }
    final control = form.control(PluginConfirmations.skipControl);
    if (control is! FormControl<Object?> || identical(control, _control)) {
      return;
    }
    _control?.unregisterFocusController(_focus);
    _control = control..registerFocusController(_focus);
  }

  @override
  void dispose() {
    _control?.unregisterFocusController(_focus);
    _focus.dispose();
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);

    return ReactiveValueListenableBuilder<bool>(
      formControlName: PluginConfirmations.skipControl,
      builder: (context, control, _) {
        final rejected = control.invalid && control.touched;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MergeSemantics(
              child: Semantics(
                readOnly: widget.readOnly,
                child: BgeRowFocusRing(
                  focusNode: _node,
                  outsideSides: true,
                  builder: (context, row) => CheckboxListTile(
                    key: AdvisorySection.skipKey,
                    focusNode: row.focusNode,
                    onFocusChange: row.onFocusChange,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    isError: rejected,
                    title: Text(l10n.pluginReviewSkipCheck),
                    value: control.value ?? false,
                    // Never null: a box that is held stays where focus is.
                    onChanged: (ticked) {
                      if (!widget.readOnly) control.value = ticked ?? false;
                    },
                  ),
                ),
              ),
            ),
            if (rejected)
              Semantics(
                container: true,
                liveRegion: true,
                child: Text(
                  l10n.pluginReviewSkipRequired,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
