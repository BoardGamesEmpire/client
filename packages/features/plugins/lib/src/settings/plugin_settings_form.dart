import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:plugins/src/settings/plugin_settings_controller.dart';
import 'package:plugins/src/settings/schema/setting_field.dart';
import 'package:plugins/src/settings/widgets/plugin_secret_section.dart';
import 'package:plugins/src/settings/widgets/setting_field_view.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// A plugin's settings and secrets as a form (#1241), over what [controller]
/// holds. It has no Save of its own: a page puts one after it and asks the
/// controller what to send.
///
/// A number is written and read with the app locale's decimal mark.
///
/// After the controller's `showIssues`, once the fields take edits again, the
/// page moves to the first of what was flagged and focuses it. A page with a
/// failure banner of its own should keep that from scrolling meanwhile.
class PluginSettingsForm extends StatefulWidget {
  const PluginSettingsForm({
    required this.controller,
    required this.readOnly,
    super.key,
  });

  /// The banner of the server's messages that belong to no field.
  static const Key unplacedKey = Key('plugin_settings.unplaced');

  final PluginSettingsController controller;

  /// Whether a save is out: fields stay in the focus order and take no edit.
  final bool readOnly;

  @override
  State<PluginSettingsForm> createState() => _PluginSettingsFormState();
}

class _PluginSettingsFormState extends State<PluginSettingsForm> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _useLocale();
  }

  @override
  void didUpdateWidget(PluginSettingsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _useLocale();
  }

  void _useLocale() {
    final locale = Localizations.localeOf(context).toString();
    widget.controller.useDecimalMark(
      NumberFormat.decimalPattern(locale).symbols.DECIMAL_SEP,
    );
  }

  /// Moves to [flagged], once this frame has drawn what the server said.
  void _moveTo(PluginSettingsController controller, List<String> flagged) {
    if (flagged.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.controller != controller) return;
      // Whatever is over the page keeps its focus.
      if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
      if (flagged.any(controller.hasErrorLine)) {
        controller.form.rejectSubmit();
        return;
      }
      // No control of these is in error, so the first is found by its place.
      final areas = [
        for (final target in flagged)
          if (controller.areaOf(target) case final area
              when area.context != null)
            area,
      ];
      if (areas.isEmpty) return;
      final area = ReadingOrderTraversalPolicy.sort(areas).first;
      for (final node in area.descendants) {
        if (node.canRequestFocus) {
          node.requestFocus();
          break;
        }
      }
      // A frame on, so nothing the Save button does in this one undoes it.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _reveal(area))
        ..ensureVisualUpdate();
    });
  }

  void _reveal(FocusNode area) {
    final context = area.context;
    if (context == null || !context.mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final tokens = BgeTokens.of(context);
    final inset = tokens.spaceMd;
    box.showOnScreen(
      rect: Rect.fromLTRB(0, -inset, box.size.width, box.size.height + inset),
      duration: BgeMotion.durationOf(context, tokens.motionShort),
      curve: BgeMotion.enter,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final readOnly = widget.readOnly;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!readOnly) _moveTo(controller, controller.takeFlagged());
        final unplaced = controller.unplacedIssues;
        final items = <Widget>[
          for (final field in controller.fields)
            if (field is! ConstantSetting)
              SettingFieldView(
                key: SettingFieldView.keyOf(field.pointer),
                field: field,
                controller: controller,
                readOnly: readOnly,
              ),
          for (final secret in controller.settings.secrets)
            PluginSecretSection(
              key: PluginSecretSection.keyOf(secret.name),
              secret: secret,
              controller: controller,
              readOnly: readOnly,
            ),
        ];

        return ReactiveForm(
          // Another controller's controls go by the same names.
          key: ObjectKey(controller),
          formGroup: controller.form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (unplaced.isNotEmpty) ...[
                BgeInlineBanner(
                  key: PluginSettingsForm.unplacedKey,
                  tone: BgeBannerTone.error,
                  message: unplaced.join('\n'),
                  // A flagged setting is where the page goes instead.
                  reveal: !controller.flagsSettings,
                ),
                const BgeGap.md(),
              ],
              for (final (index, item) in items.indexed) ...[
                if (index > 0) const BgeGap.md(),
                item,
              ],
            ],
          ),
        );
      },
    );
  }
}
