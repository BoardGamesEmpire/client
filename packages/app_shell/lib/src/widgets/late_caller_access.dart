import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:interfaces/orchestration.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// The session's [CallerAccessRepository], looked up in the container when it
/// is first asked rather than when the route is built (#1290).
///
/// A route built while the user's session scope is still being installed
/// finds the session's lease but not yet its access reader, and nothing
/// builds the route again once there is one. A page that holds this asks
/// the container again at each read, and again each time the `sessionLive`
/// it was given says a session has gone live; once one answers, it keeps
/// it.
///
/// Only while the lease the route was built under is live: a later
/// session's reader is never taken for this one's.
///
/// Until a reader is found, [current] is unknown and [refresh] waits for
/// one, then asks it; it asks nothing once the session has ended without
/// one. A listener on [changes] hears the reader's answers from when it is
/// found on, and its answer then if it already has one.
final class LateCallerAccess implements CallerAccessRepository {
  LateCallerAccess(this._container, this._lease, Listenable sessionLive)
    : _sessionLive = sessionLive {
    if (!_lease.isLive) {
      _looking = false;
      return;
    }
    _sessionLive.addListener(_look);
    unawaited(_lease.ended.then((_) => _stopLooking()));
  }

  final DependencyContainer _container;
  final SessionLease _lease;
  final Listenable _sessionLive;

  CallerAccessRepository? _found;
  StreamSubscription<CallerAccess>? _forwarding;
  bool _looking = true;

  /// What [refresh] calls made before the reader was found wait on.
  Completer<CallerAccessRepository?>? _awaited;

  late final StreamController<CallerAccess> _changes =
      StreamController<CallerAccess>.broadcast(
        onListen: () {
          _reader;
          _forward();
        },
        onCancel: () {
          unawaited(_forwarding?.cancel());
          _forwarding = null;
        },
      );

  /// The session's reader, once a read has found it.
  CallerAccessRepository? get _reader {
    if (_found == null &&
        _lease.isLive &&
        _container.isRegistered<CallerAccessRepository>()) {
      final reader = _found = _container.get<CallerAccessRepository>();
      _awaited?.complete(reader);
      _awaited = null;
      _stopLooking();
      _forward();
    }
    return _found;
  }

  /// Looks again when a session goes live. A reader found here was found by
  /// nothing a listener did, so its answer, if it has one, is passed on.
  void _look() {
    if (_found != null) return;
    final reader = _reader;
    if (reader == null) return;
    final current = reader.current;
    if (current.isKnown && _changes.hasListener) _changes.add(current);
  }

  void _stopLooking() {
    if (!_looking) return;
    _looking = false;
    _sessionLive.removeListener(_look);
    _awaited?.complete(null);
    _awaited = null;
  }

  /// Passes the reader's answers on, once there is a reader and a listener.
  void _forward() {
    final reader = _found;
    if (reader == null || _forwarding != null || !_changes.hasListener) return;
    _forwarding = reader.changes.listen(_changes.add);
  }

  @override
  CallerAccess get current => _reader?.current ?? const CallerAccess.unknown();

  @override
  late final Stream<CallerAccess> changes = _changes.stream;

  @override
  Future<void> refresh() async {
    var reader = _reader;
    if (reader == null && _looking) {
      reader = await (_awaited ??= Completer<CallerAccessRepository?>()).future;
    }
    await reader?.refresh();
  }
}
