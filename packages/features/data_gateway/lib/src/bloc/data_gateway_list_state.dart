import 'package:data_gateway/src/bloc/data_gateway_list_event.dart';
import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';

/// What the DataGateway list screen is showing (#41).
sealed class DataGatewayListState extends Equatable {
  const DataGatewayListState();

  @override
  List<Object?> get props => [];
}

/// The list is being read from the server.
final class DataGatewayListLoading extends DataGatewayListState {
  const DataGatewayListLoading();
}

/// The server refused the read: the user's role may not see DataGateways.
final class DataGatewayListDenied extends DataGatewayListState {
  const DataGatewayListDenied();
}

/// The read failed for a reason that says nothing about access. Retryable.
final class DataGatewayListFailed extends DataGatewayListState {
  const DataGatewayListFailed();
}

/// The server's list, alphabetical by name. May be empty.
final class DataGatewayListReady extends DataGatewayListState {
  const DataGatewayListReady({
    required this.gateways,
    this.mayCreate = false,
    this.mayUpdate = false,
    this.mayDelete = false,
    this.busy = const {},
    this.outcome,
  });

  final List<DataGateway> gateways;

  /// Whether to offer add. Each switch is what the caller's access says now
  /// (#456), and false while that is unknown.
  final bool mayCreate;

  /// Whether to offer edit, connect and disconnect.
  final bool mayUpdate;

  /// Whether to offer delete.
  final bool mayDelete;

  /// Ids of the rows with an action in flight.
  final Set<String> busy;

  /// What the last action answered, until the user dismisses it or starts
  /// another.
  final DataGatewayListOutcome? outcome;

  @override
  List<Object?> get props => [
    gateways,
    mayCreate,
    mayUpdate,
    mayDelete,
    busy,
    outcome,
  ];
}

/// How an action on a row ended.
enum DataGatewayActionResult {
  /// Done. For connect and disconnect, the server's attempt succeeded too.
  done,

  /// The server made the change, but could not connect to or disconnect from
  /// the DataGateway. A failed connect still leaves it enabled.
  attemptFailed,

  /// The user's role may not change DataGateways.
  refused,

  /// The DataGateway no longer exists.
  gone,

  /// The server refused the change because the DataGateway is a plugin's
  /// (#962).
  pluginRow,

  /// The request got no answer that says anything, or the server refused the
  /// request itself.
  failed,
}

/// The last action's outcome, for the banner above the list.
final class DataGatewayListOutcome extends Equatable {
  const DataGatewayListOutcome({
    required this.action,
    required this.result,
    required this.name,
    this.failure,
  });

  final DataGatewayRowAction action;
  final DataGatewayActionResult result;

  /// The cause the server named for a failed attempt, or null (#962).
  final DataGatewayCallFailure? failure;

  /// The DataGateway's name, as it was when the action started.
  final String name;

  @override
  List<Object?> get props => [action, result, failure, name];
}
