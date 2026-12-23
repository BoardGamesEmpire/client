import 'package:flutter/material.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/review/plugin_confirmations.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The field where a name is typed again to agree to it (#236), directly
/// under what it names. Nothing when the review doesn't ask for that name.
class RetypeField extends StatelessWidget {
  const RetypeField({
    required this.confirmations,
    required this.kind,
    required this.expected,
    required this.readOnly,
    super.key,
  });

  final PluginConfirmations confirmations;
  final PluginRetypeKind kind;

  /// The name, exactly as it has to be typed.
  final String expected;

  final bool readOnly;

  /// The field for [expected], for tests to find.
  static Key fieldKey(PluginRetypeKind kind, String expected) =>
      ValueKey<(PluginRetypeKind, String)>((kind, expected));

  @override
  Widget build(BuildContext context) {
    final control = confirmations.controlFor(kind, expected);
    if (control == null) return const SizedBox.shrink();
    final l10n = PluginsLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const BgeGap.sm(),
        BgeTextField(
          key: fieldKey(kind, expected),
          formControlName: control,
          label: l10n.pluginRetypeLabel(expected),
          autocorrect: false,
          enableSuggestions: false,
          readOnly: readOnly,
          validationMessages: {
            PluginConfirmations.mismatch: (_) =>
                l10n.pluginRetypeMismatch(expected),
          },
        ),
      ],
    );
  }
}
