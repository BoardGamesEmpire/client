import 'dart:async';

import 'package:app_shell/src/home/home_layout_editing.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';
import 'package:session_check/session_check.dart';

/// The home page a server admin designs for everyone without one of their own
/// (#1371), read and saved straight on the server.
///
/// It is the server's and not the admin's, so nothing of it is kept on the
/// device or queued: a save that can't be made now is said now. What the page
/// shows and changes is [HomeLayouts.own], and there is never a default under
/// it but the app's own.
///
/// ## The sending goes on behind the page
///
/// A save changes the copy in memory and answers at once, as the device's own
/// does, so the page never waits for the network. Behind it:
///
/// - **A run of saves is one request.** The newest goes out once `settle` has
///   passed without another, and no sooner than [_spacing] after the request
///   before it.
/// - **One request at a time.** A save made while one is out waits for its
///   answer, and is then made from the version that gave.
/// - **A save that fails** is passed over when a newer one waits, which holds
///   the whole layout. The newest puts the copy back to what the server last
///   held, and is then heard from [failures]. One whose answer was lost may
///   have got there, so the server is asked first: if it holds that layout,
///   the save landed after all, and otherwise the copy goes to what it holds.
/// - **A save refused because the default changed** gives way to the layout
///   the server holds, with any save that waits, which was made on top of it:
///   [HomeLayouts.dropped] goes up. Unless that layout is one sent from here
///   whose answer was lost. The save is then sent again over it, once.
///
/// Made once for a page and [close]d as it is left, which sends what waits.
final class DefaultHomeLayoutEditing implements HomeLayoutEditing {
  /// `confirmSession` asks, before each request, whether the session is still
  /// the admin's who opened the page; null, as on native, is always yes.
  DefaultHomeLayoutEditing({
    required this._remote,
    this._confirmSession,
    this._settle = const Duration(seconds: 1),
    BgeLogger? logger,
  }) : _log = logger ?? BgeLogger('bge.home_layout.default');

  /// The least time from one request to the next.
  ///
  /// The server takes 20 a minute, and refuses the rest until the minute is
  /// over. Someone who goes on arranging, with a second or two between
  /// presses, would meet that with [_settle] alone, and lose what they did.
  static const Duration _spacing = Duration(seconds: 4);

  final HomeLayoutRemoteDataSource _remote;
  final Future<bool> Function()? _confirmSession;
  final Duration _settle;
  final BgeLogger _log;

  final List<MultiStreamController<HomeLayouts>> _listeners = [];
  final StreamController<void> _failures = StreamController.broadcast();

  /// What was last said, or null until a read has landed.
  HomeLayouts? _said;

  /// What the server holds, as it last told: null for no default.
  VersionedHomeLayout? _held;

  /// The layouts sent since the server last told, null for a removal. Any of
  /// them may be what it holds.
  final List<HomeLayout?> _unanswered = [];

  /// The newest save, until it is sent. A layout of null removes the default.
  ({HomeLayout? layout})? _waiting;

  /// Runs until [_settle] has passed since the last save.
  Timer? _settling;

  /// Runs until [_spacing] has passed since the last request.
  Timer? _spacingOut;

  bool _reading = false;
  bool _sending = false;

  /// Goes up as each save is settled. A read that started at another value of
  /// it may be from before that save reached the server.
  int _revision = 0;

  /// Whether the server has taken a save, or may have.
  bool _saved = false;

  /// Completed once nothing is left to send, after [close].
  Completer<bool>? _closing;

  // ── Reading ─────────────────────────────────────────────────────────────

  /// Reads the server unless a read has landed before. An error on the stream
  /// is that first read's. A later one that fails changes nothing.
  @override
  Stream<HomeLayouts> watch() => Stream.multi((listener) {
    _listeners.add(listener);
    listener.onCancel = () => _listeners.remove(listener);
    if (_said case final said?) {
      listener.add(said);
    } else {
      refresh();
    }
  });

  /// As [HomeLayoutEditing.refresh]. Joins a read that is under way.
  @override
  void refresh() => unawaited(_read());

  @override
  Stream<void> get failures => _failures.stream;

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    final revision = _revision;
    final VersionedHomeLayout? held;
    try {
      await _checkSession('Default home page read stopped');
      held = await _remote.fetchDefault();
    } on Object catch (error, stackTrace) {
      _reading = false;
      if (_said == null) {
        for (final listener in [..._listeners]) {
          listener.addError(error, stackTrace);
        }
      } else {
        _log.warn(
          "Couldn't read the default home page again; keeping the one shown",
          error: error,
          stackTrace: stackTrace,
        );
      }
      return;
    }
    _reading = false;

    final said = _said;
    if (said == null) {
      _held = held;
      _say(held?.layout);
      return;
    }
    // One from before a save was settled doesn't undo it. And a save still to
    // be settled was made from [_held]: over the version read here, it would
    // overwrite a layout the admin never saw.
    if (revision != _revision || _sending || _waiting != null) return;
    _held = held;
    _unanswered.clear();
    if (held?.layout != said.own) _say(held?.layout, fromElsewhere: true);
  }

  // ── Saving ──────────────────────────────────────────────────────────────

  @override
  Future<bool> save(HomeLayout? layout, {required int adoption}) async {
    final said = _said;
    if (said == null || _closing != null) {
      throw StateError('The default home page is not open to be changed');
    }
    if (adoption != said.adoption) return false;
    final wanted = (layout?.entries.isEmpty ?? true) ? null : layout;
    _waiting = (layout: wanted);
    _say(wanted);
    _settling?.cancel();
    _settling = Timer(_settle, () {
      _settling = null;
      _sendNext();
    });
    return true;
  }

  /// Sends what waits at once, and completes when nothing is left to send,
  /// with whether the server took any save since this was made, or may have:
  /// one whose answer was lost counts.
  ///
  /// Never throws: a last save that fails has no page left to say it on.
  Future<bool> close() {
    final closing = _closing ??= Completer<bool>();
    sendNow();
    return closing.future;
  }

  /// Sends what waits without waiting out its time, for an app that may be
  /// gone before then. One request at a time still holds.
  void sendNow() {
    _settling?.cancel();
    _spacingOut?.cancel();
    _settling = null;
    _spacingOut = null;
    _sendNext();
  }

  /// Sends the save that waits once it is its turn, or, with none left, lets
  /// [close] complete.
  ///
  /// Called whenever something it waits for is over.
  void _sendNext() {
    if (_sending) return;
    final waiting = _waiting;
    if (waiting == null) {
      _finish();
      return;
    }
    if (_settling != null || _spacingOut != null) return;
    _waiting = null;
    unawaited(_send(waiting.layout));
  }

  void _finish() {
    final closing = _closing;
    if (closing == null || closing.isCompleted) return;
    unawaited(_failures.close());
    closing.complete(_saved);
  }

  /// Sends [layout], settles what comes of it, and goes on to the next.
  Future<void> _send(HomeLayout? layout) async {
    _sending = true;
    if (_closing == null) {
      _spacingOut = Timer(_spacing, () {
        _spacingOut = null;
        _sendNext();
      });
    }
    try {
      final stored = await _store(layout);
      _held = stored;
      _unanswered.clear();
      _saved = true;
    } on HomeLayoutChangedException catch (refusal) {
      _held = refusal.current;
      _unanswered.clear();
      _waiting = null;
      _say(refusal.current?.layout, fromElsewhere: true, dropped: true);
    } on Object catch (error, stackTrace) {
      _log.warn(
        "Couldn't save the default home page",
        error: error,
        stackTrace: stackTrace,
      );
      await _settleFailed(layout, error);
    }
    _sending = false;
    _revision++;
    _sendNext();
  }

  /// Settles the save of [layout], which failed with [error].
  Future<void> _settleFailed(HomeLayout? layout, Object error) async {
    ({VersionedHomeLayout? held})? answer;
    if (_mayHaveLanded(error)) {
      // Not with a newer save waiting, which settles this one with it, nor
      // with the page gone.
      if (_waiting == null && _closing == null) answer = await _ask();
      if (answer == null) {
        _saved = true;
      } else if (_isHeld(layout, answer.held)) {
        _held = answer.held;
        _unanswered.clear();
        _saved = true;
        return;
      }
    }
    // One made meanwhile was made from [_held], and is sent over that.
    if (_waiting != null) return;
    // [_unanswered] stays: the request may be on its way even now.
    if (answer != null) _held = answer.held;
    // Before the failure, which is said of the rows this puts back.
    _say(_held?.layout, fromElsewhere: true);
    _failures.add(null);
  }

  /// Whether the server may have taken a save that failed with [error]: its
  /// answer was lost or can't be read, or is one given part way through.
  static bool _mayHaveLanded(Object error) =>
      error is HomeLayoutRemoteException &&
      switch (error.kind) {
        RemoteFailureKind.noAnswer ||
        RemoteFailureKind.serverError ||
        RemoteFailureKind.unreadableSuccess => true,
        RemoteFailureKind.sessionRejected ||
        RemoteFailureKind.throttled ||
        RemoteFailureKind.notTheApi ||
        RemoteFailureKind.retryableConflict ||
        RemoteFailureKind.refused => false,
      };

  /// What the server holds now, or null when it can't be asked.
  Future<({VersionedHomeLayout? held})?> _ask() async {
    try {
      await _checkSession('Default home page read stopped');
      return (held: await _remote.fetchDefault());
    } on Object catch (error, stackTrace) {
      _log.warn(
        "Couldn't ask whether the default home page was saved",
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// Whether [held] is what a save of [layout] leaves. A default with no entry
  /// this app accepts is still one, and not what a removal leaves.
  static bool _isHeld(HomeLayout? layout, VersionedHomeLayout? held) =>
      layout == null ? held == null : held?.layout == layout;

  /// Makes [layout] the default, and gives what the server then holds.
  ///
  /// Throws [HomeLayoutChangedException] for a default another admin changed.
  /// One that is a layout sent from here, with no answer since, was changed by
  /// nobody else: the save goes out again over it, with [mayResend].
  Future<VersionedHomeLayout?> _store(
    HomeLayout? layout, {
    bool mayResend = true,
  }) async {
    await _checkSession('Default home page save stopped');
    // Before the request: its answer may never come.
    _unanswered
      ..remove(layout)
      ..add(layout);
    try {
      return await _request(layout, _held?.version);
    } on HomeLayoutChangedException catch (refusal) {
      if (!mayResend || !_wasSentHere(refusal.current)) rethrow;
      _held = refusal.current;
      return _store(layout, mayResend: false);
    }
  }

  /// Makes [layout] the default over the one at [baseVersion], which is null
  /// for none.
  ///
  /// A removal has to name a version. Without one the server is asked what it
  /// holds: nothing is what was wanted, and a default there is one this save
  /// wasn't made from, as a refusal would say.
  Future<VersionedHomeLayout?> _request(
    HomeLayout? layout,
    int? baseVersion,
  ) async {
    if (layout != null) {
      return _remote.saveDefault(layout, baseVersion: baseVersion);
    }
    if (baseVersion != null) {
      await _remote.removeDefault(baseVersion: baseVersion);
      return null;
    }
    final held = await _remote.fetchDefault();
    if (held == null) return null;
    throw HomeLayoutChangedException(held);
  }

  /// Whether [current] is a layout sent from here with no answer since.
  ///
  /// No default matches only a removal. One with no entry this app accepts is
  /// still a default, and not one this app sent.
  bool _wasSentHere(VersionedHomeLayout? current) =>
      (current == null || current.layout != null) &&
      _unanswered.contains(current?.layout);

  Future<void> _checkSession(String stopped) async {
    final confirmed = await sessionConfirmed(
      _confirmSession,
      logger: _log,
      stopped: stopped,
    );
    if (!confirmed) throw StateError(stopped);
  }

  /// Says that the page's layout is now [own].
  void _say(
    HomeLayout? own, {
    bool fromElsewhere = false,
    bool dropped = false,
  }) {
    final before = _said;
    final said = _said = HomeLayouts(
      own: own,
      everRead: true,
      adoption: (before?.adoption ?? 0) + (fromElsewhere ? 1 : 0),
      dropped: (before?.dropped ?? 0) + (dropped ? 1 : 0),
    );
    for (final listener in [..._listeners]) {
      listener.add(said);
    }
  }
}
