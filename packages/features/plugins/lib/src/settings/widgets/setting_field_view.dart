import 'package:flutter/material.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The lines a field of several starts at.
const int _lines = 3;

/// One setting's field, or a group's heading over its fields (#1241).
///
/// The server's message about a setting is its field's error. A switch and a
/// group have none, so the message is drawn under them, in their own node.
class SettingFieldView extends StatelessWidget {
  const SettingFieldView({
    required this.field,
    required this.controller,
    required this.readOnly,
    super.key,
  });

  /// The key of the field at the JSON pointer [pointer].
  static Key keyOf(String pointer) => Key('plugin_settings.field$pointer');

  final SettingField field;
  final PluginSettingsController controller;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final description = field.description;

    return switch (field) {
      // Drawn nowhere: nobody can change one.
      ConstantSetting() => const SizedBox.shrink(),
      final GroupSetting group => _group(context, group),
      SwitchSetting() => _switch(context),
      final ChoiceSetting choice => _choice(context, choice),
      TextSetting(:final multiline, :final format) => _text(
        context,
        helper: description,
        multiline: multiline,
        keyboardType: switch (format) {
          'uri' || 'url' => TextInputType.url,
          'email' || 'idn-email' => TextInputType.emailAddress,
          _ => null,
        },
        // One line is likely a name, a host or a key, as is any formatted
        // text: none of them prose.
        autocorrect: multiline && format == null,
      ),
      NumberSetting(:final integer) => _text(
        context,
        helper: description,
        keyboardType: TextInputType.numberWithOptions(
          signed: true,
          decimal: !integer,
        ),
        autocorrect: false,
      ),
      TextListSetting() => _text(
        context,
        helper: [
          if (description != null && description.isNotEmpty) description,
          l10n.pluginSettingsOnePerLine,
        ].join('\n'),
        multiline: true,
        autocorrect: false,
      ),
      JsonSetting(:final path) => _text(
        context,
        label: path.isEmpty ? l10n.pluginSettingsDocumentLabel : null,
        helper: description,
        multiline: true,
        autocorrect: false,
      ),
    };
  }

  Widget _text(
    BuildContext context, {
    required String? helper,
    required bool autocorrect,
    String? label,
    bool multiline = false,
    TextInputType? keyboardType,
  }) {
    final l10n = PluginsLocalizations.of(context);
    String limit(Object error) => error as String;

    return BgeTextField(
      formControlName: controller.controlName(field.pointer),
      label: label ?? field.label,
      helper: helper,
      readOnly: readOnly,
      autocorrect: autocorrect,
      enableSuggestions: autocorrect,
      minLines: multiline ? _lines : null,
      maxLines: multiline ? null : 1,
      keyboardType: multiline ? TextInputType.multiline : keyboardType,
      textInputAction: multiline
          ? TextInputAction.newline
          : TextInputAction.next,
      validationMessages: {
        SettingErrors.missing: (_) => l10n.pluginSettingsRequired,
        SettingErrors.number: (mark) =>
            l10n.pluginSettingsNumberInvalid(mark as String),
        SettingErrors.integer: (_) => l10n.pluginSettingsIntegerInvalid,
        SettingErrors.minimum: (error) =>
            l10n.pluginSettingsMinimum(limit(error)),
        SettingErrors.maximum: (error) =>
            l10n.pluginSettingsMaximum(limit(error)),
        SettingErrors.exclusiveMinimum: (error) =>
            l10n.pluginSettingsExclusiveMinimum(limit(error)),
        SettingErrors.exclusiveMaximum: (error) =>
            l10n.pluginSettingsExclusiveMaximum(limit(error)),
        SettingErrors.json: (_) => l10n.pluginSettingsJsonInvalid,
        SettingErrors.notObject: (_) => l10n.pluginSettingsJsonNotObject,
        SettingErrors.server: (message) => message as String,
      },
    );
  }

  Widget _choice(BuildContext context, ChoiceSetting choice) {
    final l10n = PluginsLocalizations.of(context);
    final description = choice.description;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BgeDropdownField<int>(
          formControlName: controller.controlName(choice.pointer),
          label: choice.label,
          readOnly: readOnly,
          items: [
            if (controller.offersNotSet(choice))
              BgeDropdownItem(
                value: notSetChoice,
                label: l10n.pluginSettingsNotSet,
              ),
            for (final (index, option) in choice.options.indexed)
              BgeDropdownItem(value: index, label: option.label),
          ],
          validationMessages: {
            SettingErrors.missing: (_) => l10n.pluginSettingsChooseRequired,
            SettingErrors.server: (message) => message as String,
          },
        ),
        if (description != null && description.isNotEmpty)
          BgeNoteText(description, live: false),
      ],
    );
  }

  Widget _switch(BuildContext context) {
    final note = controller.noteOf(field.pointer);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // One node, so the message is read with its switch.
        SettingArea(
          node: controller.areaOf(field.pointer),
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                BgeSwitchField(
                  formControlName: controller.controlName(field.pointer),
                  label: field.label,
                  subtitle: field.description,
                  readOnly: readOnly,
                ),
                if (note != null) SettingNoteError(note),
              ],
            ),
          ),
        ),
        LiveErrorRegion(message: note),
      ],
    );
  }

  Widget _group(BuildContext context, GroupSetting group) {
    final l10n = PluginsLocalizations.of(context);
    final note = controller.noteOf(group.pointer);
    final description = group.description;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingArea(
          node: controller.areaOf(group.pointer),
          child: BgeFocusRing(
            borderRadius: BorderRadius.circular(
              BgeTokens.of(context).radiusMd,
            ),
            builder: (context, onFocusChange) => MergeSemantics(
              // A stop only while there is a message to be taken to.
              child: Focus(
                skipTraversal: true,
                canRequestFocus: note != null,
                includeSemantics: note != null,
                onFocusChange: onFocusChange,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // One level under the page's own heading over the
                    // settings.
                    BgeHeading(group.label, headingLevel: 3),
                    if (note != null) SettingNoteError(note),
                  ],
                ),
              ),
            ),
          ),
        ),
        LiveErrorRegion(message: note),
        if (description != null && description.isNotEmpty)
          BgeNoteText(description, live: false),
        if (controller.isRemovable(group))
          BgeNoteText(
            group.children.any((child) => child is SwitchSetting)
                ? l10n.pluginSettingsGroupRemoveSwitches
                : l10n.pluginSettingsGroupRemove,
            live: false,
          ),
        for (final child in group.children)
          if (child is! ConstantSetting) ...[
            const BgeGap.sm(),
            SettingFieldView(
              key: keyOf(child.pointer),
              field: child,
              controller: controller,
              readOnly: readOnly,
            ),
          ],
      ],
    );
  }
}

/// The part of a form that draws a message about a setting that is no field's
/// error. The form finds it by [node], to focus the control there and bring it
/// into view.
class SettingArea extends StatelessWidget {
  const SettingArea({required this.node, required this.child, super.key});

  final FocusNode node;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: node,
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    child: child,
  );
}

/// The server's message under a control that has no error line of its own.
class SettingNoteError extends StatelessWidget {
  const SettingNoteError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Text(
      message,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.error,
      ),
    );
  }
}
