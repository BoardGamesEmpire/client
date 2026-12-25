import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Opens the settings of one of the home page's shelves over [context]
/// (#1480), starting from [settings].
///
/// Gives the settings saved, or null when it was dismissed. It writes
/// nothing itself: the Customize home page screen, which opens it, saves them
/// with the layout. So Save closes it at once, and there is no wait to show.
///
/// A [showBgePopup]: a sheet on a phone and a dialog on a wider window.
Future<HomeShelfSettings?> showShelfForm(
  BuildContext context, {
  required HomeShelfSettings settings,
}) => showBgePopup<HomeShelfSettings>(
  context,
  semanticLabel: GameCatalogLocalizations.of(context).catalogShelfSettingsTitle,
  builder: (_) => _ShelfForm(settings: settings),
);

/// Keys on the form's field and its button, for finders.
abstract final class ShelfFormKeys {
  static const Key count = Key('catalog.shelf_form_count');
  static const Key submit = Key('catalog.shelf_form_submit');
}

class _ShelfForm extends StatefulWidget {
  const _ShelfForm({required this.settings});

  final HomeShelfSettings settings;

  @override
  State<_ShelfForm> createState() => _ShelfFormState();
}

class _ShelfFormState extends State<_ShelfForm> {
  late final FormControl<int> _count = FormControl<int>(
    value: widget.settings.count,
  );

  late final FormGroup _form = FormGroup({'count': _count});

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  void _save() {
    // Still up while it closes: a second press would close the page beneath.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    Navigator.of(
      context,
    ).pop(HomeShelfSettings(count: _count.value ?? widget.settings.count));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final tokens = BgeTokens.of(context);
    return Padding(
      // Outside the scroll view, so that it ends above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        // As a dialog it has no drag handle above the heading, so it makes
        // the room itself (#762).
        padding: EdgeInsets.only(
          left: tokens.spaceMd,
          top: BgePopupForm.maybeOf(context) == BgePopupForm.dialog
              ? tokens.spaceMd
              : 0,
          right: tokens.spaceMd,
          bottom: tokens.spaceLg,
        ),
        child: ReactiveForm(
          formGroup: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              BgeHeading(
                l10n.catalogShelfSettingsTitle,
                headingLevel: 1,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const BgeGap.md(),
              BgeDropdownField<int>(
                key: ShelfFormKeys.count,
                formControl: _count,
                label: l10n.catalogShelfSettingsCount,
                items: [
                  for (final count in HomeShelfSettings.counts)
                    BgeDropdownItem(
                      value: count,
                      label: l10n.catalogShelfSettingsCountChoice(count),
                    ),
                ],
              ),
              const BgeGap.lg(),
              BgeSubmitButton(
                key: ShelfFormKeys.submit,
                label: l10n.catalogShelfSettingsSave,
                onPressed: _save,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
