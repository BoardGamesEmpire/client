import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:profile/l10n/profile_localizations.dart';
import 'package:profile/src/names/your_name_cubit.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// The Settings page that changes the user's first and last name (#1478).
///
/// Apart from the profile form, because they go through another route: one
/// Save for both could half succeed.
///
/// [firstName] and [lastName] fill the fields as the page opens. A later
/// value, as when the session is read again, changes nothing here, so it
/// never replaces what the user is typing.
///
/// ## Can't save now
///
/// While saving, and while offline, the fields are read-only and Save is
/// disabled. Offline, Save says why: saving is a direct write (#49).
/// Otherwise Save is always enabled, and with nothing changed it saves the
/// names as they are shown, since the session may be behind the server. No name
/// is refused here: either can be empty, and the server sets no limit on their
/// length.
class YourNameScreen extends StatefulWidget {
  const YourNameScreen({
    required this.firstName,
    required this.lastName,
    required this.save,
    required this.reloadSession,
    this.confirmSession,
    super.key,
  });

  static const Key firstNameKey = Key('your_name.first');
  static const Key lastNameKey = Key('your_name.last');
  static const Key saveKey = Key('your_name.save');
  static const Key savedKey = Key('your_name.saved');
  static const Key failureKey = Key('your_name.failure');

  /// The names in the session, or null for none.
  final String? firstName;
  final String? lastName;

  /// Sends a change to the names.
  final Future<void> Function(OwnNamesPatch patch) save;

  /// Reads the session again, once the names have changed or may have, or a
  /// save was refused with a 401.
  final Future<void> Function() reloadSession;

  /// Whether the session is still the signed-in user's, asked before each
  /// save (#432). Null where nothing can move the session, as on native.
  final Future<bool> Function()? confirmSession;

  @override
  State<YourNameScreen> createState() => _YourNameScreenState();
}

class _YourNameScreenState extends State<YourNameScreen> {
  static const _first = 'firstName';
  static const _last = 'lastName';

  late final YourNameCubit _cubit;
  late final FormGroup _form;
  late final StreamSubscription<Object?> _edits;

  /// The form's values as last seen. reactive_forms delivers changes late, so
  /// one this page makes itself is told from the user's by its values.
  late Map<String, Object?> _seen;

  /// Around Save. It takes no focus itself.
  final FocusNode _saveArea = FocusNode(
    debugLabel: 'your name save',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _cubit = YourNameCubit(
      firstName: widget.firstName,
      lastName: widget.lastName,
      save: widget.save,
      reloadSession: widget.reloadSession,
      confirmSession: widget.confirmSession,
    );
    _form = FormGroup({
      _first: FormControl<String>(value: widget.firstName ?? ''),
      _last: FormControl<String>(value: widget.lastName ?? ''),
    });
    _seen = _form.value;
    _edits = _form.valueChanges.listen((_) => _onValueChanged());
  }

  @override
  void dispose() {
    unawaited(_edits.cancel());
    unawaited(_cubit.close());
    _saveArea.dispose();
    _form.dispose();
    super.dispose();
  }

  void _onValueChanged() {
    final values = _form.value;
    if (mapEquals(values, _seen)) return;
    _seen = values;
    _cubit.edited();
  }

  String _typed(String name) => _form.control(name).value as String? ?? '';

  void _submit() {
    if (BgeConnectivityScope.offlineOf(context)) return;
    unawaited(
      _cubit.submit(firstName: _typed(_first), lastName: _typed(_last)),
    );
  }

  /// Shows the names as they were saved, trimmed, and keeps a focused Save in
  /// view: the saved notice goes above it.
  void _onSaved() {
    _seen = {_first: _typed(_first).trim(), _last: _typed(_last).trim()};
    _form.updateValue(_seen);
    keepFocusShownAfterFrame(_saveArea);
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<YourNameCubit, YourNameState>(
        bloc: _cubit,
        listenWhen: (previous, current) => current.saved && !previous.saved,
        listener: (_, _) => _onSaved(),
        builder: _buildState,
      );

  Widget _buildState(BuildContext context, YourNameState state) {
    final l10n = ProfileLocalizations.of(context);
    final offline = BgeConnectivityScope.offlineOf(context);
    final maySave = !state.saving && !offline;
    final failure = state.failure;

    // The note is shown once, and read with each field rather than on its
    // own: Tab passes a note by, where a hint is the field's.
    Widget field(
      String name, {
      required Key key,
      required String label,
      required String autofillHint,
      bool last = false,
    }) => Semantics(
      hint: l10n.yourNameNote,
      child: BgeTextField(
        key: key,
        formControlName: name,
        label: label,
        autofillHints: [autofillHint],
        keyboardType: TextInputType.name,
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        // A keyboard would "correct" a name it doesn't know. Its suggestions
        // still help, and change nothing unasked.
        autocorrect: false,
        readOnly: !maySave,
        onSubmitted: last ? _submit : null,
      ),
    );

    return BgePage(
      title: Text(l10n.yourNameTitle),
      child: ReactiveForm(
        formGroup: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            field(
              _first,
              key: YourNameScreen.firstNameKey,
              label: l10n.yourNameFirstLabel,
              autofillHint: AutofillHints.givenName,
            ),
            const BgeGap.md(),
            field(
              _last,
              key: YourNameScreen.lastNameKey,
              label: l10n.yourNameLastLabel,
              autofillHint: AutofillHints.familyName,
              last: true,
            ),
            const BgeGap.md(),
            ExcludeSemantics(child: Text(l10n.yourNameNote)),
            const BgeGap.lg(),
            if (state.saved) ...[
              BgeInlineBanner(
                key: YourNameScreen.savedKey,
                tone: BgeBannerTone.success,
                message: l10n.yourNameSaved,
              ),
              const BgeGap.md(),
            ],
            Focus(
              focusNode: _saveArea,
              includeSemantics: false,
              child: BgeFormActions(
                failure: failure == null
                    ? null
                    : BgeFormFailure(
                        key: YourNameScreen.failureKey,
                        title: l10n.yourNameNotSavedTitle,
                        message: _failureMessage(l10n, failure),
                      ),
                action: BgeOnlineOnly(
                  enabled: maySave,
                  child: BgeSubmitButton(
                    key: YourNameScreen.saveKey,
                    label: l10n.yourNameSave,
                    progressLabel: l10n.yourNameSaving,
                    submitting: state.saving,
                    onPressed: maySave ? _submit : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A wait under a second would read "in 0 seconds", which is no advice, so it
/// reads as no wait.
String _failureMessage(ProfileLocalizations l10n, YourNameFailure failure) =>
    switch (failure) {
      YourNameFailure(
        reason: YourNameFailureReason.rateLimited,
        :final retryAfter?,
      )
          when retryAfter >= const Duration(seconds: 1) =>
        l10n.yourNameSaveRateLimited(retryAfter.inSeconds),
      YourNameFailure(reason: YourNameFailureReason.rateLimited) =>
        l10n.yourNameSaveRateLimitedNoWait,
      YourNameFailure(reason: YourNameFailureReason.rejected) =>
        l10n.yourNameSaveRejected,
      YourNameFailure(reason: YourNameFailureReason.refused) =>
        l10n.yourNameSaveRefused,
      YourNameFailure(reason: YourNameFailureReason.unreachable) =>
        l10n.profileSaveFailed,
      YourNameFailure(reason: YourNameFailureReason.failed) =>
        l10n.yourNameSaveFailed,
    };
