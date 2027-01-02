import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/access/read_allowed_since.dart';
import 'package:plugins/src/detail/plugin_detail_event.dart';
import 'package:plugins/src/detail/plugin_detail_state.dart';

/// What is known of whether a plugin has settings.
enum _Settings { unread, none, present }

/// Drives a plugin's page (#238): the plugin, its Server switch, and a server
/// admin's choice of execution mode (#1267).
///
/// Nothing is cached. The plugin is read whenever the screen opens, whenever
/// it comes back into view, and after every change.
///
/// ## A change
///
/// One goes at a time, a switch or a choice of mode, and is busy until the
/// plugin has been read back, so a second press sends nothing. A read the
/// screen asks for meanwhile is left out, and one already out is dropped, as
/// the server may have answered it before it made the change: the read after
/// the change stands for both.
///
/// The banner reports what that read says, whether the change answered or its
/// answer was lost, because a lost answer may have applied. A refusal for the
/// user's role is reported as one, and asks `access` again; so is a choice of
/// a mode the plugin's kind can't run in. A 404 or a 410 is the server's last
/// word: [PluginDetailGone], and nothing is read. If the read after a change
/// fails, the report waits for the read that brings the plugin back. A later
/// read that finds the plugin other than a report says takes the report down,
/// so that the banner never contradicts the page.
///
/// ## Settings
///
/// For a caller who manages plugins, the settings are read beside the plugin,
/// only to know whether the installed version has any (#1241). A failed read
/// offers them anyway, as their own page says what is wrong. While access is
/// unknown they are left unread, and read once it allows.
///
/// ## Access
///
/// The switch and the choice of mode are offered while the caller manages
/// every plugin, as the server answers it (#456): a key scoped to some plugins
/// can't use them. A refused
/// read is [PluginDetailDenied], which reads again once a changed answer
/// allows read. A read that succeeds while the answer is still unknown asks
/// `access` again, because the server has just answered this caller.
///
/// A null `access` is a composition with no session to ask. The plugin still
/// shows, and nothing is offered.
class PluginDetailBloc extends Bloc<PluginDetailEvent, PluginDetailState> {
  PluginDetailBloc({
    required this._remote,
    required this._slug,
    CallerAccessRepository? access,
    this._units,
    BgeLogger? logger,
  }) : _access = access,
       _logger = logger ?? BgeLogger('bge.plugins.detail'),
       super(const PluginDetailLoading()) {
    on<PluginDetailLoadRequested>(_onLoadRequested);
    on<PluginDetailSwitchRequested>(_onSwitchRequested);
    on<PluginDetailModeRequested>(_onModeRequested);
    on<PluginDetailOutcomeDismissed>(_onOutcomeDismissed);
    on<PluginDetailAccessChanged>(_onAccessChanged);
    _accessChanges = access?.changes.listen((_) {
      if (!isClosed) add(const PluginDetailAccessChanged());
    });
  }

  final PluginRemoteDataSource _remote;
  final String _slug;
  final CallerAccessRepository? _access;

  /// Null where there is no settings page to open.
  final PluginUnitRemoteDataSource? _units;
  final BgeLogger _logger;
  StreamSubscription<CallerAccess>? _accessChanges;

  /// The plugin on screen, as the server last answered it. Null until a read
  /// succeeds, and again after one fails, is refused or finds it gone.
  InstalledPlugin? _plugin;

  /// The change in flight, until the plugin has been read back.
  PluginDetailWrite? _writing;
  PluginDetailOutcome? _outcome;

  /// The choice of mode the last read had when a report of one was made, which
  /// that report speaks of.
  PluginExecutionMode? _reportedMode;
  int _answers = 0;

  /// What to report once the plugin is read after a change. Null with no
  /// report owed.
  PluginDetailOutcome Function(InstalledPlugin read)? _report;

  _Settings _settings = _Settings.unread;

  /// The plugin artifact [_settings] was read of, by its checksum. Another one
  /// may declare others.
  String? _settingsOf;

  /// Which read of the settings is the latest.
  int _settingsSequence = 0;

  /// Which read is the latest. An older one that answers late is dropped.
  int _readSequence = 0;

  bool get _mayManage =>
      _access?.current.extentOf(ResourceType.plugin, AccessAction.manage) ==
      AccessExtent.all;

  Future<void> _onLoadRequested(
    PluginDetailLoadRequested event,
    Emitter<PluginDetailState> emit,
  ) async {
    // The change in flight reads when it is done.
    if (_writing != null) return;
    await _read(emit);
  }

  Future<void> _onSwitchRequested(
    PluginDetailSwitchRequested event,
    Emitter<PluginDetailState> emit,
  ) async {
    final plugin = _plugin;
    if (plugin == null ||
        _writing != null ||
        !_mayManage ||
        plugin.enabled == event.on) {
      return;
    }
    await _change(
      PluginDetailWrite.serverSwitch,
      () => _remote.setEnabled(_slug, enabled: event.on),
      report: (read) => switch ((event.on, read.enabled)) {
        (true, true) => PluginDetailOutcome.switchedOn,
        (false, false) => PluginDetailOutcome.switchedOff,
        (true, false) => PluginDetailOutcome.stayedOff,
        (false, true) => PluginDetailOutcome.stayedOn,
      },
      emit: emit,
    );
  }

  Future<void> _onModeRequested(
    PluginDetailModeRequested event,
    Emitter<PluginDetailState> emit,
  ) async {
    final plugin = _plugin;
    final mode = event.mode;
    if (plugin == null ||
        _writing != null ||
        !_mayManage ||
        mode == PluginExecutionMode.unknown ||
        plugin.overrideMode == mode) {
      return;
    }
    await _change(
      PluginDetailWrite.executionMode,
      () => _remote.setExecutionMode(_slug, mode),
      report: (read) => read.overrideMode == mode
          ? PluginDetailOutcome.modeChanged
          : PluginDetailOutcome.modeKept,
      emit: emit,
    );
  }

  /// Sends one change and settles what it answered, as [PluginDetailBloc]
  /// says under A change. [report] words the plugin read back.
  Future<void> _change(
    PluginDetailWrite write,
    Future<void> Function() send, {
    required PluginDetailOutcome Function(InstalledPlugin read) report,
    required Emitter<PluginDetailState> emit,
  }) async {
    _writing = write;
    _readSequence++;
    _emitReady(emit);
    try {
      await send();
      _report = report;
    } on PluginForbiddenException {
      unawaited(_access?.refresh());
      _report = null;
      _answer(PluginDetailOutcome.refused);
    } on PluginNotFoundException {
      if (!isClosed) _gone(emit);
      return;
    } on PluginUninstalledException {
      if (!isClosed) _gone(emit);
      return;
    } on Object catch (error, stackTrace) {
      if (error case PluginRefusedException(
        refusal: PluginRefusal(
          code: PluginRefusalCode.executionModeUnsupported,
        ),
      )) {
        _report = null;
        _answer(PluginDetailOutcome.modeUnsupported);
      } else {
        _logger.warn(
          'Plugin change failed',
          error: error,
          stackTrace: stackTrace,
        );
        _report = report;
      }
    }
    if (!isClosed) await _read(emit);
  }

  /// Reads the plugin and shows what came of it, which ends a change that was
  /// waiting for it.
  Future<void> _read(Emitter<PluginDetailState> emit) async {
    final read = ++_readSequence;
    final sentUnder = _access?.current;
    if (_plugin == null) emit(const PluginDetailLoading());
    try {
      final plugin = await _remote.fetchOne(_slug);
      if (read != _readSequence || isClosed) return;
      _writing = null;
      _plugin = plugin;
      if (_report case final report?) {
        _report = null;
        _reportedMode = plugin.overrideMode;
        _answer(report(plugin));
      } else if (_contradicts(_outcome, plugin)) {
        _outcome = null;
      }
      _emitReady(emit);
      if (_access?.current.isKnown == false) unawaited(_access?.refresh());
      await _readSettings(emit);
    } on PluginForbiddenException {
      unawaited(_access?.refresh());
      if (read != _readSequence || isClosed) return;
      _writing = null;
      _plugin = null;
      _report = null;
      emit(const PluginDetailDenied());
      if (readAllowedSince(_access, sentUnder)) {
        add(const PluginDetailLoadRequested());
      }
    } on PluginNotFoundException {
      if (read != _readSequence || isClosed) return;
      _gone(emit);
    } on PluginUninstalledException {
      if (read != _readSequence || isClosed) return;
      _gone(emit);
    } on Object catch (error, stackTrace) {
      if (read != _readSequence || isClosed) return;
      _logger.warn('Plugin read failed', error: error, stackTrace: stackTrace);
      _writing = null;
      _plugin = null;
      emit(const PluginDetailFailed());
    }
  }

  /// Reads whether the plugin has settings, for a caller who manages plugins,
  /// and shows what came of it.
  Future<void> _readSettings(Emitter<PluginDetailState> emit) async {
    final units = _units;
    if (units == null || !_mayManage) return;
    final read = ++_settingsSequence;
    final artifact = _plugin?.provenance.sha256;
    try {
      final settings = await units.fetchSettings(
        const PluginServerUnit(),
        _slug,
      );
      if (read != _settingsSequence || isClosed) return;
      _settings = settings == null ? _Settings.none : _Settings.present;
      _settingsOf = artifact;
    } on Object catch (error, stackTrace) {
      if (read != _settingsSequence || isClosed) return;
      if (error is PluginForbiddenException) unawaited(_access?.refresh());
      _logger.warn(
        'Plugin settings read failed',
        error: error,
        stackTrace: stackTrace,
      );
      // The last answer stands for the plugin artifact it was about. With none,
      // there may be some.
      if (_settings == _Settings.unread || _settingsOf != artifact) {
        _settings = _Settings.present;
        _settingsOf = artifact;
      }
    }
    _emitReady(emit);
  }

  /// Whether [outcome] says the plugin stands other than [plugin] has it, as
  /// after someone else has changed it since.
  bool _contradicts(
    PluginDetailOutcome? outcome,
    InstalledPlugin plugin,
  ) => switch (outcome) {
    PluginDetailOutcome.switchedOn ||
    PluginDetailOutcome.stayedOn => !plugin.enabled,
    PluginDetailOutcome.switchedOff ||
    PluginDetailOutcome.stayedOff => plugin.enabled,
    PluginDetailOutcome.modeChanged ||
    PluginDetailOutcome.modeKept => plugin.overrideMode != _reportedMode,
    PluginDetailOutcome.modeUnsupported ||
    PluginDetailOutcome.refused ||
    null => false,
  };

  void _gone(Emitter<PluginDetailState> emit) {
    _writing = null;
    _plugin = null;
    _report = null;
    _outcome = null;
    emit(const PluginDetailGone());
  }

  void _answer(PluginDetailOutcome outcome) {
    _outcome = outcome;
    _answers++;
  }

  void _onOutcomeDismissed(
    PluginDetailOutcomeDismissed event,
    Emitter<PluginDetailState> emit,
  ) {
    _outcome = null;
    _emitReady(emit);
  }

  Future<void> _onAccessChanged(
    PluginDetailAccessChanged event,
    Emitter<PluginDetailState> emit,
  ) async {
    // A refused read tries again: see Access in the class doc.
    if (state is PluginDetailDenied &&
        (_access?.current.allows(ResourceType.plugin, AccessAction.read) ??
            false)) {
      add(const PluginDetailLoadRequested());
      return;
    }
    _emitReady(emit);
    // The plugin may have been read before access said the caller manages it.
    if (_plugin != null && _settings == _Settings.unread) {
      await _readSettings(emit);
    }
  }

  /// Shows the plugin, when there is one to show, with what the caller's
  /// access allows now.
  void _emitReady(Emitter<PluginDetailState> emit) {
    final plugin = _plugin;
    if (plugin == null) return;
    emit(
      PluginDetailReady(
        plugin: plugin,
        mayManage: _mayManage,
        offersSettings: _mayManage && _settings == _Settings.present,
        writing: _writing,
        outcome: _outcome,
        answers: _answers,
      ),
    );
  }

  @override
  Future<void> close() {
    // Not awaited first, so that the bloc reads as closed from the turn this
    // starts in: an answer that lands then changes nothing.
    unawaited(_accessChanges?.cancel());
    return super.close();
  }
}
