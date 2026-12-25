import 'dart:async';
import 'dart:math';

import 'package:dio_network/src/network/ask_session_guard.dart';
import 'package:dio_network/src/realtime/live_backoff.dart';
import 'package:dio_network/src/realtime/live_wire.dart';
import 'package:interfaces/orchestration.dart'
    show SessionConfirmation, SessionIdentityGuard;
import 'package:interfaces/services.dart' show SessionRejectionSignal;
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// [LiveTopics] over one lease on the session's `live` namespace (#1127).
///
/// ## The lease
///
/// The first follow of any live topic takes the lease and asks it to
/// connect. The lease is let go of at the end of the turn in which the last
/// live topic was unfollowed, and only if nothing is followed by then, so a
/// screen that moves from one live topic to another in one turn keeps the
/// socket rather than connecting the namespace again. [close] lets go of it
/// at once. Whatever was waiting to try again goes with the lease, and the
/// next one starts over.
///
/// ## Subscribing
///
/// Followers of one live topic share one entry, and the live topic one
/// subscribe. Each connect of the namespace, told by its connect frame or by
/// [RealtimeLease.ready] completing while connected, whichever comes first,
/// subscribes each followed live topic once. The subscribes of one turn go
/// out together, at the end of the turn, as `subscribe {topic,
/// correlationId}`. A disconnect ends that connect, and the next one
/// subscribes every live topic again, as the server keeps no subscription
/// across a reconnect.
///
/// ## Confirming the session, on web
///
/// Where the server scope has a [SessionIdentityGuard], which is on web
/// only, each batch of subscribes asks it first whether the session is still
/// that of the user this was built for. A reconnect's handshake sends
/// whatever cookie the browser holds now, so after a sign-in in another tab
/// (#432) the socket can come back as someone else (#666), and would follow
/// live topics as them. A reconnected socket follows nothing, so asking
/// before subscribing is enough.
///
/// The guard says whose the cookie is now, and a socket keeps the user whose
/// cookie it connected with. So its first answer on a connect settles what
/// that socket is good for. One confirmed then is kept, whatever is said
/// later. One that wasn't may be another user's, and nothing is ever
/// subscribed on it: a later ask that is confirmed has the lease connect
/// afresh ([RealtimeLease.reconnect]), and the new connect asks again.
///
/// One ask covers a turn's subscribes, and a turn with none to send asks
/// nothing. Anything but [SessionConfirmation.confirmed] sends none of them,
/// and interrupts each live topic with the code
/// [LiveTopicInterrupted.sessionNotConfirmed]. A guard that couldn't answer
/// ([SessionConfirmation.unanswered], or one that threw) leaves each live
/// topic to be asked about again after its own backoff, as a subscribe
/// refused for now is. A session that is another user's
/// ([SessionConfirmation.notThisUser]) waits on no backoff: the session
/// layer acts on that, and the next turn that subscribes, a follow's of
/// another live topic, a connect's or another live topic's retry, asks for
/// it again. [retry] asks at once either way. A live topic unfollowed while
/// the guard answers is not subscribed, and the lease goes as ever when
/// nothing is followed. An answer that comes once its connect has ended is
/// dropped: the new connect asks again. Native has no guard, and asks
/// nothing.
///
/// ## The latest frame decides
///
/// The server settles each live topic by the latest `subscribe` or
/// `unsubscribe` the socket sent, and may answer an earlier subscribe late
/// or never. So each live topic remembers only its latest subscribe's
/// correlation id, and a `topic:subscribed` or a refusal carrying any other
/// id changes nothing. No subscribe a later one has overtaken is waited on.
///
/// The latest is, for [_answerWait]. A server that can't say by then
/// interrupts the live topic, which is subscribed again after its own
/// backoff, so a check that hangs or a frame that is lost never leaves a
/// follower waiting unheard. Its id is kept meanwhile, so a slow answer that
/// comes before the next subscribe goes out still counts.
///
/// ## What a follower hears
///
/// - `topic:subscribed` joins the live topic: [LiveTopicJoined], with its
///   state. A new follower of a joined live topic hears it at once, with the
///   state as it stands. A join is resumed when its follower has already
///   heard a [LiveTopicJoined] or a [LiveTopicInterrupted], that is after a
///   gap. A frame or a state change heard before the first join doesn't
///   count.
/// - A live topic's frame, any other event whose body names a followed live
///   topic, is a [LiveTopicFrame] with the body's `data`, whether or not the
///   live topic has joined yet: the server joins, publishes, and only then
///   answers. A frame for a live topic nobody follows is dropped.
/// - `topic:state` is a [LiveTopicStateChanged], and sets the state a new
///   follower joins with.
/// - `topic:revoked`, or a final refusal of the latest subscribe
///   ([LiveRefusal]'s `isFinal`), loses the live topic: its followers hear
///   [LiveTopicLost] and their events are done. A `topic:revoked` that a
///   later subscribe crossed on the way ends only the following before it:
///   see [_revoked].
/// - Anything that stops a live topic being followed for now interrupts it:
///   [LiveTopicInterrupted], with the code and status there were. While it
///   stays interrupted, a cause is told again only when its code or status
///   differs from what was last told: the same failure met on every try says
///   nothing new, and another, such as the server refusing the session (a
///   401) during an outage, does. A new follower of an interrupted live
///   topic hears at once what the others last heard, and so does the first
///   follower of a live topic followed while the namespace is down.
///
/// A frame that can't be read, or is for no one, is logged at debug and
/// dropped. Nothing about a frame's payload is logged.
///
/// ## Staying followed
///
/// An interrupted live topic is tried again until it joins, is lost or is
/// unfollowed. Nothing gives up. Each wait is a [LiveBackoff]'s: jittered,
/// under a cap that doubles from 1 s to 30 s, unless a refusal holds it at
/// exactly 30 s.
///
/// - **The namespace drops, or can't connect,** the first time included.
///   Every live topic is interrupted, with the handshake's status if the
///   server refused it. The lease is asked for the namespace again
///   ([RealtimeLease.ready]) after a backoff of the namespace's own, and
///   again after each ask that fails, whatever socket.io is doing about it
///   meanwhile. A connect, socket.io's or an ask's, subscribes every live
///   topic again. That backoff starts over once a live topic joins, not on
///   the connect: a server can take each connect and drop it, and would be
///   asked again about every second.
/// - **The server refuses the session,** with a 401 on the handshake, with
///   `auth:error`, after which it disconnects the namespace, or with a 401
///   refusal of a subscribe. Every live topic the refusal reaches is
///   interrupted with status 401: all of them for the handshake and
///   `auth:error`, and the refused one for a subscribe, which is subscribed
///   again after its own backoff. The session is reported to the
///   `sessionRejection` signal, to be re-read as after a REST 401 (#484),
///   and the namespace's backoff is held: each ask for the namespace comes
///   exactly 30 s after the last. If the session has ended, its scope closes
///   this, and if it hasn't, the live topics come back by themselves. A 403
///   on the handshake, an anonymous session, holds the backoff the same way,
///   and is reported nowhere. The hold and the one report last until a live
///   topic joins or [retry] runs, so a refusal that stands is reported once,
///   not on every ask. A connect alone doesn't end them: a server can take
///   the handshake and still refuse every frame.
/// - **`topic:unavailable`, or a subscribe refused for now, unanswered in
///   time, or that the socket can't take,** interrupts its live topic, which
///   is subscribed again
///   after a backoff of its own. That backoff starts over once the live
///   topic joins. A subscribe that goes out sooner, with another live
///   topic's or on a connect, calls the wait off.
/// - **[retry]** does it now. It does nothing unless a live topic is
///   interrupted. Otherwise the namespace's backoff and the interrupted live
///   topics' start over, and none of them waits any longer: a namespace that
///   is down is connected afresh ([RealtimeLease.reconnect]), as an ask
///   alone would fail at once while socket.io waits to try again, and on one
///   that is connected each interrupted live topic is subscribed again,
///   unless its subscribe may still be answered in time or the session guard
///   is still being asked about it.
///
/// ## Unfollowing
///
/// A follower unfollows by cancelling its subscription, or by cancelling its
/// listen on the events, and either or both count once. The last follower's
/// going unsubscribes the live topic, as `unsubscribe {topic,
/// correlationId}` with an id of its own, if its subscribe went out on this
/// connect and the namespace is connected. A subscribe that hadn't gone out,
/// or that the socket couldn't take, is simply never undone.
///
/// The server answers an unsubscribe only to refuse it. One refused for now,
/// or that the socket couldn't take, is sent again after a backoff of its
/// own, unless a subscribe of its live topic goes out or the connect ends
/// first, and one refused for good is dropped. A follow alone doesn't call
/// it off: one cancelled before its subscribe went out leaves the server
/// still to be told. [retry] leaves these alone.
///
/// ## Signals
///
/// A follower's signal (#1438) goes out once, as `signal {topic, name,
/// correlationId}`, if its live topic is joined on a connected namespace and
/// it still follows, and is otherwise dropped. On web it asks the session
/// guard first, as a subscribe does, and goes out only for a session
/// confirmed, on the same connect. Nothing is kept of it: a refusal carries
/// an id no live topic waits on, and changes nothing.
///
/// ## The end
///
/// [close] ends every subscription's events and lets go of the lease, and
/// nothing is left waiting: no ask, subscribe or unsubscribe goes out after.
/// The session's connection closing under the lease is the same end, as it
/// takes no lease again.
final class LiveTopicsImpl implements LiveTopics {
  LiveTopicsImpl(
    this._connection, {
    this._sessionRejection,
    SessionIdentityGuard? guard,
    String? userId,
    Random? random,
    this._newCorrelationId = uuidV4,
  }) : assert(
         (guard == null) == (userId == null),
         'A guard needs the user it asks about, and only a guard does',
       ),
       _guard = guard,
       _userId = userId,
       _random = random ?? Random();

  /// Asked before each batch of subscribes whether the session is still
  /// [_userId]'s: on web only. Null on native, which asks nothing.
  final SessionIdentityGuard? _guard;

  /// The user this was built for, whom [_guard] is asked about.
  final String? _userId;

  final RealtimeConnection _connection;

  /// Told when the server refuses the session (#484). Null reports it
  /// nowhere.
  final SessionRejectionSignal? _sessionRejection;

  /// Draws every backoff's delays. A seam for tests.
  final Random _random;

  /// Mints each frame's correlation id: a UUID, which is all the server
  /// accepts. A seam for tests.
  final String Function() _newCorrelationId;

  static final BgeLogger _log = BgeLogger('bge.network.live');

  /// How long the latest subscribe of a live topic may go unanswered before
  /// its followers are told it is interrupted. Generous, so that only a
  /// stalled check or a lost frame meets it, not a slow one.
  static const Duration _answerWait = Duration(seconds: 10);

  /// As many unsubscribes as [_unsubscribes] remembers: as many live topics
  /// as the server lets one socket follow.
  static const int _unsubscribesKept = 200;

  /// Each followed live topic, by name.
  final Map<String, _Topic> _topics = {};

  /// The unsubscribes sent on this connect, by live topic, oldest first, so
  /// that a refusal of one can be mapped back to its live topic and retried.
  /// The server answers one it takes with nothing, so each is kept until a
  /// subscribe of its live topic goes out, the connect ends, or
  /// [_unsubscribesKept] newer ones have gone out. One waiting to go out
  /// again is kept past that, as it still has something to do.
  final Map<String, _Unsubscribe> _unsubscribes = {};

  /// The lease on `live`, while any live topic is followed.
  RealtimeLease? _lease;
  StreamSubscription<RealtimeFrame>? _frames;

  /// Counts the namespace's connects. A live topic is subscribed at most
  /// once in each, unless it comes due again.
  int _connectEpoch = 0;

  /// Whether the namespace is connected, as far as its frames and
  /// [RealtimeLease.ready] have told: from a connect to the next disconnect.
  bool _connected = false;

  /// What the session guard first said of this connect's socket: whether the
  /// session was confirmed. Null until it has answered on it. See the class
  /// doc.
  bool? _socketConfirmed;

  /// Why the namespace can't serve, as last told, while it is known to be
  /// down. A live topic first followed meanwhile starts interrupted with it.
  LiveTopicInterrupted? _down;

  /// Paces the asks for a namespace that is down. Starts over once a live
  /// topic joins, as [_letGoOfHold] says, and a refusal holds it at its cap:
  /// see [_sessionRefused].
  late final LiveBackoff _reconnectBackoff = LiveBackoff(random: _random);

  /// Whether the refused session was reported since [_reconnectBackoff] was
  /// last let go of.
  bool _reported = false;

  /// Waits out [_reconnectBackoff] before the next ask.
  Timer? _reconnectTimer;

  /// The ask of [RealtimeLease.ready] that hasn't answered yet, and what
  /// marks its answer as still wanted.
  Future<void>? _asked;
  Object? _asking;

  /// Whether that ask is for a fresh connection: see [_askAfresh].
  bool _askedAfresh = false;

  bool _flushScheduled = false;
  bool _releaseScheduled = false;
  bool _closed = false;

  @override
  LiveTopicSubscription follow(String topic) {
    if (_closed) {
      throw StateError(
        'These live topics are closed: the session that owned them has '
        'ended.',
      );
    }
    _holdLease();
    var entry = _topics[topic];
    if (entry == null) {
      entry = _topics[topic] = _Topic(topic, LiveBackoff(random: _random))
        ..interruption = _down;
      // An unsubscribe still to be retried is called off by the subscribe
      // that follows it, once that goes out, not here: this follow may be
      // cancelled first.
      _scheduleFlush();
    }
    final subscription = _Subscription(this, entry);
    entry.followers.add(subscription);
    if (entry.joined) {
      subscription.joined(entry.state);
    } else if (entry.interruption case final interruption?) {
      subscription.hear(interruption);
    }
    return subscription;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _endTopics();
    final lease = _lease;
    if (lease != null) await _letGo(lease);
  }

  /// Ends every subscription's events, and stops every live topic's wait to
  /// be subscribed again.
  void _endTopics() {
    final topics = [..._topics.values];
    _topics.clear();
    for (final topic in topics) {
      topic
        ..settle()
        ..stopWaiting();
      for (final follower in topic.followers) {
        follower.end();
      }
      topic.followers.clear();
    }
  }

  /// Completes once the namespace has answered, connected or not, when it
  /// was down, and at once when it wasn't. Never throws.
  @override
  Future<void> retry() async {
    if (_closed ||
        _topics.values.every((topic) => topic.interruption == null)) {
      return;
    }
    _log.debug('Retrying the interrupted live topics now');
    _cancelReconnect();
    _letGoOfHold();
    for (final topic in _topics.values) {
      if (topic.interruption == null) continue;
      topic
        ..stopWaiting()
        ..backoff.reset()
        // A subscribe still waiting on its answer is this try already.
        ..due = !topic.awaitingAnswer;
    }
    if (_connected) {
      _scheduleFlush();
    } else {
      await _askAfresh();
    }
  }

  /// Takes the lease, unless it is held, listens to it, and asks it to
  /// connect.
  void _holdLease() {
    if (_lease != null) return;
    final lease = _lease = _connection.lease(LiveWire.namespace);
    _frames = lease.frames.listen(_heard, onDone: () => _leaseEnded(lease));
    unawaited(_askReady());
  }

  /// Asks the lease for its namespace, connecting it again if the server
  /// refused or disconnected it, and completes once it has answered. One ask
  /// waits at a time, and a second caller gets the first's. Never throws.
  Future<void> _askReady() {
    final lease = _lease;
    if (lease == null) return Future<void>.value();
    return _asked ??= _ask(lease, lease.ready);
  }

  /// Has the lease connect its namespace on a new connection, now, and
  /// completes once that has answered. It takes over from an [_askReady]
  /// still waiting, whose answer is no longer wanted. One runs at a time,
  /// and a second caller gets the first's, so that asking over and over
  /// can't keep cutting the connect short. Never throws.
  Future<void> _askAfresh() {
    final lease = _lease;
    if (lease == null) return Future<void>.value();
    if (_asked case final asked? when _askedAfresh) return asked;
    _cancelReconnect();
    _askedAfresh = true;
    return _asked = _ask(lease, lease.reconnect);
  }

  /// Asks [lease] for its namespace with [connect], and acts on the answer.
  Future<void> _ask(
    RealtimeLease lease,
    Future<void> Function() connect,
  ) async {
    final ask = _asking = Object();
    Object? failure;
    try {
      // Through sync(), so that even a connect that throws outright answers
      // in a later turn, once [_asked] holds this ask.
      await Future<void>.sync(connect);
    } on Object catch (error) {
      failure = error;
      // The session's connection closing fails the ask before the lease's
      // frames end, and that end is already on its way. Heard first, it
      // makes this failure no news, rather than an outage told to every
      // follower just before their events are done.
      //
      // This relies on `_Lease.end` in realtime_connection_impl.dart failing
      // its waits through an async completer and closing its broadcast
      // frames in the same call: the frames' done is then queued before
      // this continuation runs, and so before this microtask.
      await Future<void>.microtask(() {});
    }
    // The lease was let go of or ended meanwhile, or a fresh connect took
    // over, so no one wants its answer.
    if (!identical(ask, _asking)) return;
    _asking = null;
    _asked = null;
    _askedAfresh = false;
    if (failure != null) {
      _readyFailed(failure);
    } else if (lease.connected) {
      _connectOpened();
    } else {
      // It connected and dropped again before this ran. Its frames say so
      // too, and a connect frame calls this off.
      _scheduleReady();
    }
  }

  /// The namespace couldn't connect, as [error] says: every live topic is
  /// interrupted, and the lease is asked again after a backoff.
  ///
  /// It is asked whatever socket.io is doing. [RealtimeLease.ready] fails at
  /// once while socket.io goes on retrying a connect that failed on the way,
  /// waits while it reconnects one that dropped, and connects again one the
  /// server refused or disconnected, which socket.io never retries.
  void _readyFailed(Object error) {
    final statusCode = error is RealtimeUnavailableException
        ? error.statusCode
        : null;
    _log.debug(
      'The live namespace could not connect',
      context: {'statusCode': statusCode},
    );
    if (statusCode == 401) {
      _sessionRefused();
    } else if (statusCode == 403) {
      // An anonymous session. Signing in is all that changes the answer, so
      // it is asked only now and then. There is no session to re-read, and a
      // 401 that follows is still to be reported.
      _reconnectBackoff.holdAtCap();
    }
    _namespaceDown(LiveTopicInterrupted(statusCode: statusCode));
    _scheduleReady();
  }

  /// The server no longer honours the session: on the handshake, on
  /// `auth:error`, or in a 401 refusal of a subscribe. The session is
  /// reported, to be re-read as after a REST 401 (#484), and the reconnect
  /// backoff is held, so each ask for the namespace comes exactly 30 s after
  /// the last: if the session has really ended the scope closes and this
  /// with it, and if it hasn't, the live topics come back by themselves.
  ///
  /// Reported once for each hold. A refusal that stands is met again on
  /// every ask, and would otherwise have the session re-read each time, for
  /// as long as a live topic is followed.
  ///
  /// After `auth:error` the server disconnects the namespace (`io server
  /// disconnect`), which socket.io never reconnects by itself, so every
  /// reconnect comes from this layer's own ask, at the cap. The hold
  /// outlasts a connect, and ends with [_letGoOfHold] once a live topic
  /// joins: a server can take the handshake and still refuse every frame.
  void _sessionRefused() {
    final signal = _sessionRejection;
    if (signal != null && !_reported) unawaited(_report(signal));
    _reported = true;
    _reconnectBackoff.holdAtCap();
  }

  /// Starts the reconnect backoff over, ending a hold, so that the next
  /// refusal of the session is reported again. A live topic joined, which says
  /// the server honours the session, or the user asked to [retry], or the
  /// lease is gone.
  void _letGoOfHold() {
    _reconnectBackoff.reset();
    _reported = false;
  }

  /// [SessionRejectionSignal.report] never throws. Caught all the same, as
  /// nothing waits on it to catch what it does.
  Future<void> _report(SessionRejectionSignal signal) async {
    try {
      await signal.report();
    } on Object catch (error) {
      _log.debug('Could not report the refused session', error: error);
    }
  }

  /// Asks the lease again once the reconnect backoff's next delay has
  /// passed, unless that is already waiting or an ask is.
  void _scheduleReady() {
    if (_lease == null || _reconnectTimer != null || _asking != null) return;
    _reconnectTimer = Timer(_reconnectBackoff.next(), () {
      _reconnectTimer = null;
      unawaited(_askReady());
    });
  }

  /// Calls off the wait before the next ask, if one is waiting.
  void _cancelReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  /// The namespace can't serve, as [why] says. The connect it was on, if
  /// any, is over: the server forgets every subscription with it, and an
  /// answer to one sent before is out of date. Every live topic is
  /// interrupted.
  void _namespaceDown(LiveTopicInterrupted why) {
    _connected = false;
    _down = why;
    _forgetUnsubscribes();
    for (final topic in _topics.values) {
      topic
        ..settle()
        ..stopWaiting();
      _interrupt(topic, why);
    }
  }

  /// The live [topic] isn't followed right now, as [why] says. Its followers
  /// hear so, unless it is what they were last told of this gap: a cause met
  /// again, as on each ask of a namespace that stays down, says nothing new.
  /// One with another code or status does.
  void _interrupt(_Topic topic, LiveTopicInterrupted why) {
    topic.joined = false;
    if (topic.interruption == why) return;
    _log.debug(
      'A live topic is interrupted',
      context: {'topic': topic.name, 'statusCode': why.statusCode},
    );
    topic.interruption = why;
    for (final follower in topic.followers) {
      follower.hear(why);
    }
  }

  /// The lease's frames ended without its being let go of: the session's
  /// connection closed under it, and takes no lease again. So this is the
  /// end, as [close] is: nothing is left waiting, every subscription's
  /// events are done, and a later [follow] throws.
  void _leaseEnded(RealtimeLease lease) {
    if (!identical(lease, _lease)) return;
    _log.debug('The live lease ended with the connection');
    _closed = true;
    _lease = null;
    _frames = null;
    _namespaceGone();
    _endTopics();
  }

  /// Forgets everything about the namespace of a lease that is gone, and
  /// stops whatever was waiting to ask it again.
  void _namespaceGone() {
    _connected = false;
    _down = null;
    _forgetUnsubscribes();
    _asked = null;
    _asking = null;
    _askedAfresh = false;
    _cancelReconnect();
    _letGoOfHold();
  }

  /// Lets go of the lease at the end of the turn, if nothing is followed
  /// then.
  void _releaseIfUnfollowed() {
    if (_releaseScheduled || _topics.isNotEmpty) return;
    _releaseScheduled = true;
    scheduleMicrotask(() {
      _releaseScheduled = false;
      final lease = _lease;
      if (_topics.isEmpty && lease != null) unawaited(_letGo(lease));
    });
  }

  /// Lets go of [lease] now: its namespace disconnects unless another lease
  /// holds it.
  Future<void> _letGo(RealtimeLease lease) async {
    _lease = null;
    _namespaceGone();
    unawaited(_frames?.cancel());
    _frames = null;
    try {
      await lease.release();
    } on Object catch (error) {
      _log.debug('Could not let go of the live lease', error: error);
    }
  }

  void _heard(RealtimeFrame frame) {
    final (:event, :data) = frame;
    switch (event) {
      case RealtimeLease.connectEvent:
        _connectOpened();
      case RealtimeLease.disconnectEvent:
        _log.debug('The live namespace dropped');
        // The drop of a namespace already known to be down, as after
        // `auth:error`, is no new cause.
        if (_down == null) _namespaceDown(const LiveTopicInterrupted());
        _scheduleReady();
      case LiveWire.subscribed:
        _subscribed(data);
      case LiveWire.state:
        _stateChanged(data);
      case LiveWire.revoked:
        _revoked(data);
      case LiveWire.unavailable:
        _unavailable(data);
      case LiveWire.authError:
        // The server closes the socket right after, so this connect is over
        // already: nothing more is sent on it. Should the socket stay open
        // after all, the ask finds it connected and subscribes again.
        _log.debug('The server refused the session on the live namespace');
        _sessionRefused();
        _namespaceDown(const LiveTopicInterrupted(statusCode: 401));
        _scheduleReady();
      case LiveWire.exception:
        _refused(data);
      case _ when LiveWire.events.contains(event):
        _log.debug('Ignored a live frame', context: {'event': event});
      default:
        _topicFrame(event, data);
    }
  }

  /// The namespace connected. The first of its connect frame and
  /// [RealtimeLease.ready] to say so subscribes every followed live topic, and
  /// the other changes nothing. An ask still waiting its turn is called off.
  ///
  /// The reconnect backoff goes on from where it was until a live topic
  /// joins. A server that takes each connect and then drops it, or refuses
  /// every frame, is then asked ever more slowly.
  void _connectOpened() {
    if (_connected) return;
    _connected = true;
    _connectEpoch += 1;
    _socketConfirmed = null;
    _down = null;
    _cancelReconnect();
    _log.debug('The live namespace connected');
    _scheduleFlush();
  }

  /// Subscribes, at the end of the turn, every followed live topic not yet
  /// subscribed on this connect.
  void _scheduleFlush() {
    if (_flushScheduled || !_connected) return;
    _flushScheduled = true;
    scheduleMicrotask(_flush);
  }

  void _flush() {
    _flushScheduled = false;
    final lease = _lease;
    if (lease == null || !_connected) return;
    final batch = [
      for (final topic in _topics.values)
        // A live topic an ask on this connect already covers waits on it.
        if (_unsent(topic) && topic.askedOn != _connectEpoch) topic,
    ];
    if (batch.isEmpty) return;
    final guard = _guard;
    final userId = _userId;
    if (guard == null) {
      _subscribe(lease, batch);
    } else {
      unawaited(_confirmThenSubscribe(lease, guard, userId, batch));
    }
  }

  /// Whether the live [topic] is yet to be subscribed on this connect, or
  /// again.
  bool _unsent(_Topic topic) =>
      topic.subscribedOn != _connectEpoch || topic.due;

  /// Asks [guard] whether the session is still [userId]'s, and subscribes
  /// [batch] if it is (#1127).
  ///
  /// What the answer finds may have moved on. The batch is dropped if the
  /// lease was let go of or its connect ended meanwhile: the next connect
  /// asks again. Of the rest, only live topics still followed, by the entry
  /// that was asked about, are subscribed or told. No other flush on this
  /// connect sends theirs meanwhile, as each leaves a live topic an ask
  /// covers to it.
  ///
  /// Anything but [SessionConfirmation.confirmed] sends nothing and
  /// interrupts each of them, as not followed on this connect.
  /// [SessionConfirmation.unanswered] asks again for each after its own
  /// backoff, as the layer goes on trying whatever stops a live topic.
  /// [SessionConfirmation.notThisUser] starts no wait: the session layer
  /// acts on another user's session, and the next flush, a follow's, a
  /// connect's, another live topic's backoff or [retry], asks for them
  /// again.
  ///
  /// A session confirmed on a socket whose first answer was anything else
  /// sends nothing either: see [_replaceSocket].
  ///
  /// A guard with no [userId] to ask about, which the constructor's assert
  /// rules out, reads as unanswered: it fails closed, sending nothing.
  Future<void> _confirmThenSubscribe(
    RealtimeLease lease,
    SessionIdentityGuard guard,
    String? userId,
    List<_Topic> batch,
  ) async {
    final connect = _connectEpoch;
    for (final topic in batch) {
      topic.askedOn = connect;
    }
    final answer = userId == null
        ? SessionConfirmation.unanswered
        : await askSessionGuard(guard, userId, log: _log);
    for (final topic in batch) {
      if (topic.askedOn == connect) topic.askedOn = null;
    }
    // A lease let go of ends its connect too, and the count goes on over
    // the next lease's.
    if (!_connected || _connectEpoch != connect) {
      _log.debug('Dropped live subscribes whose connect has ended');
      return;
    }
    final confirmed = answer == SessionConfirmation.confirmed;
    final socketConfirmed = _socketConfirmed ??= confirmed;
    final asked = [
      for (final topic in batch)
        if (identical(_topics[topic.name], topic)) topic,
    ];
    if (asked.isEmpty) return;
    if (confirmed) {
      if (socketConfirmed) {
        _subscribe(lease, asked);
      } else {
        _replaceSocket();
      }
      return;
    }
    _log.debug(
      'The session was not confirmed; live subscribes were not sent',
      context: {'answer': answer.name},
    );
    for (final topic in asked) {
      _interrupt(
        topic,
        const LiveTopicInterrupted(
          code: LiveTopicInterrupted.sessionNotConfirmed,
        ),
      );
      if (answer == SessionConfirmation.unanswered) {
        _resubscribeLater(topic);
      } else {
        // Another user's session waits on no backoff, not even one left
        // from an earlier ask that went unanswered.
        topic.stopWaiting();
      }
    }
  }

  /// The session is this user's again, or could be confirmed at last, but the
  /// socket connected while it wasn't, and may be another user's for as long
  /// as it lasts. Connects afresh, with the cookie as it is now. Nothing is
  /// subscribed on the old socket, and the new connect asks the guard again.
  void _replaceSocket() {
    _log.debug(
      'The session was confirmed after the live socket connected; '
      'connecting afresh',
    );
    // Told before the drop this makes, which is then no new cause.
    _namespaceDown(
      const LiveTopicInterrupted(
        code: LiveTopicInterrupted.sessionNotConfirmed,
      ),
    );
    unawaited(_askAfresh());
  }

  /// Sends the signal [name] on [subscription]'s live topic, or drops it: see
  /// [LiveTopicSubscription.signal].
  void _signal(_Subscription subscription, String name) {
    // Looked at before the guard is asked, so that a signal with nowhere to
    // go costs no ask.
    if (_signalLease(subscription) == null) return;
    final guard = _guard;
    if (guard == null) {
      _sendSignal(subscription, name);
    } else if (subscription.entry.signalling.add(name)) {
      unawaited(_confirmThenSignal(subscription, guard, name));
    }
  }

  /// The lease a signal of [subscription]'s can go out on now, and null when
  /// none can.
  RealtimeLease? _signalLease(_Subscription subscription) {
    final lease = _lease;
    if (lease == null ||
        !_connected ||
        !lease.connected ||
        subscription.ended ||
        !subscription.entry.joined) {
      return null;
    }
    return lease;
  }

  /// Asks [guard] whether the session is still [_userId]'s, and sends the
  /// signal if it is. One whose connect ended meanwhile is dropped: it would
  /// go out late, on another socket.
  Future<void> _confirmThenSignal(
    _Subscription subscription,
    SessionIdentityGuard guard,
    String name,
  ) async {
    final connect = _connectEpoch;
    final userId = _userId;
    final answer = userId == null
        ? SessionConfirmation.unanswered
        : await askSessionGuard(guard, userId, log: _log);
    subscription.entry.signalling.remove(name);
    if (answer != SessionConfirmation.confirmed || _connectEpoch != connect) {
      return;
    }
    _sendSignal(subscription, name);
  }

  void _sendSignal(_Subscription subscription, String name) {
    final lease = _signalLease(subscription);
    if (lease == null) return;
    _send(
      lease,
      LiveWire.signal,
      subscription.topic,
      _newCorrelationId(),
      name: name,
    );
  }

  /// Sends a subscribe for each of [topics], on [lease], and waits up to
  /// [_answerWait] for each one's answer. One the socket can't take is
  /// interrupted at once. Either is tried again after its backoff.
  void _subscribe(RealtimeLease lease, List<_Topic> topics) {
    for (final topic in topics) {
      final id = _newCorrelationId();
      // This is the try a wait was for: one left waiting would come due
      // after the live topic joined, and subscribe it again.
      topic
        ..stopWaiting()
        ..settle()
        ..subscribedOn = _connectEpoch
        ..due = false;
      _log.debug('Subscribing to a live topic', context: {'topic': topic.name});
      if (_send(lease, LiveWire.subscribe, topic.name, id)) {
        topic
          ..sentOn = _connectEpoch
          ..awaitAnswer(id, _answerWait, () => _unanswered(topic));
        // This is the later frame, and decides: an unsubscribe of the
        // following before is no longer to be retried.
        _unsubscribes.remove(topic.name)?.stopWaiting();
      } else {
        _interrupt(topic, const LiveTopicInterrupted());
        _resubscribeLater(topic);
      }
    }
  }

  /// The latest subscribe of [topic] has gone [_answerWait] with no answer:
  /// the server's check hangs, or a frame was lost. It is subscribed again
  /// after its backoff, and an answer that comes before then still counts.
  void _unanswered(_Topic topic) {
    _log.debug(
      'A live subscribe went unanswered',
      context: {'topic': topic.name},
    );
    _interrupt(topic, const LiveTopicInterrupted());
    _resubscribeLater(topic);
  }

  /// Sends `event {topic, correlationId}` on [lease], with a signal's [name]
  /// beside them, and says whether the socket took it. A frame it can't take
  /// is logged and dropped, never thrown: most go out at the end of a turn or
  /// from a timer, where nothing would catch it.
  bool _send(
    RealtimeLease lease,
    String event,
    String topic,
    String id, {
    String? name,
  }) {
    try {
      lease.emit(event, {'topic': topic, 'name': ?name, 'correlationId': id});
      return true;
    } on Object catch (error) {
      _log.debug(
        'Could not send a live frame',
        context: {'event': event, 'topic': topic},
        error: error,
      );
      return false;
    }
  }

  /// [subscription] cancelled. The last follower's cancel unfollows its
  /// live topic: see the class doc.
  void _unfollowed(_Subscription subscription) {
    final topic = subscription.entry;
    if (!topic.followers.remove(subscription) || topic.followers.isNotEmpty) {
      return;
    }
    // A live topic already lost has no entry to remove.
    if (!identical(_topics[topic.name], topic)) return;
    _topics.remove(topic.name);
    topic
      ..settle()
      ..stopWaiting();
    final lease = _lease;
    try {
      if (lease != null &&
          lease.connected &&
          _connected &&
          topic.sentOn == _connectEpoch) {
        final unsubscribe = _Unsubscribe(
          topic.name,
          LiveBackoff(random: _random),
        );
        // Removed first, so that it goes in as the newest.
        _unsubscribes.remove(topic.name)?.stopWaiting();
        _unsubscribes[topic.name] = unsubscribe;
        _forgetOldestUnsubscribe(keep: unsubscribe);
        _sendUnsubscribe(lease, unsubscribe);
      }
    } finally {
      // Whatever became of the unsubscribe, the lease isn't kept for a live
      // topic nobody follows.
      _releaseIfUnfollowed();
    }
  }

  void _sendUnsubscribe(RealtimeLease lease, _Unsubscribe unsubscribe) {
    _log.debug(
      'Unsubscribing from a live topic',
      context: {'topic': unsubscribe.topic},
    );
    final id = unsubscribe.latestId = _newCorrelationId();
    if (!_send(lease, LiveWire.unsubscribe, unsubscribe.topic, id)) {
      // The server can't refuse a frame it never had, so nothing else would
      // try it again.
      _unsubscribeLater(unsubscribe);
    }
  }

  /// Past [_unsubscribesKept], forgets the oldest unsubscribe that has
  /// nothing left to do: one not waiting to go out again, and not [keep],
  /// the one about to be sent. One waiting goes on, past the cap if need be.
  void _forgetOldestUnsubscribe({required _Unsubscribe keep}) {
    if (_unsubscribes.length <= _unsubscribesKept) return;
    final oldest = _unsubscribes.values
        .where(
          (unsubscribe) =>
              unsubscribe.timer == null && !identical(unsubscribe, keep),
        )
        .firstOrNull;
    if (oldest != null) _unsubscribes.remove(oldest.topic);
  }

  /// The server refused the latest unsubscribe of a live topic. One refused
  /// for now is sent again, with an id of its own, after a backoff: see
  /// [_unsubscribeLater].
  void _unsubscribeRefused(_Unsubscribe unsubscribe, LiveRefusal refusal) {
    final context = {
      'topic': unsubscribe.topic,
      'statusCode': refusal.statusCode,
    };
    if (refusal.isFinal) {
      _log.debug('A live unsubscribe was refused for good', context: context);
      _unsubscribes.remove(unsubscribe.topic);
      return;
    }
    _log.debug('A live unsubscribe was refused for now', context: context);
    _unsubscribeLater(unsubscribe);
  }

  /// Sends [unsubscribe] again, with an id of its own, once its backoff's
  /// next delay has passed. The wait is called off if a subscribe of its
  /// live topic goes out or the connect ends, as either takes it out of
  /// [_unsubscribes].
  void _unsubscribeLater(_Unsubscribe unsubscribe) {
    unsubscribe
      // Answered, or never sent: a refusal of that id retries nothing more.
      ..latestId = null
      ..timer = Timer(unsubscribe.backoff.next(), () {
        unsubscribe.timer = null;
        final lease = _lease;
        if (lease == null || !_connected) return;
        _sendUnsubscribe(lease, unsubscribe);
      });
  }

  /// Forgets every unsubscribe sent, and stops the ones waiting to go out
  /// again: the server has forgotten the subscriptions they were for.
  void _forgetUnsubscribes() {
    for (final unsubscribe in _unsubscribes.values) {
      unsubscribe.stopWaiting();
    }
    _unsubscribes.clear();
  }

  /// The followed live topic [data] names, with the frame's body. Null, and
  /// logged, when it names none or one nobody follows.
  ({_Topic topic, Map<Object?, Object?> body})? _followed(
    String event,
    Object? data,
  ) {
    final named = topicOf(data);
    if (named == null) {
      _log.debug(
        'Ignored a live frame that names no topic',
        context: {'event': event},
      );
      return null;
    }
    final topic = _topics[named.topic];
    if (topic == null) {
      _log.debug(
        'Ignored a frame of a live topic nobody follows',
        context: {'event': event, 'topic': named.topic},
      );
      return null;
    }
    return (topic: topic, body: named.body);
  }

  void _subscribed(Object? data) {
    final followed = _followed(LiveWire.subscribed, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    final id = body['correlationId'];
    if (id is! String || id != topic.latestId) {
      _log.debug(
        'Ignored an answer to a subscribe that is not the latest',
        context: {'topic': topic.name},
      );
      return;
    }
    _log.debug('Joined a live topic', context: {'topic': topic.name});
    topic
      // Answered: the same answer heard again joins nothing.
      ..settle()
      // Nothing is left to retry.
      ..stopWaiting()
      ..due = false
      ..joined = true
      ..interruption = null
      ..state = body['state']
      ..backoff.reset();
    // The server honours the session after all.
    _letGoOfHold();
    for (final follower in topic.followers) {
      follower.joined(topic.state);
    }
  }

  void _stateChanged(Object? data) {
    final followed = _followed(LiveWire.state, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    final state = topic.state = body['state'];
    for (final follower in topic.followers) {
      follower.hear(LiveTopicStateChanged(state: state));
    }
  }

  /// The server took the socket out of a live topic, as access was refused.
  /// That loses it, unless a later subscribe decides instead: one revoked,
  /// unfollowed and followed again in quick succession hears the revoke of
  /// the following before.
  ///
  /// - **That subscribe is yet to go out,** as while the session guard is
  ///   asked: the revoke is not its concern.
  /// - **It went out and isn't answered.** The revoke may be of the following
  ///   before, or of this one, as the server joins, and may revoke before it
  ///   answers. So its answer can't be trusted, as after `topic:unavailable`,
  ///   and the live topic is subscribed again after its backoff. If access
  ///   really is refused, the refusal of that one loses it.
  void _revoked(Object? data) {
    final followed = _followed(LiveWire.revoked, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    final code = stringOrNull(body['code']);
    if (topic.sentOn != _connectEpoch) {
      _log.debug(
        'Ignored a revoke from before the live topic was followed again',
        context: {'topic': topic.name},
      );
    } else if (topic.latestId != null) {
      _outOfTopic(topic, code);
    } else {
      _lose(topic, LiveTopicLost(code: code));
    }
  }

  /// The server took the socket out of a live topic, as it couldn't re-check
  /// access. Not final: it is subscribed again after its backoff.
  void _unavailable(Object? data) {
    final followed = _followed(LiveWire.unavailable, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    _outOfTopic(topic, stringOrNull(body['code']));
  }

  /// The server took the socket out of [topic], with [code], and not for
  /// good. An answer to a subscribe still out can no longer be trusted: the
  /// server joins, and may take the socket out again before it answers.
  void _outOfTopic(_Topic topic, String? code) {
    topic.settle();
    _interrupt(topic, LiveTopicInterrupted(code: code));
    _resubscribeLater(topic);
  }

  /// Subscribes the live [topic] again once its backoff's next delay has
  /// passed, unless that is already waiting. Without a connect there is
  /// nothing to wait for: the next one subscribes every live topic. A
  /// subscribe of it that goes out first calls the wait off.
  void _resubscribeLater(_Topic topic) {
    if (!_connected || topic.timer != null) return;
    topic.timer = Timer(topic.backoff.next(), () {
      topic
        ..timer = null
        ..due = true;
      _scheduleFlush();
    });
  }

  /// A refused frame, mapped back to its live topic by its correlation id.
  /// Only a refusal of a live topic's latest subscribe, or of its latest
  /// unsubscribe since, counts.
  ///
  /// A final refusal of a subscribe loses the live topic, and any other
  /// interrupts it until it is subscribed again, after its backoff. A 401
  /// also refuses the session, as [_sessionRefused] says.
  void _refused(Object? data) {
    final refusal = parseRefusal(data);
    if (refusal == null) {
      _log.debug('Ignored a live refusal with no correlation id');
      return;
    }
    final topic = _topics.values
        .where((topic) => topic.latestId == refusal.correlationId)
        .firstOrNull;
    if (topic == null) {
      final unsubscribe = _unsubscribes.values
          .where((unsubscribe) => unsubscribe.latestId == refusal.correlationId)
          .firstOrNull;
      if (unsubscribe != null) {
        _unsubscribeRefused(unsubscribe, refusal);
        return;
      }
      _log.debug(
        'Ignored a live refusal of a frame that is not a latest one',
        context: {'pattern': refusal.pattern, 'statusCode': refusal.statusCode},
      );
      return;
    }
    if (!refusal.isFinal) {
      _log.debug(
        'A live subscribe was refused for now',
        context: {'topic': topic.name, 'statusCode': refusal.statusCode},
      );
      // The session refused, as `auth:error` says it: reported once for
      // each hold, and the namespace asked for at the cap should it drop.
      if (refusal.statusCode == 401) _sessionRefused();
      // Answered: the same refusal heard again retries nothing more.
      topic.settle();
      _interrupt(
        topic,
        LiveTopicInterrupted(
          code: refusal.code,
          statusCode: refusal.statusCode,
        ),
      );
      _resubscribeLater(topic);
      return;
    }
    _lose(
      topic,
      LiveTopicLost(code: refusal.code, statusCode: refusal.statusCode),
    );
  }

  void _topicFrame(String event, Object? data) {
    final followed = _followed(event, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    final frame = LiveTopicFrame(event: event, data: body['data']);
    for (final follower in topic.followers) {
      follower.hear(frame);
    }
  }

  /// Ends the live [topic] for good: each follower hears [lost], and its
  /// events are done. The server holds no subscription to undo.
  void _lose(_Topic topic, LiveTopicLost lost) {
    _log.debug(
      'Lost a live topic',
      context: {'topic': topic.name, 'statusCode': lost.statusCode},
    );
    _topics.remove(topic.name);
    topic
      ..settle()
      ..stopWaiting();
    for (final follower in topic.followers) {
      follower.end(lost);
    }
    topic.followers.clear();
    _releaseIfUnfollowed();
  }
}

/// One followed live topic: its followers, and where it stands with the
/// server.
final class _Topic {
  _Topic(this.name, this.backoff);

  final String name;

  /// Paces the live topic's own retries, of a subscribe refused for now or
  /// after the server couldn't re-check access. Starts over once it joins.
  final LiveBackoff backoff;

  /// Waits out [backoff] before the live topic is subscribed again. Called
  /// off once a subscribe of it goes out, or it joins.
  Timer? timer;

  /// Whether the live topic is to be subscribed again on the connect its
  /// latest subscribe already went out on.
  bool due = false;

  /// Every follower, in the order they followed.
  final Set<_Subscription> followers = {};

  /// The correlation id of the latest subscribe, the only one whose answer
  /// counts. Null before one has gone out on this connect, and again once
  /// that one is settled: answered or refused, or no longer to be trusted.
  /// One that outlasts its wait keeps it, as a late answer still counts.
  String? get latestId => _latestId;
  String? _latestId;

  /// Waits for the latest subscribe's answer. Null once it has come, or is
  /// overdue.
  Timer? _answer;

  /// Whether the latest subscribe may still be answered in time.
  bool get awaitingAnswer => _answer != null;

  /// The connect the latest subscribe was made on, whether or not the socket
  /// took it. It gates the next try: see [due].
  int? subscribedOn;

  /// The connect a subscribe last went out on, that the socket took. Only
  /// that is undone when the live topic is unfollowed, and only a revoke
  /// heard since can be of this following.
  int? sentOn;

  /// The connect on which the session guard is being asked about this live
  /// topic, while it is. A flush on that connect leaves it to that ask, so a
  /// guard that never answers strands its batch until the next reconnect:
  /// its contract promises never to throw, and its REST call is expected to
  /// time out.
  int? askedOn;

  /// Whether the server took a subscribe, with [state] as the follower's
  /// state since.
  bool joined = false;
  Object? state;

  /// The signals waiting on the session guard, by name. One of a name already
  /// here is dropped, so that none pile up behind a slow ask and go out
  /// together.
  final Set<String> signalling = {};

  /// What the followers were last told of the gap the live topic is in.
  /// Null while it isn't interrupted.
  LiveTopicInterrupted? interruption;

  /// The latest subscribe went out with [id]. [overdue] is called once it has
  /// gone [wait] without being settled.
  void awaitAnswer(String id, Duration wait, void Function() overdue) {
    _latestId = id;
    _answer = Timer(wait, () {
      _answer = null;
      overdue();
    });
  }

  /// No answer to the latest subscribe counts any more.
  void settle() {
    _latestId = null;
    _answer?.cancel();
    _answer = null;
  }

  /// Calls off the wait to subscribe again.
  void stopWaiting() {
    timer?.cancel();
    timer = null;
  }
}

/// One unsubscribe sent for a live topic nobody follows any more, kept in
/// case the server refuses it.
final class _Unsubscribe {
  _Unsubscribe(this.topic, this.backoff);

  final String topic;

  /// Paces the retries of an unsubscribe refused for now.
  final LiveBackoff backoff;

  /// The correlation id of the latest unsubscribe sent, the only one whose
  /// refusal counts. Null while one refused waits to go out again.
  String? latestId;

  /// Waits out [backoff] before the unsubscribe goes out again.
  Timer? timer;

  /// Calls off the wait to send it again.
  void stopWaiting() {
    timer?.cancel();
    timer = null;
  }
}

/// One follower of a [_Topic].
final class _Subscription implements LiveTopicSubscription {
  _Subscription(this._live, this.entry);

  final LiveTopicsImpl _live;
  final _Topic entry;

  /// Cancelling the listen ends the follow, as [cancel] does. The callback
  /// returns nothing, as a listen whose cancel returns a future hears its
  /// done only once that future completes.
  late final StreamController<LiveTopicEvent> _events =
      StreamController<LiveTopicEvent>(onCancel: () => unawaited(cancel()));

  /// Whether this follower has heard a [LiveTopicJoined] or a
  /// [LiveTopicInterrupted], so that its next join comes after a gap and is
  /// resumed. A frame or a state change heard before the first join doesn't
  /// count: nothing was missed.
  bool _stood = false;

  @override
  String get topic => entry.name;

  @override
  Stream<LiveTopicEvent> get events => _events.stream;

  /// Whether the follow is over: cancelled, lost or closed.
  bool get ended => _events.isClosed;

  @override
  void signal(String name) => _live._signal(this, name);

  /// Idempotent: [end] closes the events, whose done then cancels the
  /// listen, which calls this again.
  ///
  /// Never throws. A cancelled listen waits on nothing that could catch it,
  /// and a feature cancels as it goes, with nothing to do about an
  /// unsubscribe that couldn't be made.
  @override
  Future<void> cancel() async {
    if (_events.isClosed) return;
    end();
    try {
      _live._unfollowed(this);
    } on Object catch (error) {
      LiveTopicsImpl._log.debug(
        'Could not unsubscribe from a live topic',
        context: {'topic': topic},
        error: error,
      );
    }
  }

  /// The live topic joined, with [state].
  void joined(Object? state) =>
      hear(LiveTopicJoined(state: state, resumed: _stood));

  void hear(LiveTopicEvent event) {
    if (_events.isClosed) return;
    if (event is LiveTopicJoined || event is LiveTopicInterrupted) {
      _stood = true;
    }
    _events.add(event);
  }

  /// Ends the events, with [last] as their last event when there is one.
  void end([LiveTopicEvent? last]) {
    if (last != null) hear(last);
    unawaited(_events.close());
  }
}
