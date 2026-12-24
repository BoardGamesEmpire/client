import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/access/read_allowed_since.dart';
import 'package:plugins/src/list/plugin_list_event.dart';
import 'package:plugins/src/list/plugin_list_state.dart';

/// A bound on how many pages one read of the plugin list follows.
///
/// A server has few plugins, so a real list is one page; this only stops a
/// server that always says `hasMore` from looping forever. Reaching it is a
/// failed read, not a partial list.
const int pluginListMaxPages = 50;

/// Drives the plugin list (#238): the server's plugins, and whether the caller
/// may add one.
///
/// Nothing is cached. The list is read whenever the screen opens, whenever it
/// comes back into view and whenever the filter changes. Of two overlapping
/// reads, the one asked for last wins, whichever answers first. A read over
/// rows already shown keeps them while it is out; a new filter drops them,
/// because they answer a different question.
///
/// ## Access
///
/// Adding is offered while the caller manages every plugin, as the server
/// answers it (#456): a key scoped to some plugins can't add one. A refused
/// read is [PluginListDenied], which asks `access` again, and reads again once
/// a changed answer allows read. A read that succeeds while the answer is
/// still unknown asks again too, because the server has just answered this
/// caller.
///
/// A null `access` is a composition with no session to ask. The rows still
/// show, and nothing is offered.
class PluginListBloc extends Bloc<PluginListEvent, PluginListState> {
  PluginListBloc({
    required this._remote,
    CallerAccessRepository? access,
    BgeLogger? logger,
  }) : _access = access,
       _logger = logger ?? BgeLogger('bge.plugins.list'),
       super(const PluginListLoading()) {
    on<PluginListLoadRequested>(_onLoadRequested);
    on<PluginListUninstalledFilterChanged>(_onFilterChanged);
    on<PluginListAccessChanged>(_onAccessChanged);
    _accessChanges = access?.changes.listen((_) {
      if (!isClosed) add(const PluginListAccessChanged());
    });
  }

  final PluginRemoteDataSource _remote;
  final CallerAccessRepository? _access;
  final BgeLogger _logger;
  StreamSubscription<CallerAccess>? _accessChanges;

  /// The rows on screen. Null until a read succeeds, and again after one fails
  /// or is refused.
  List<InstalledPlugin>? _rows;

  bool _includeUninstalled = false;

  /// Which read is the latest. An older one that answers late is dropped.
  int _readSequence = 0;

  bool get _mayAdd =>
      _access?.current.extentOf(ResourceType.plugin, AccessAction.manage) ==
      AccessExtent.all;

  Future<void> _onLoadRequested(
    PluginListLoadRequested event,
    Emitter<PluginListState> emit,
  ) async {
    final read = ++_readSequence;
    final includeUninstalled = _includeUninstalled;
    final sentUnder = _access?.current;
    if (_rows == null) {
      emit(PluginListLoading(includeUninstalled: includeUninstalled));
    }
    try {
      final rows = <InstalledPlugin>[];
      var whole = false;
      for (var page = 1; page <= pluginListMaxPages && !whole; page++) {
        final result = await _remote.fetchPage(
          page: page,
          includeUninstalled: includeUninstalled,
        );
        if (read != _readSequence || isClosed) return;
        rows.addAll(result.items);
        whole = !result.meta.hasMore;
      }
      if (!whole) {
        throw StateError(
          'the list still had more after $pluginListMaxPages pages',
        );
      }
      _rows = rows;
      _emitReady(emit);
      if (_access?.current.isKnown == false) unawaited(_access?.refresh());
    } on PluginForbiddenException {
      unawaited(_access?.refresh());
      if (read != _readSequence || isClosed) return;
      _rows = null;
      emit(PluginListDenied(includeUninstalled: includeUninstalled));
      if (readAllowedSince(_access, sentUnder)) {
        add(const PluginListLoadRequested());
      }
    } on Object catch (error, stackTrace) {
      if (read != _readSequence || isClosed) return;
      _logger.warn(
        'Plugin list read failed',
        error: error,
        stackTrace: stackTrace,
      );
      _rows = null;
      emit(PluginListFailed(includeUninstalled: includeUninstalled));
    }
  }

  void _onFilterChanged(
    PluginListUninstalledFilterChanged event,
    Emitter<PluginListState> emit,
  ) {
    if (event.shown == _includeUninstalled) return;
    _includeUninstalled = event.shown;
    _rows = null;
    add(const PluginListLoadRequested());
  }

  void _onAccessChanged(
    PluginListAccessChanged event,
    Emitter<PluginListState> emit,
  ) {
    // A refused read tries again: see Access in the class doc.
    if (state is PluginListDenied &&
        (_access?.current.allows(ResourceType.plugin, AccessAction.read) ??
            false)) {
      add(const PluginListLoadRequested());
      return;
    }
    _emitReady(emit);
  }

  /// Shows the rows, when there are rows to show, with what the caller's
  /// access allows now.
  void _emitReady(Emitter<PluginListState> emit) {
    final rows = _rows;
    if (rows == null) return;
    emit(
      PluginListReady(
        plugins: rows,
        mayAdd: _mayAdd,
        includeUninstalled: _includeUninstalled,
      ),
    );
  }

  @override
  Future<void> close() {
    // Not awaited first, so that the bloc reads as closed from the turn this
    // starts in: a read that lands then changes nothing.
    unawaited(_accessChanges?.cancel());
    return super.close();
  }
}
