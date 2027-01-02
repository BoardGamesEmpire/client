import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:plugins/src/access/read_every_page.dart';
import 'package:plugins/src/units/plugin_unit_list_event.dart';
import 'package:plugins/src/units/plugin_unit_list_state.dart';

/// Drives the list of the plugins a household or the signed-in user can switch
/// on (#801).
///
/// Nothing is cached. The list is read whole whenever the screen opens and
/// whenever it comes back into view, and the filter narrows what was read. Of
/// two overlapping reads, the one asked for last wins. A read over rows already
/// shown keeps them while it is out.
///
/// The server lists every plugin it has for a user, and most ask nothing of
/// one, so a user's list keeps only the ones that concern them.
class PluginUnitListBloc
    extends Bloc<PluginUnitListEvent, PluginUnitListState> {
  PluginUnitListBloc({
    required this._remote,
    required this._unit,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.plugins.units.list'),
       super(const PluginUnitListLoading()) {
    on<PluginUnitListLoadRequested>(_onLoadRequested);
    on<PluginUnitListFilterChanged>(_onFilterChanged);
  }

  final PluginUnitRemoteDataSource _remote;
  final PluginUnit _unit;
  final BgeLogger _logger;

  /// Which read is the latest. An older one that answers late is dropped.
  int _readSequence = 0;

  Future<void> _onLoadRequested(
    PluginUnitListLoadRequested event,
    Emitter<PluginUnitListState> emit,
  ) async {
    final read = ++_readSequence;
    bool dropped() => read != _readSequence || isClosed;
    if (state is! PluginUnitListReady) {
      emit(PluginUnitListLoading(filter: state.filter));
    }
    try {
      final rows = await readEveryPage(
        (page) => _remote.fetchPage(_unit, page: page),
        dropped: dropped,
      );
      if (rows == null) return;
      emit(
        PluginUnitListReady(
          plugins: [
            for (final row in rows)
              if (_unit is! PluginUserUnit || row.concernsUser) row,
          ]..sort(_byLabel),
          filter: state.filter,
        ),
      );
    } on PluginForbiddenException {
      if (dropped()) return;
      emit(PluginUnitListDenied(filter: state.filter));
    } on Object catch (error, stackTrace) {
      if (dropped()) return;
      _logger.warn(
        'Plugin unit list read failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(PluginUnitListFailed(filter: state.filter));
    }
  }

  void _onFilterChanged(
    PluginUnitListFilterChanged event,
    Emitter<PluginUnitListState> emit,
  ) {
    final filter = event.filter;
    emit(switch (state) {
      PluginUnitListLoading() => PluginUnitListLoading(filter: filter),
      PluginUnitListDenied() => PluginUnitListDenied(filter: filter),
      PluginUnitListFailed() => PluginUnitListFailed(filter: filter),
      PluginUnitListReady(:final plugins) => PluginUnitListReady(
        plugins: plugins,
        filter: filter,
      ),
    });
  }

  static int _byLabel(PluginUnitRow a, PluginUnitRow b) {
    final byLabel = a.label.toLowerCase().compareTo(b.label.toLowerCase());
    return byLabel != 0 ? byLabel : a.slug.compareTo(b.slug);
  }
}
