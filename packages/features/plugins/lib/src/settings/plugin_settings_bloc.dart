import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/settings/plugin_settings_event.dart';
import 'package:plugins/src/settings/plugin_settings_state.dart';

/// Drives a plugin's settings page (#1241): the settings, and their save.
///
/// Nothing is cached. The settings are read when the page opens and after a
/// save, and at no other time, so that a read never takes what was typed.
///
/// ## A save
///
/// One goes at a time. The settings are read back before it is reported, and
/// the form is built anew from that read. What was typed is carried into it
/// when the save did not apply, may not have, or met a plugin that had
/// changed. A save is never sent again by itself.
///
/// A lost answer may have applied, so it is settled by what the server then
/// holds. A secret can't be read back, so a lost answer to a save that sent
/// one stays unconfirmed.
///
/// ## An empty document
///
/// It reads the same whether it was saved or never was. A household or a user
/// comes here once the plugin is on, and its switch-on brought the settings,
/// so theirs counts as saved. The server's does once this page has saved it.
class PluginSettingsBloc
    extends Bloc<PluginSettingsEvent, PluginSettingsState> {
  /// The plugin is read after a save, for the restart it may ask for, where
  /// a client for it is given: a household's or a user's settings have none.
  PluginSettingsBloc({
    required this._remote,
    required this._unit,
    required this._slug,
    this._plugins,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.plugins.settings'),
       super(const PluginSettingsLoading()) {
    on<PluginSettingsLoadRequested>(_onLoadRequested);
    on<PluginSettingsSaveRequested>(_onSaveRequested);
    on<PluginSettingsEdited>(_onEdited);
  }

  static const DeepCollectionEquality _documents = DeepCollectionEquality();

  final PluginUnitRemoteDataSource _remote;
  final PluginUnit _unit;
  final String _slug;
  final PluginRemoteDataSource? _plugins;
  final BgeLogger _logger;

  /// Whether a first read, or a retry of one, is out.
  bool _loading = false;
  int _readings = 0;
  int _answers = 0;

  Future<void> _onLoadRequested(
    PluginSettingsLoadRequested event,
    Emitter<PluginSettingsState> emit,
  ) async {
    // A second read would land on a form being filled in, and replace it.
    if (_loading || state is PluginSettingsReady) return;
    _loading = true;
    emit(const PluginSettingsLoading());
    try {
      final settings = await _remote.fetchSettings(_unit, _slug);
      if (isClosed) return;
      emit(
        settings == null
            ? const PluginSettingsNone()
            : PluginSettingsReady(
                settings: settings,
                reading: ++_readings,
                documentSaved: _unit is! PluginServerUnit,
              ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      emit(_unreadable(error, stackTrace));
    } finally {
      _loading = false;
    }
  }

  /// The state for a first read that failed with [error].
  PluginSettingsState _unreadable(Object error, StackTrace stackTrace) {
    switch (error) {
      case PluginForbiddenException():
        return const PluginSettingsDenied();
      case PluginNotFoundException() || PluginUninstalledException():
        return const PluginSettingsGone();
      // Reading again changes none of these.
      case PluginRefusedException(
        refusal: PluginRefusal(
          code: final code &&
              (PluginRefusalCode.settingsUnusable ||
                  PluginRefusalCode.manifestUnreadable ||
                  PluginRefusalCode.unitScope),
        ),
      ):
        return PluginSettingsUnusable(code);
      default:
        _logger.warn(
          'Plugin settings read failed',
          error: error,
          stackTrace: stackTrace,
        );
        return const PluginSettingsFailed();
    }
  }

  Future<void> _onSaveRequested(
    PluginSettingsSaveRequested event,
    Emitter<PluginSettingsState> emit,
  ) async {
    final ready = state;
    if (ready is! PluginSettingsReady || ready.saving) return;
    final write = event.write;
    if (write.config == null && write.secrets.isEmpty) {
      _report(emit, ready, const PluginSettingsUnchanged());
      return;
    }
    emit(
      PluginSettingsReady(
        settings: ready.settings,
        reading: ready.reading,
        documentSaved: ready.documentSaved,
        keepsTyping: ready.keepsTyping,
        saving: true,
        answers: _answers,
      ),
    );
    try {
      await _remote.saveSettings(_unit, _slug, write);
    } on PluginForbiddenException {
      if (!isClosed) _report(emit, ready, const PluginSettingsForbidden());
      return;
    } on PluginNotFoundException {
      if (!isClosed) emit(const PluginSettingsGone());
      return;
    } on PluginUninstalledException {
      if (!isClosed) emit(const PluginSettingsGone());
      return;
    } on PluginRefusedException catch (error) {
      if (!isClosed) await _refused(emit, ready, error.refusal);
      return;
    } on PluginPermanentException catch (error, stackTrace) {
      _logger.warn(
        'Plugin settings save failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (!isClosed) _report(emit, ready, const PluginSettingsRejected());
      return;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Plugin settings save got no answer',
        error: error,
        stackTrace: stackTrace,
      );
      if (!isClosed) await _settle(emit, ready, write);
      return;
    }
    if (isClosed) return;
    final outcome = PluginSettingsSaved(restartRoles: await _restartRoles());
    if (isClosed) return;
    await _readBack(
      emit,
      ready,
      outcome: (_) => outcome,
      unread: outcome,
      applied: write,
      documentSaved: (_) => write.config != null,
    );
  }

  /// What [settings] are once [write] has applied, as far as is known without
  /// a read: which hosts a new document reaches is the server's to say.
  PluginSettings _after(PluginSettings settings, PluginSettingsWrite write) {
    final config = write.config;
    return settings.copyWith(
      config: config ?? settings.config,
      outboundHosts:
          config == null || _documents.equals(config, settings.config)
          ? settings.outboundHosts
          : null,
      secrets: [
        for (final secret in settings.secrets)
          if (write.secrets.containsKey(secret.name))
            secret.copyWith(
              isSet: write.secrets[secret.name] != null,
              updatedAt: null,
            )
          else
            secret,
      ],
    );
  }

  Future<void> _refused(
    Emitter<PluginSettingsState> emit,
    PluginSettingsReady ready,
    PluginRefusal refusal,
  ) async {
    final outcome = PluginSettingsRefused(refusal);
    switch (refusal.code) {
      // As on a read: saving again changes none of these.
      case PluginRefusalCode.settingsUnusable ||
          PluginRefusalCode.manifestUnreadable ||
          PluginRefusalCode.unitScope:
        emit(PluginSettingsUnusable(refusal.code));
      case PluginRefusalCode.settingsUndeclared:
        emit(const PluginSettingsNone());
      case PluginRefusalCode.pluginChanged:
        await _readBack(
          emit,
          ready,
          outcome: (_) => outcome,
          unread: outcome,
          keepsTyping: true,
        );
      case _:
        _report(emit, ready, outcome);
    }
  }

  /// Reports a save whose answer was lost from what the server holds now.
  Future<void> _settle(
    Emitter<PluginSettingsState> emit,
    PluginSettingsReady ready,
    PluginSettingsWrite write,
  ) async {
    final config = write.config;
    bool holds(PluginSettings read) =>
        config == null || _documents.equals(read.config, config);
    final restartRoles = await _restartRoles();
    if (isClosed) return;
    await _readBack(
      emit,
      ready,
      outcome: (read) => switch ((holds(read), write.secrets.isEmpty)) {
        (true, true) => PluginSettingsSaved(restartRoles: restartRoles),
        (true, false) => const PluginSettingsUnconfirmed(),
        (false, _) => const PluginSettingsNotSaved(),
      },
      unread: const PluginSettingsUnconfirmed(),
      documentSaved: (read) => config != null && holds(read),
    );
  }

  /// Reads the settings after a save, and reports what [outcome] makes of
  /// them, or [unread] when they can't be read: on the form as it stands, or on
  /// one of what [applied] sent, so that no secret in it is sent again. The
  /// new form keeps what was typed when [keepsTyping] says so, and by default
  /// unless the save is known to have applied. [documentSaved] says whether
  /// what was read is a document the save stored, and without it none was.
  Future<void> _readBack(
    Emitter<PluginSettingsState> emit,
    PluginSettingsReady ready, {
    required PluginSettingsOutcome Function(PluginSettings read) outcome,
    required PluginSettingsOutcome unread,
    PluginSettingsWrite? applied,
    bool Function(PluginSettings read)? documentSaved,
    bool? keepsTyping,
  }) async {
    final PluginSettings? settings;
    try {
      settings = await _remote.fetchSettings(_unit, _slug);
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      switch (_unreadable(error, stackTrace)) {
        case PluginSettingsFailed() when applied != null:
          emit(
            PluginSettingsReady(
              settings: _after(ready.settings, applied),
              reading: ++_readings,
              documentSaved: ready.documentSaved || applied.config != null,
              outcome: unread,
              answers: ++_answers,
            ),
          );
        case PluginSettingsFailed():
          _report(emit, ready, unread);
        case final state:
          emit(state);
      }
      return;
    }
    if (isClosed) return;
    if (settings == null) {
      emit(const PluginSettingsNone());
      return;
    }
    final report = outcome(settings);
    emit(
      PluginSettingsReady(
        settings: settings,
        reading: ++_readings,
        documentSaved:
            ready.documentSaved || (documentSaved?.call(settings) ?? false),
        keepsTyping: keepsTyping ?? report is! PluginSettingsSaved,
        outcome: report,
        answers: ++_answers,
      ),
    );
  }

  /// Ends a save on the form that sent it.
  void _report(
    Emitter<PluginSettingsState> emit,
    PluginSettingsReady ready,
    PluginSettingsOutcome outcome,
  ) => emit(
    PluginSettingsReady(
      settings: ready.settings,
      reading: ready.reading,
      documentSaved: ready.documentSaved,
      keepsTyping: ready.keepsTyping,
      outcome: outcome,
      answers: ++_answers,
    ),
  );

  /// The processes the plugin now waits to be restarted, or null with none or
  /// nothing to read them from. A failed read says nothing of a restart.
  Future<List<PluginProcessRole>?> _restartRoles() async {
    final plugins = _plugins;
    if (plugins == null) return null;
    try {
      final plugin = await plugins.fetchOne(_slug);
      return plugin.restartRequired ? plugin.restartProcessRoles : null;
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Plugin read after a save failed',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  void _onEdited(
    PluginSettingsEdited event,
    Emitter<PluginSettingsState> emit,
  ) {
    final ready = state;
    if (ready is! PluginSettingsReady ||
        ready.saving ||
        ready.outcome == null) {
      return;
    }
    emit(
      PluginSettingsReady(
        settings: ready.settings,
        reading: ready.reading,
        documentSaved: ready.documentSaved,
        keepsTyping: ready.keepsTyping,
        answers: _answers,
      ),
    );
  }
}
