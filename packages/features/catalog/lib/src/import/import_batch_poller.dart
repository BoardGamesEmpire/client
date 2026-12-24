import 'dart:async';
import 'dart:math' as math;

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Reads the import batches several followers poll with one request between
/// them (#595, #1047).
///
/// It exists for the request limit. Each import follower polls every 4
/// seconds, and the server allows 20 requests a route a minute, so N
/// followers reading for themselves would be 15N requests a minute against
/// those 20: two followers already pass it. Read through one poller, they
/// cost one request every [maxAge] at most, 15 a minute however many there
/// are.
///
/// Say which batches are followed with [follow] and [unfollow], and hand
/// [read] to each follower. The followed batches decide the route:
///
/// - **One batch,** as after one request for many games, is read on its own
///   route, `GET /games/import/:batchId`.
/// - **Several,** as after some of those games are tried again, or none, are
///   read by the list route, `GET /games/import`, which answers them all at
///   once.
///
/// A change of route sends a new request. Otherwise a read:
///
/// - **joins a request already in flight,** and ends as it does;
/// - **otherwise reuses the last request's end,** an answer or a failure
///   alike, while that end, timed from when it came, is younger than
///   [maxAge], by a stopwatch: the device's clock can be set back, and an
///   answer would then stay young until the clock caught up;
/// - **otherwise sends a new request.**
///
/// The list is newest first, and asked for by its first
/// [GamesRemoteDataSource.importsPageSize] batches. A followed batch it
/// doesn't hold reads as null: newer imports may have pushed it off the page,
/// those of this device that have ended among them, so it is no news, not a
/// missing batch. The next list request then asks for twice as many, up to
/// [GamesRemoteDataSource.maxPageSize], the most the server sends, and the
/// later ones for no fewer.
///
/// A failed request's error goes to every read that joined it or reused it,
/// as the remote threw it. Failures are held to [maxAge] as answers are, or
/// the bound would go as the server failed: each follower polls at its own
/// moment, so ten of them in an outage, or refused by the request limit
/// itself, would send ten requests every 4 seconds.
///
/// It is also logged here, once for the request, however many reads take it:
/// a warning from each of hundreds of followers would leave no room in the
/// breadcrumbs for anything else. A 403 and a request that got no answer are
/// expected, and aren't logged.
///
/// ## Closing
///
/// [close] refuses later reads with a [StateError]. A request already in
/// flight is left to finish, since the remote can't cancel one: the reads
/// that joined it get its answer or its error as they would have, and each
/// follower, closed first, checks for that itself. So nothing a close
/// interrupts is left as an error that nobody awaits.
class ImportBatchPoller {
  ImportBatchPoller({
    required this._remote,
    this.maxAge = defaultMaxAge,
    Duration Function()? elapsed,
    BgeLogger? logger,
  }) : _elapsed = elapsed ?? _stopwatch(),
       _logger = logger ?? BgeLogger('bge.catalog.import');

  /// The time since the poller was made, which only ever moves forward.
  static Duration Function() _stopwatch() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  /// How long an answer is reused: the followers' poll interval, so a
  /// follower that reads every 4 seconds never gets the same answer twice.
  static const Duration defaultMaxAge = Duration(seconds: 4);

  /// How long an answer is reused before a read asks again.
  final Duration maxAge;

  final GamesRemoteDataSource _remote;

  /// A time that only moves forward, from any start, to age answers by.
  final Duration Function() _elapsed;

  final BgeLogger _logger;

  /// The batches followed, which decide the route.
  final Set<String> _followed = {};

  /// The latest request, in flight or ended.
  Future<List<ImportBatch>>? _request;

  /// The batch whose own route [_request] asked; null for the list route.
  String? _requestedBatch;

  /// When [_request] ended, with an answer or a failure. Null while it is in
  /// flight.
  Duration? _endedAt;
  bool _closed = false;

  /// How many batches the next list request asks for.
  int _listed = GamesRemoteDataSource.importsPageSize;

  /// Counts [batchId] among the batches followed.
  void follow(String batchId) => _followed.add(batchId);

  /// Stops counting [batchId] among the batches followed.
  void unfollow(String batchId) => _followed.remove(batchId);

  /// The batch [batchId] as the latest answer has it, or null when that
  /// answer doesn't hold it.
  ///
  /// Throws the remote's [GamesRemoteException] when the request this read
  /// joined or reused failed, and a [StateError] once the poller has closed.
  Future<ImportBatch?> read(String batchId) async {
    if (_closed) {
      throw StateError('ImportBatchPoller read after close');
    }
    final onlyOne = _followed.length == 1 && _followed.contains(batchId);
    final batches = await _batches(onlyOne ? batchId : null);
    for (final batch in batches) {
      if (batch.batchId == batchId) return batch;
    }
    return null;
  }

  /// Stops answering: every later [read] throws a [StateError].
  void close() => _closed = true;

  /// The answer of the own route of [own], or of the list route where it is
  /// null.
  Future<List<ImportBatch>> _batches(String? own) {
    if (_request case final latest? when _requestedBatch == own) {
      final endedAt = _endedAt;
      if (endedAt == null || _elapsed() - endedAt < maxAge) return latest;
    }

    final request = own == null
        ? _remote.fetchImports(limit: _listed)
        : _remote.fetchImport(own).then((batch) => [batch]);
    _request = request;
    _requestedBatch = own;
    _endedAt = null;
    // However the request ends, so a failure is held to [maxAge] too. The
    // reads that joined it take its error; this copy of it is dropped. A
    // request replaced before it ended ages nothing.
    request.whenComplete(() {
      if (identical(_request, request)) _endedAt = _elapsed();
    }).ignore();
    // Those followed as it was sent: a batch started since isn't in it.
    final sought = own == null ? {..._followed} : const <String>{};
    request
        .then<void>(
          (batches) => _widenFor(sought, batches),
          onError: _logFailure,
        )
        .ignore();
    return request;
  }

  /// Has the next list request ask for more, where [batches] lacks one of
  /// those [sought].
  void _widenFor(Set<String> sought, List<ImportBatch> batches) {
    final held = {for (final batch in batches) batch.batchId};
    if (held.containsAll(sought)) return;
    _listed = math.min(_listed * 2, GamesRemoteDataSource.maxPageSize);
  }

  void _logFailure(Object error, StackTrace stackTrace) {
    if (error is GamesRemoteTransientException ||
        error is GamesForbiddenException) {
      return;
    }
    _logger.warn(
      'Polling the import failed',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
