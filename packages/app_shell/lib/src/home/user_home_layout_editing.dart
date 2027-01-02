import 'dart:async';

import 'package:app_shell/src/home/home_layout_editing.dart';
import 'package:app_shell/src/home/sync/home_layout_refresher.dart';
import 'package:app_shell/src/home/sync/home_layout_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:interfaces/repositories.dart';
import 'package:models/domain.dart';

/// The signed-in user's own home page, kept on this device and sent to the
/// server (#1371).
///
/// A change is taken once the device has it, so it can be made offline. The
/// server's refusal of one, for another device's that came first, is heard
/// from [watch], where [HomeLayouts.dropped] goes up.
///
/// Equal to another made of the same parts, so a page rebuilt with a new one
/// keeps what it shows.
@immutable
final class UserHomeLayoutEditing implements HomeLayoutEditing {
  /// Without `saver` a change waits in the queue, and without `refresher`
  /// nothing asks the server: a session that reads no home layout has neither.
  const UserHomeLayoutEditing({
    required this._repository,
    this._saver,
    this._refresher,
  });

  final HomeLayoutRepository _repository;
  final HomeLayoutSaver? _saver;
  final HomeLayoutRefresher? _refresher;

  @override
  Stream<HomeLayouts> watch() => _repository.watch();

  @override
  Future<bool> save(HomeLayout? layout, {required int adoption}) async {
    final queued = await _repository.save(layout, adoption: adoption);
    if (queued == null) return false;
    // Not waited for. It is queued, so a send that fails costs only time.
    unawaited(_saver?.send(queued));
    return true;
  }

  @override
  void refresh() => unawaited(_refresher?.refresh());

  /// None. A change that can't be sent stays queued.
  @override
  Stream<void> get failures => const Stream.empty();

  @override
  bool operator ==(Object other) =>
      other is UserHomeLayoutEditing &&
      identical(other._repository, _repository) &&
      identical(other._saver, _saver) &&
      identical(other._refresher, _refresher);

  @override
  int get hashCode => Object.hash(
    identityHashCode(_repository),
    identityHashCode(_saver),
    identityHashCode(_refresher),
  );
}
