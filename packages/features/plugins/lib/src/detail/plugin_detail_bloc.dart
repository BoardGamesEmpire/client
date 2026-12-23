import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/access/read_allowed_since.dart';
import 'package:plugins/src/detail/plugin_detail_event.dart';
import 'package:plugins/src/detail/plugin_detail_state.dart';

/// Drives a plugin's page (#238): the plugin, and its Server switch.
///
/// Nothing is cached. The plugin is read whenever the screen opens, whenever
/// it comes back into view, and after every change.
///
/// ## A change
///
/// One goes at a time, and is busy until the plugin has been read back, so a
/// second press sends nothing. A read the screen asks for meanwhile is left
/// out, and one already out is dropped, as the server may have answered it
/// before it made the change: the read after the change stands for both.
///
/// The banner reports what that read says, whether the change answered or its
/// answer was lost, because a lost answer may have applied. A refusal is
/// reported as one, and asks `access` again. A 404 or a 410 is the server's
/// last word: [PluginDetailGone], and nothing is read. If the read after a
/// change fails, the report waits for the read that brings the plugin back. A
/// later read that finds the switch other than a report says takes the report
/// down, so that the banner never contradicts the page.
///
/// ## Access
///
/// The switch is offered while the caller manages every plugin, as the server
/// answers it (#456): a key scoped to some plugins can't use it. A refused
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
    BgeLogger? logger,
  }) : _access = access,
       _logger = logger ?? BgeLogger('bge.plugins.detail'),
       super(const PluginDetailLoading()) {
    on<PluginDetailLoadRequested>(_onLoadRequested);
    on<PluginDetailSwitchRequested>(_onSwitchRequested);
    on<PluginDetailOutcomeDismissed>(_onOutcomeDismissed);
    on<PluginDetailAccessChanged>(_onAccessChanged);
    _accessChanges = access?.changes.listen((_) {
      if (!isClosed) add(const PluginDetailAccessChanged());
    });
  }

  final PluginRemoteDataSource _remote;
  final String _slug;
  final CallerAccessRepository? _access;
  final BgeLogger _logger;
  StreamSubscription<CallerAccess>? _accessChanges;

  /// The plugin on screen, as the server last answered it. Null until a read
  /// succeeds, and again after one fails, is refused or finds it gone.
  InstalledPlugin? _plugin;

  bool _busy = false;
  PluginDetailOutcome? _outcome;
  int _answers = 0;

  /// What to report once the plugin is read after a change. Null with no
  /// report owed.
  PluginDetailOutcome Function(InstalledPlugin read)? _report;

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
    if (_busy) return;
    await _read(emit);
  }

  Future<void> _onSwitchRequested(
    PluginDetailSwitchRequested event,
    Emitter<PluginDetailState> emit,
  ) async {
    final plugin = _plugin;
    if (plugin == null || _busy || !_mayManage || plugin.enabled == event.on) {
      return;
    }
    await _change(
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

  /// Sends one change and settles what it answered, as [PluginDetailBloc]
  /// says under A change. [report] words the plugin read back.
  Future<void> _change(
    Future<void> Function() send, {
    required PluginDetailOutcome Function(InstalledPlugin read) report,
    required Emitter<PluginDetailState> emit,
  }) async {
    _busy = true;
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
      _logger.warn(
        'Plugin change failed',
        error: error,
        stackTrace: stackTrace,
      );
      _report = report;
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
      _busy = false;
      _plugin = plugin;
      if (_report case final report?) {
        _report = null;
        _answer(report(plugin));
      } else if (_contradicts(_outcome, plugin)) {
        _outcome = null;
      }
      _emitReady(emit);
      if (_access?.current.isKnown == false) unawaited(_access?.refresh());
    } on PluginForbiddenException {
      unawaited(_access?.refresh());
      if (read != _readSequence || isClosed) return;
      _busy = false;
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
      _busy = false;
      _plugin = null;
      emit(const PluginDetailFailed());
    }
  }

  /// Whether [outcome] says the switch stands other than [plugin] has it, as
  /// after someone else has turned it since.
  static bool _contradicts(
    PluginDetailOutcome? outcome,
    InstalledPlugin plugin,
  ) => switch (outcome) {
    PluginDetailOutcome.switchedOn ||
    PluginDetailOutcome.stayedOn => !plugin.enabled,
    PluginDetailOutcome.switchedOff ||
    PluginDetailOutcome.stayedOff => plugin.enabled,
    PluginDetailOutcome.refused || null => false,
  };

  void _gone(Emitter<PluginDetailState> emit) {
    _busy = false;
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

  void _onAccessChanged(
    PluginDetailAccessChanged event,
    Emitter<PluginDetailState> emit,
  ) {
    // A refused read tries again: see Access in the class doc.
    if (state is PluginDetailDenied &&
        (_access?.current.allows(ResourceType.plugin, AccessAction.read) ??
            false)) {
      add(const PluginDetailLoadRequested());
      return;
    }
    _emitReady(emit);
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
        busy: _busy,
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
