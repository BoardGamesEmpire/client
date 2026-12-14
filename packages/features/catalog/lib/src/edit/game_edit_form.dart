import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:game_catalog/l10n/game_catalog_localizations.dart';
import 'package:game_catalog/src/bloc/game_edit_state.dart';
import 'package:game_catalog/src/edit/description_editor.dart';
import 'package:game_catalog/src/edit/game_edit_rules.dart';
import 'package:game_catalog/src/screens/game_edit_screen.dart';
import 'package:models/domain.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The game edit form (#1290): a field for each detail `PATCH /games/:id`
/// takes, in the order the game's page shows them, then the re-import note
/// and Save.
///
/// It owns its [FormGroup], built by `buildGameEditForm` from [game], whose
/// checks it shows beside each field. A valid submit hands [onSubmit] the
/// patch the form makes (`gameEditPatchOf`), which sends only what changed.
/// An invalid one is refused: every error shows, and the first takes the
/// focus (`rejectSubmit`), with the description brought back from its
/// preview first when it is among them.
///
/// [game] is read once, in `initState`.
///
/// ## While a save is on its way
///
/// [state] is what became of the last submit. While a save is on its way,
/// and once the page is about to close, the fields are read-only: nothing
/// takes an edit, but no field is disabled, which would drop it from the
/// focus order, and enabling it again would emit a value change, which takes
/// down the failure banner ([onEdited]).
///
/// Save is a direct write: offline it is disabled, and says why.
class GameEditForm extends StatefulWidget {
  const GameEditForm({
    required this.game,
    required this.state,
    required this.onSubmit,
    required this.onEdited,
    super.key,
  });

  /// The game the form opens with. Read once.
  final Game game;

  /// What became of the last submit. A failure shows directly above Save.
  final GameEditState state;

  /// Takes the patch a valid form makes.
  final void Function(GameEditPatch patch) onSubmit;

  /// Called on every change to the form's values, with whether they still
  /// differ from those it opened with: a failure is about the values as
  /// they were sent, and the page asks before leaving edits, but not once
  /// every field is back as it was.
  final ValueChanged<bool> onEdited;

  @override
  State<GameEditForm> createState() => _GameEditFormState();
}

class _GameEditFormState extends State<GameEditForm> {
  late final FormGroup _form = buildGameEditForm(widget.game);

  /// The values the form opened with.
  late final Map<String, Object?> _seeded;

  StreamSubscription<Object?>? _editSubscription;

  /// Whether the description shows as its preview.
  bool _previewing = false;

  /// Whether a save is on its way, or over with the page about to close.
  bool get _busy => switch (widget.state) {
    GameEditEditing() || GameEditFailed() => false,
    GameEditSaving() || GameEditSaved() || GameEditUnavailable() => true,
    // Never drawn with the form.
    GameEditLoading() ||
    GameEditNotAllowed() ||
    GameEditAccessUnknown() ||
    GameEditLoadFailed() => true,
  };

  @override
  void initState() {
    super.initState();
    _seeded = Map.of(_form.value);
    _editSubscription = _form.valueChanges.listen((_) {
      if (mounted) widget.onEdited(!mapEquals(_form.value, _seeded));
    });
  }

  @override
  void dispose() {
    unawaited(_editSubscription?.cancel());
    _form.dispose();
    super.dispose();
  }

  void _submit() {
    // Saving is a direct write. Returning before the validity check keeps an
    // offline press from marking the form touched, which would show errors
    // the user has not caused.
    if (_busy || BgeConnectivityScope.offlineOf(context)) return;
    if (_form.valid) {
      widget.onSubmit(gameEditPatchOf(_form, widget.game));
      return;
    }
    // A field that isn't built can neither show its error nor take the
    // focus, so a description refused in its preview is written again first.
    if (_previewing && _form.control(GameEditControls.description).invalid) {
      setState(() => _previewing = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _form.rejectSubmit();
      });
      return;
    }
    _form.rejectSubmit();
  }

  BgeFormFailure? _failure(GameCatalogLocalizations l10n) =>
      switch (widget.state) {
        GameEditFailed(:final reason) => BgeFormFailure(
          key: GameEditScreen.failureKey,
          // Some messages give only a cause, such as the server being out of
          // reach, so the title says what failed.
          title: l10n.catalogEditFailedTitle,
          message: switch (reason) {
            GameEditFailure.unreachable => l10n.catalogEditUnreachable,
            GameEditFailure.refused => l10n.catalogEditRefused,
            GameEditFailure.invalid => l10n.catalogEditInvalid,
            GameEditFailure.unexpected => l10n.catalogEditError,
          },
        ),
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = GameCatalogLocalizations.of(context);
    final theme = Theme.of(context);
    final busy = _busy;
    final offline = BgeConnectivityScope.offlineOf(context);

    final wholeNumber = <String, String Function(Object)>{
      GameEditErrors.wholeNumber: (_) => l10n.catalogEditWholeNumber,
    };
    final webAddress = <String, String Function(Object)>{
      GameEditErrors.webAddress: (_) => l10n.catalogEditWebAddress,
    };

    BgeTextField text(
      String control,
      String label, {
      TextInputType? keyboardType,
      bool prose = true,
      TextInputAction textInputAction = TextInputAction.next,
      VoidCallback? onSubmitted,
      Map<String, String Function(Object)> messages = const {},
    }) => BgeTextField(
      key: GameEditScreen.fieldKey(control),
      formControlName: control,
      label: label,
      readOnly: busy,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      // Numbers and addresses aren't prose.
      autocorrect: prose,
      enableSuggestions: prose,
      validationMessages: messages,
    );

    BgeTextField number(
      String control,
      String label, {
      Map<String, String Function(Object)> messages = const {},
    }) => text(
      control,
      label,
      keyboardType: TextInputType.number,
      prose: false,
      messages: {...wholeNumber, ...messages},
    );

    /// The most of a range: below its least, it says so, unless it isn't a
    /// whole number, which is the first thing to fix.
    BgeTextField most(String control, String label) => number(
      control,
      label,
      messages: {
        GameEditErrors.notBelowMin: (error) =>
            _form.control(control).hasError(GameEditErrors.wholeNumber)
            ? l10n.catalogEditWholeNumber
            : l10n.catalogEditNotBelowMin(
                (error as Map<Object?, Object?>)['min']! as int,
              ),
      },
    );

    BgeTextField address(String control, String label) => text(
      control,
      label,
      keyboardType: TextInputType.url,
      prose: false,
      messages: webAddress,
    );

    return ReactiveForm(
      formGroup: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          text(
            GameEditControls.title,
            l10n.catalogEditTitleLabel,
            keyboardType: TextInputType.text,
            messages: {
              ValidationMessage.required: (_) => l10n.catalogEditTitleRequired,
            },
          ),
          const BgeGap.md(),
          text(
            GameEditControls.subtitle,
            l10n.catalogEditSubtitleLabel,
            keyboardType: TextInputType.text,
          ),
          const BgeGap.md(),
          DescriptionEditor(
            previewing: _previewing,
            onPreviewingChanged: (previewing) =>
                setState(() => _previewing = previewing),
            readOnly: busy,
          ),
          const BgeGap.md(),
          address(GameEditControls.image, l10n.catalogEditImageLabel),
          const BgeGap.md(),
          // The note is read with the field, as its hint: a field's helper
          // text is a node of its own, which focus on the field doesn't
          // read. Shown once, under it, and not read again.
          Semantics(
            hint: l10n.catalogEditThumbnailHelper,
            child: address(
              GameEditControls.thumbnail,
              l10n.catalogEditThumbnailLabel,
            ),
          ),
          const BgeGap.xs(),
          ExcludeSemantics(
            child: Text(
              l10n.catalogEditThumbnailHelper,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const BgeGap.md(),
          number(
            GameEditControls.publishYear,
            l10n.catalogEditPublishYearLabel,
          ),
          const BgeGap.md(),
          number(GameEditControls.minPlayers, l10n.catalogEditMinPlayersLabel),
          const BgeGap.md(),
          most(GameEditControls.maxPlayers, l10n.catalogEditMaxPlayersLabel),
          const BgeGap.md(),
          number(
            GameEditControls.minPlayTime,
            l10n.catalogEditMinPlayTimeLabel,
          ),
          const BgeGap.md(),
          most(GameEditControls.maxPlayTime, l10n.catalogEditMaxPlayTimeLabel),
          const BgeGap.md(),
          number(GameEditControls.minAge, l10n.catalogEditMinAgeLabel),
          const BgeGap.md(),
          text(
            GameEditControls.complexity,
            l10n.catalogEditComplexityLabel,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            prose: false,
            // The last field: Enter saves, as Save does, and is refused as
            // Save is.
            textInputAction: TextInputAction.done,
            onSubmitted: _submit,
            messages: {
              GameEditErrors.positiveNumber: (_) =>
                  l10n.catalogEditPositiveNumber,
            },
          ),
          const BgeGap.lg(),
          // Where the edit is saved (#1290): the app can't tell an imported
          // game from one added by hand, so it always shows. Save says it,
          // as its hint: Tab passes a line of text by, so a keyboard or
          // screen-reader user would reach Save without hearing it.
          ExcludeSemantics(
            child: Text(
              key: GameEditScreen.reimportNoteKey,
              l10n.catalogEditReimportNote,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const BgeGap.md(),
          BgeFormActions(
            failure: _failure(l10n),
            // Its reason shows under it only while offline. The note goes
            // inside the wrapper, which merges it into Save's one node after
            // the reason it gives offline (STYLE_GUIDE, Online-only controls).
            action: BgeOnlineOnly(
              enabled: !busy,
              child: Semantics(
                hint: l10n.catalogEditReimportNote,
                child: BgeSubmitButton(
                  key: GameEditScreen.saveKey,
                  label: l10n.catalogEditSave,
                  progressLabel: l10n.catalogEditSaving,
                  submitting: busy,
                  onPressed: offline ? null : _submit,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
