import 'package:interfaces/sync.dart';
import 'package:network_interface/network_interface.dart';
import 'package:sync_queue/sync_queue.dart' show SyncQueueDrain;

/// Fakes for what a shell test has to register so that a section is offered
/// or a create can be built, and that nothing in the test reaches: each
/// throws [UnimplementedError] for every member (#837).
///
/// A fake that answers something of its own stays in the file that needs it.

/// Registered so the DataGateway section is offered. Nothing reads through
/// it.
class UnusedDataGateways implements DataGatewayRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// What a create sends through. Nothing here sends.
class UnusedSender implements SyncOperationSender {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// What a retry of a stuck change goes through. Nothing here retries.
class UnusedDrain implements SyncQueueDrain {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
