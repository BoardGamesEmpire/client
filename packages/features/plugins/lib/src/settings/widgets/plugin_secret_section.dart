import 'package:flutter/material.dart';
import 'package:models/domain.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/settings/widgets/setting_field_view.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// One secret of a plugin's settings (#1241): a field while a value is typed,
/// or with none saved; otherwise a line saying one is saved, or will be
/// removed, and the buttons that change that.
///
/// A saved value is never shown, and an empty field never clears one. A
/// required secret can't be removed.
class PluginSecretSection extends StatefulWidget {
  const PluginSecretSection({
    required this.secret,
    required this.controller,
    required this.readOnly,
    super.key,
  });

  static Key keyOf(String name) => Key('plugin_settings.secret.$name');
  static Key changeKeyOf(String name) => Key('plugin_settings.change.$name');
  static Key removeKeyOf(String name) => Key('plugin_settings.remove.$name');
  static Key keepKeyOf(String name) => Key('plugin_settings.keep.$name');

  final PluginSecretField secret;
  final PluginSettingsController controller;
  final bool readOnly;

  @override
  State<PluginSecretSection> createState() => _PluginSecretSectionState();
}

class _PluginSecretSectionState extends State<PluginSecretSection> {
  /// The first of the buttons beside a line, and Keep beside a field.
  final FocusNode _first = FocusNode(debugLabel: 'plugin secret action');

  String get _target => 'secrets.${widget.secret.name}';

  /// Makes [edit], and hands focus to what replaces the button pressed.
  void _edit(SecretEdit edit) {
    widget.controller.setSecretEdit(widget.secret.name, edit);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (edit != SecretEdit.replace) {
        _first.requestFocus();
        return;
      }
      final control = widget.controller.form.control(
        widget.controller.controlName(_target),
      ) as FormControl<String>;
      control.focusController?.focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final secret = widget.secret;
    final edit = widget.controller.secretEditOf(secret.name);
    final description = secret.description;
    final remove = _button(
      PluginSecretSection.removeKeyOf(secret.name),
      l10n.pluginSecretRemove,
      SecretEdit.remove,
    );

    if (edit == SecretEdit.replace) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BgeTextField(
            formControlName: widget.controller.controlName(_target),
            label: secret.label,
            helper: description,
            isPassword: true,
            revealLabel: l10n.pluginSecretShow,
            obscureLabel: l10n.pluginSecretHide,
            autocorrect: false,
            enableSuggestions: false,
            readOnly: widget.readOnly,
            validationMessages: {
              SettingErrors.emptySecret: (_) => l10n.pluginSettingsRequired,
              SettingErrors.server: (message) => message as String,
            },
          ),
          if (secret.isSet)
            _buttons([
              _button(
                PluginSecretSection.keepKeyOf(secret.name),
                l10n.pluginSecretKeep,
                SecretEdit.keep,
                focusNode: _first,
              ),
              if (!secret.required) remove,
            ]),
        ],
      );
    }

    final theme = Theme.of(context);
    final removing = edit == SecretEdit.remove;
    final note = widget.controller.noteOf(_target);

    // A message drawn here is no field's error.
    return SettingArea(
      node: widget.controller.areaOf(_target),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // One live node: Remove and Keep change only these words, and the
          // button that takes focus doesn't say them.
          Semantics(
            container: true,
            liveRegion: true,
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    secret.label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const BgeGap.xs(),
                  Text(
                    removing
                        ? l10n.pluginSecretRemoving
                        : l10n.pluginSecretSaved,
                  ),
                  if (note != null) SettingNoteError(note),
                ],
              ),
            ),
          ),
          if (description != null && description.isNotEmpty)
            BgeNoteText(description, live: false),
          _buttons(
            removing
                ? [
                    _button(
                      PluginSecretSection.keepKeyOf(secret.name),
                      l10n.pluginSecretKeep,
                      SecretEdit.keep,
                      focusNode: _first,
                    ),
                  ]
                : [
                    _button(
                      PluginSecretSection.changeKeyOf(secret.name),
                      l10n.pluginSecretChange,
                      SecretEdit.replace,
                      focusNode: _first,
                    ),
                    if (!secret.required) remove,
                  ],
          ),
        ],
      ),
    );
  }

  Widget _buttons(List<Widget> children) =>
      Wrap(spacing: BgeTokens.of(context).spaceSm, children: children);

  /// A button named for what it does, with the secret as its hint: several
  /// secrets have buttons of the same name.
  Widget _button(
    Key key,
    String label,
    SecretEdit to, {
    FocusNode? focusNode,
  }) => MergeSemantics(
    key: key,
    child: Semantics(
      hint: widget.secret.label,
      child: TextButton(
        focusNode: focusNode,
        onPressed: widget.readOnly ? null : () => _edit(to),
        child: Text(label),
      ),
    ),
  );
}
