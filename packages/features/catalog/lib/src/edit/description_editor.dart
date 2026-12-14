import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';
import 'package:game_catalog/src/screens/game_edit_screen.dart';
import 'package:game_catalog/src/widgets/game_description.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The game edit form's description (#1290): Markdown, typed in a
/// multi-line field or previewed as the game's page draws it, with its
/// length under either, counted as the server counts it.
///
/// Bound to [GameEditControls.description] in the enclosing `ReactiveForm`.
///
/// Write and Preview switch between the field and the preview, in its place
/// and under the same label. The preview renders through the page's own
/// [GameDescription], so what it shows is what the page will. Its links
/// open nothing: the editor isn't the place to leave from.
///
/// The caller holds which one shows ([previewing]), so that a refused submit
/// can bring the field back to show its error and take the focus: a field
/// that isn't built can't take either.
///
/// The count is `String.length`, UTF-16 units, as the server's
/// `description.length` is (#1290): an emoji can count as two. It changes as
/// the user types and is no live region, which would speak at every key.
class DescriptionEditor extends StatelessWidget {
  const DescriptionEditor({
    required this.previewing,
    required this.onPreviewingChanged,
    required this.readOnly,
    super.key,
  });

  /// Whether the preview shows, in place of the field.
  final bool previewing;

  /// Asks for the preview, or the field, to show.
  final ValueChanged<bool> onPreviewingChanged;

  /// Whether the field takes no edits, while a save is on its way. Write and
  /// Preview still switch: neither changes what is sent.
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          // Named for the field it switches, so a screen reader hears what
          // Write and Preview are for before it reaches either.
          child: Semantics(
            container: true,
            label: l10n.catalogEditDescriptionLabel,
            child: SegmentedButton<bool>(
              key: GameEditScreen.descriptionModeKey,
              segments: [
                ButtonSegment(value: false, label: Text(l10n.catalogEditWrite)),
                ButtonSegment(
                  value: true,
                  label: Text(l10n.catalogEditPreview),
                ),
              ],
              selected: {previewing},
              onSelectionChanged: (selected) =>
                  onPreviewingChanged(selected.single),
            ),
          ),
        ),
        const BgeGap.sm(),
        if (previewing)
          const _Preview()
        else
          BgeTextField(
            key: GameEditScreen.fieldKey(GameEditControls.description),
            formControlName: GameEditControls.description,
            label: l10n.catalogEditDescriptionLabel,
            readOnly: readOnly,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            minLines: 6,
            maxLines: 20,
            validationMessages: {
              GameEditErrors.tooLong: (_) => l10n.catalogEditTooLong,
            },
          ),
        const BgeGap.xs(),
        ReactiveValueListenableBuilder<String>(
          formControlName: GameEditControls.description,
          builder: (context, control, _) => Text(
            key: GameEditScreen.descriptionCountKey,
            l10n.catalogEditDescriptionCount(control.value?.length ?? 0),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// The description as the game's page draws it, in the field's place and
/// under its label.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final theme = Theme.of(context);
    // Read once: while the preview shows, nothing can change the text.
    final form = ReactiveForm.of(context, listen: false)! as FormGroup;
    final markdown =
        (form.control(GameEditControls.description).value as String?) ?? '';
    final empty = markdown.trim().isEmpty;

    // Drawn as the field is, with its label floating above, so the preview
    // reads as the description it stands in for.
    return InputDecorator(
      key: GameEditScreen.previewKey,
      decoration: InputDecoration(labelText: l10n.catalogEditDescriptionLabel),
      child: empty
          ? Text(
              l10n.catalogEditPreviewEmpty,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          // Links open nothing from the editor (#1290).
          : GameDescription(markdown: markdown, onOpenLink: (_) {}),
    );
  }
}
