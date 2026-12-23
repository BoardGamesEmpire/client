import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/plugins.dart';
import 'package:network_interface/network_interface.dart';
import 'package:plugins/l10n/plugins_localizations.dart';
import 'package:plugins/src/add/plugin_add_bloc.dart';
import 'package:plugins/src/add/plugin_add_event.dart';
import 'package:plugins/src/add/plugin_add_state.dart';
import 'package:plugins/src/widgets/leave_when_current.dart';
import 'package:plugins/src/widgets/plugin_labels.dart';
import 'package:plugins/src/widgets/plugin_refusal_copy.dart';
import 'package:reactive_forms/reactive_forms.dart';
import 'package:ui/ui.dart';
import 'package:ui_tokens/ui_tokens.dart';

/// Gives the server a plugin, from a link or a file, with the checksum its
/// author published (#236). Nothing is installed here: the page [onPosted]
/// opens says what the plugin asks for first.
///
/// Decoupled from DI like the list screen: the caller resolves the per-server
/// [PluginArtifactRemoteDataSource] and the platform's picker.
///
/// ## The checksum
///
/// It is sent trimmed and in lower case, the server's own spelling, so the
/// post, the look for a lost answer and the next page's address all use one.
/// The page never works it out from the file, which would check the file
/// against itself.
///
/// ## While it is sent
///
/// The fields are read-only, and Cancel stops the post, as leaving the page
/// does. A refusal and a post that got no answer both leave the link, the file
/// and the checksum as they were. [PluginAddBloc] says how a lost answer is
/// looked for.
///
/// How far an upload is shows in a bar and in words. A screen reader is told
/// as it starts, at half way, and once the server is checking the plugin.
class PluginAddScreen extends StatelessWidget {
  const PluginAddScreen({
    required this.remote,
    required this.picker,
    required this.onPosted,
    super.key,
  });

  static const Key sourceKey = Key('plugin_add.source');
  static const Key linkKey = Key('plugin_add.link');
  static const Key fileKey = Key('plugin_add.file');
  static const Key checksumKey = Key('plugin_add.checksum');
  static const Key progressKey = Key('plugin_add.progress');
  static const Key milestoneKey = Key('plugin_add.milestone');
  static const Key submitKey = Key('plugin_add.submit');
  static const Key cancelKey = Key('plugin_add.cancel');
  static const Key checkKey = Key('plugin_add.check');

  final PluginArtifactRemoteDataSource remote;

  /// Null where the platform has none, which leaves only the link.
  final PluginArtifactPicker? picker;

  /// Opens the review of the posted plugin artifact. Called once this page is
  /// on top, and not at all once the user has left it.
  final void Function(BuildContext context, String sha256) onPosted;

  @override
  Widget build(BuildContext context) => BlocProvider<PluginAddBloc>(
    create: (_) => PluginAddBloc(remote: remote, picker: picker),
    child: BgePage(
      title: Text(PluginsLocalizations.of(context).pluginAdd),
      child: _PluginAddForm(hasPicker: picker != null, onPosted: onPosted),
    ),
  );
}

enum _Source { link, file }

class _PluginAddForm extends StatefulWidget {
  const _PluginAddForm({required this.hasPicker, required this.onPosted});

  final bool hasPicker;
  final void Function(BuildContext context, String sha256) onPosted;

  @override
  State<_PluginAddForm> createState() => _PluginAddFormState();
}

class _PluginAddFormState extends State<_PluginAddForm> {
  static const String _link = 'link';
  static const String _file = 'file';
  static const String _checksum = 'checksum';

  static const int _maxLinkLength = 2048;
  static final RegExp _sha256 = RegExp(r'^[0-9a-fA-F]{64}$');

  /// The chosen file's name. Not a field, but a control all the same: with
  /// the button's focus node on it, a rejected submit finds the button in
  /// reading order, as it finds a field.
  late final FormControl<String> _fileControl = FormControl<String>(
    validators: [Validators.required],
    disabled: true,
  );

  late final FormGroup _form = FormGroup({
    _link: FormControl<String>(validators: [Validators.delegate(_checkLink)]),
    _file: _fileControl,
    _checksum: FormControl<String>(
      validators: [Validators.delegate(_checkChecksum)],
    ),
  });

  final FocusNode _fileButton = FocusNode(debugLabel: 'plugin file');
  late final FocusController _fileFocus = FocusController(
    focusNode: _fileButton,
  );

  /// Round the submit, which has no node of its own to hand focus to.
  final FocusNode _submitArea = FocusNode(
    debugLabel: 'plugin add submit',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _cancel = FocusNode(debugLabel: 'plugin add cancel');
  final FocusNode _check = FocusNode(debugLabel: 'plugin add check');

  _Source _source = _Source.link;
  StreamSubscription<Object?>? _edits;

  static Map<String, dynamic>? _checkLink(AbstractControl<dynamic> control) {
    final link = _trimmed(control);
    if (link.isEmpty) return {ValidationMessage.required: true};
    if (link.length > _maxLinkLength) {
      return {ValidationMessage.maxLength: true};
    }
    final uri = Uri.tryParse(link);
    return uri != null &&
            (uri.isScheme('http') || uri.isScheme('https')) &&
            uri.host.isNotEmpty
        ? null
        : {ValidationMessage.pattern: true};
  }

  static Map<String, dynamic>? _checkChecksum(
    AbstractControl<dynamic> control,
  ) {
    final checksum = _trimmed(control);
    if (checksum.isEmpty) return {ValidationMessage.required: true};
    return _sha256.hasMatch(checksum)
        ? null
        : {ValidationMessage.pattern: true};
  }

  static String _trimmed(AbstractControl<dynamic> control) =>
      switch (control.value) {
        final String text => text.trim(),
        _ => '',
      };

  @override
  void initState() {
    super.initState();
    _fileControl.registerFocusController(_fileFocus);
    // What was said of the last post is about the values it was sent with.
    _edits = _form.valueChanges.listen((_) {
      if (mounted) context.read<PluginAddBloc>().add(const PluginAddEdited());
    });
  }

  @override
  void dispose() {
    unawaited(_edits?.cancel());
    _fileControl.unregisterFocusController(_fileFocus);
    _form.dispose();
    _fileFocus.dispose();
    _fileButton.dispose();
    _submitArea.dispose();
    _cancel.dispose();
    _check.dispose();
    super.dispose();
  }

  void _setSource(_Source source) {
    setState(() => _source = source);
    final link = _form.control(_link);
    if (source == _Source.link) {
      link.markAsEnabled();
      _fileControl.markAsDisabled();
    } else {
      link.markAsDisabled();
      _fileControl.markAsEnabled();
    }
  }

  void _submit() {
    // A press that can't send marks nothing touched.
    if (BgeConnectivityScope.offlineOf(context)) return;
    if (!_form.valid) {
      _form.rejectSubmit();
      setState(() {});
      return;
    }
    context.read<PluginAddBloc>().add(
      PluginAddSubmitted(
        sha256: _trimmed(_form.control(_checksum)).toLowerCase(),
        url: _source == _Source.link ? _trimmed(_form.control(_link)) : null,
      ),
    );
  }

  void _onState(BuildContext context, PluginAddState state) {
    final name = state.file?.name;
    if (_fileControl.value != name) _fileControl.value = name;

    // Cancel and Check again leave with the state they are for. The submit is
    // always there.
    final leaving = _cancel.hasFocus
        ? _cancel
        : _check.hasFocus
        ? _check
        : null;
    if (leaving == null) return;
    handFocusOnAfterFrame(
      this.context,
      untouched: leaving,
      to: () => nodeTakesFocus(leaving)
          ? null
          : _submitArea.traversalDescendants.firstOrNull,
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<PluginAddBloc, PluginAddState>(
        listener: _onState,
        builder: (context, state) {
          final l10n = PluginsLocalizations.of(context);
          final held = switch (state) {
            PluginAddSending() || PluginAddPosted() => true,
            PluginAddUnanswered(:final checking) => checking,
            PluginAddEditing() => false,
          };

          return ReactiveForm(
            formGroup: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.hasPicker) ...[
                  BgeFocusPark(
                    parkedLabel: l10n.pluginAddSourceParked,
                    child: SegmentedButton<_Source>(
                      key: PluginAddScreen.sourceKey,
                      segments: [
                        ButtonSegment(
                          value: _Source.link,
                          label: Text(l10n.pluginAddSourceLink),
                          icon: const Icon(Icons.link),
                        ),
                        ButtonSegment(
                          value: _Source.file,
                          label: Text(l10n.pluginAddSourceFile),
                          icon: const Icon(Icons.upload_file_outlined),
                        ),
                      ],
                      selected: {_source},
                      onSelectionChanged: held
                          ? null
                          : (selected) => _setSource(selected.single),
                    ),
                  ),
                  const BgeGap.lg(),
                ],
                if (_source == _Source.link)
                  BgeTextField(
                    key: PluginAddScreen.linkKey,
                    formControlName: _link,
                    label: l10n.pluginAddLinkLabel,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    readOnly: held,
                    validationMessages: {
                      ValidationMessage.required: (_) =>
                          l10n.pluginAddLinkRequired,
                      ValidationMessage.maxLength: (_) =>
                          l10n.pluginAddLinkTooLong,
                      ValidationMessage.pattern: (_) =>
                          l10n.pluginAddLinkInvalid,
                    },
                  )
                else
                  _FileRow(
                    state: state,
                    node: _fileButton,
                    missing: _fileControl.invalid && _fileControl.touched,
                    onChoose: held
                        ? null
                        : () => context.read<PluginAddBloc>().add(
                            const PluginAddFileRequested(),
                          ),
                  ),
                const BgeGap.md(),
                BgeTextField(
                  key: PluginAddScreen.checksumKey,
                  formControlName: _checksum,
                  label: l10n.pluginAddChecksumLabel,
                  helper: l10n.pluginAddChecksumNote,
                  autocorrect: false,
                  enableSuggestions: false,
                  readOnly: held,
                  textInputAction: TextInputAction.done,
                  onSubmitted: held ? null : _submit,
                  validationMessages: {
                    ValidationMessage.required: (_) =>
                        l10n.pluginAddChecksumRequired,
                    ValidationMessage.pattern: (_) =>
                        l10n.pluginAddChecksumInvalid,
                  },
                ),
                const BgeGap.lg(),
                BgeFormActions(
                  failure: _failure(l10n, state),
                  action: _actions(context, state, held: held),
                ),
                if (state case PluginAddPosted(:final sha256))
                  LeaveWhenCurrent(
                    onLeave: (context) => widget.onPosted(context, sha256),
                  ),
              ],
            ),
          );
        },
      );

  BgeFormFailure? _failure(PluginsLocalizations l10n, PluginAddState state) {
    final (title, message) = switch (state) {
      PluginAddUnanswered(:final lastLook) => (
        null,
        switch (lastLook) {
          PluginAddLook.none => l10n.pluginAddUnanswered,
          PluginAddLook.notThere => l10n.pluginAddNotThereYet,
          PluginAddLook.noAnswer => l10n.pluginAddStillUnanswered,
        },
      ),
      PluginAddEditing(:final failure?) => (
        l10n.pluginAddFailedTitle,
        switch (failure) {
          PluginAddRefused(:final refusal) => pluginRefusalCopy(l10n, refusal),
          PluginAddForbidden() => l10n.pluginAddForbidden,
          PluginAddUnreadable() => l10n.pluginAddFileUnreadable,
          PluginAddFailed() => l10n.pluginAddFailedBody,
        },
      ),
      _ => (null, null),
    };
    return message == null
        ? null
        : BgeFormFailure(
            // A new banner for each look the user asks for: a live region
            // speaks only when it appears or changes.
            key: ValueKey<int>(switch (state) {
              PluginAddUnanswered(:final looks) => looks,
              _ => 0,
            }),
            title: title,
            message: message,
          );
  }

  /// The submit, always in one place, with what the state adds round it: how
  /// a post is going and its Cancel, or Check again for one with no answer.
  Widget _actions(
    BuildContext context,
    PluginAddState state, {
    required bool held,
  }) {
    final l10n = PluginsLocalizations.of(context);
    final bloc = context.read<PluginAddBloc>();
    final offline = BgeConnectivityScope.offlineOf(context);
    final sending = state is PluginAddSending || state is PluginAddPosted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (state is PluginAddSending) ...[
          _Progress(state: state),
          const BgeGap.md(),
        ],
        if (state is PluginAddUnanswered) ...[
          BgeOnlineOnly(
            key: const ValueKey('check'),
            child: BgeInertButton(
              inert: state.checking,
              label: state.checking
                  ? l10n.pluginAddChecking
                  : l10n.pluginAddCheckAgain,
              focusNode: _check,
              onPressed: offline
                  ? null
                  : () => bloc.add(const PluginAddCheckRequested()),
              builder: (context, focusNode, onPressed) => OutlinedButton.icon(
                key: PluginAddScreen.checkKey,
                focusNode: focusNode,
                onPressed: onPressed,
                style: state.checking
                    ? BgeInertButton.heldStyle(context, muted: false)
                    : null,
                icon: state.checking
                    ? const BgeSpinner()
                    : const Icon(Icons.refresh),
                label: Text(
                  state.checking
                      ? l10n.pluginAddChecking
                      : l10n.pluginAddCheckAgain,
                ),
              ),
            ),
          ),
          const BgeGap.sm(),
        ],
        Focus(
          key: const ValueKey('submit'),
          focusNode: _submitArea,
          includeSemantics: false,
          child: BgeOnlineOnly(
            enabled: !held,
            child: BgeSubmitButton(
              key: PluginAddScreen.submitKey,
              label: state is PluginAddUnanswered
                  ? l10n.pluginAddSendAgain
                  : l10n.pluginAddSubmit,
              progressLabel: l10n.pluginAddSubmitting,
              submitting: sending,
              onPressed: offline || held ? null : _submit,
            ),
          ),
        ),
        if (state is PluginAddSending) ...[
          const BgeGap.sm(),
          TextButton(
            key: PluginAddScreen.cancelKey,
            focusNode: _cancel,
            onPressed: () => bloc.add(const PluginAddCancelled()),
            child: Text(l10n.pluginCancel),
          ),
        ],
      ],
    );
  }
}

/// The chosen file, what was wrong with the last one, and the button that
/// chooses.
class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.state,
    required this.node,
    required this.missing,
    required this.onChoose,
  });

  final PluginAddState state;
  final FocusNode node;

  /// Whether the form was sent without a file.
  final bool missing;

  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final theme = Theme.of(context);
    final file = state.file;
    final problem = switch (state.fileProblem) {
      PluginAddFileTooLarge(:final length) => l10n.pluginAddFileTooLarge(
        pluginFileSize(l10n, length),
      ),
      PluginAddFileUnreadable() => l10n.pluginAddFileUnreadable,
      null => missing ? l10n.pluginAddFileRequired : null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (file != null) ...[
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(
              l10n.pluginAddFileChosen(
                file.name,
                pluginFileSize(l10n, file.length),
              ),
            ),
          ),
          const BgeGap.sm(),
        ],
        MergeSemantics(
          key: const ValueKey('choose'),
          // Says disabled on the merged node itself, as `BgeOnlineOnly` does.
          child: Semantics(
            enabled: onChoose == null ? false : null,
            child: BgeFocusPark(
              child: OutlinedButton.icon(
                key: PluginAddScreen.fileKey,
                focusNode: node,
                onPressed: onChoose,
                icon: const Icon(Icons.folder_open_outlined),
                label: Text(
                  file == null
                      ? l10n.pluginAddChooseFile
                      : l10n.pluginAddChooseAnother,
                ),
              ),
            ),
          ),
        ),
        if (problem != null) ...[
          const BgeGap.xs(),
          // Not a field, so it has no field's error line.
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(
              problem,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// How a post is going: a bar and the words for it.
///
/// The words change with every percent, which a live region would read out
/// one after the other. So a node of its own, with no text on screen, says
/// only the start, half way and the change to checking.
class _Progress extends StatelessWidget {
  const _Progress({required this.state});

  final PluginAddSending state;

  @override
  Widget build(BuildContext context) {
    final l10n = PluginsLocalizations.of(context);
    final progress = state.progress;
    final checking = progress == 1;
    String percent(double value) =>
        l10n.pluginAddUploadingPercent('${(value * 100).round()}');

    final (words, milestone) = switch (progress) {
      _ when !state.upload => (
        l10n.pluginAddDownloading,
        l10n.pluginAddDownloading,
      ),
      null => (l10n.pluginAddUploading, l10n.pluginAddUploading),
      1 => (l10n.pluginAddCheckingPlugin, l10n.pluginAddCheckingPlugin),
      _ => (percent(progress), percent(progress < 0.5 ? 0 : 0.5)),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          key: PluginAddScreen.milestoneKey,
          container: true,
          liveRegion: true,
          label: milestone,
          child: ExcludeSemantics(child: Text(words)),
        ),
        const BgeGap.sm(),
        LinearProgressIndicator(
          key: PluginAddScreen.progressKey,
          // Nothing measures a check or a download.
          value: checking ? null : progress,
          // The bar says its own percentage.
          semanticsLabel: progress == null || checking
              ? words
              : l10n.pluginAddUploading,
        ),
      ],
    );
  }
}
