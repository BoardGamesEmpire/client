import 'dart:async';
import 'dart:math';

import 'package:dio_network/src/realtime/live_backoff.dart';
import 'package:dio_network/src/realtime/live_wire.dart';
import 'package:interfaces/services.dart' show SessionRejectionSignal;
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// [LiveTopics] over one lease on the session's `live` namespace (#1127).
///
/// ## The lease
///
/// The first follow of any topic takes the lease and asks it to connect.
/// The lease is let go of at the end of the turn in which the last topic
/// was unfollowed, and only if nothing is followed by then, so a screen that
/// moves from one topic to another in one turn keeps the socket rather than
/// connecting the namespace again. [close] lets go of it at once. Whatever
/// was waiting to try again goes with the lease, and the next one starts
/// over.
///
/// ## Subscribing
///
/// Followers of one topic share one entry, and the topic one subscribe. Each
/// connect of the namespace, told by its connect frame or by
/// [RealtimeLease.ready] completing while connected, whichever comes first,
/// subscribes each followed topic once. The subscribes of one turn go out
/// together, at the end of the turn, as `subscribe {topic, correlationId}`.
/// A disconnect ends that connect, and the next one subscribes every topic
/// again, as the server keeps no subscription across a reconnect.
///
/// ## The latest frame decides
///
/// The server settles each topic by the latest `subscribe` or `unsubscribe`
/// the socket sent, and may answer an earlier subscribe late or never. So
/// each topic remembers only its latest subscribe's correlation id, and a
/// `topic:subscribed` or a refusal carrying any other id changes nothing.
/// Nothing waits on an answer.
///
/// ## What a follower hears
///
/// - `topic:subscribed` joins the topic: [LiveTopicJoined], with its state.
///   A new follower of a joined topic hears it at once, with the state as it
///   stands. A join is resumed when its follower has already heard a
///   [LiveTopicJoined] or a [LiveTopicInterrupted], that is after a gap. A
///   frame or a state change heard before the first join doesn't count.
/// - A topic frame, any other event whose body names a followed topic, is a
///   [LiveTopicFrame] with the body's `data`, whether or not the topic has
///   joined yet: the server joins, publishes, and only then answers. A frame
///   for a topic nobody follows is dropped.
/// - `topic:state` is a [LiveTopicStateChanged], and sets the state a new
///   follower joins with.
/// - `topic:revoked`, or a final refusal of the latest subscribe (any 4xx but
///   429), loses the topic: its followers hear [LiveTopicLost] and their
///   events are done.
/// - Anything that stops a topic being followed for now interrupts it:
///   [LiveTopicInterrupted], with the code and status there were. While the
///   topic stays interrupted, a cause is told again only when its code or
///   status differs from what was last told: the same failure met on every
///   try says nothing new, and another, such as the server refusing the
///   session (a 401) during an outage, does. A new follower of an
///   interrupted topic hears at once what the others last heard, and so
///   does the first follower of a topic followed while the namespace is
///   down.
///
/// A frame that can't be read, or is for no one, is logged at debug and
/// dropped. Nothing about a frame's payload is logged.
///
/// ## Staying followed
///
/// An interrupted topic is tried again until it joins, is lost or is
/// unfollowed. Nothing gives up. Each wait is a [LiveBackoff]'s: jittered,
/// under a cap that doubles from 1 s to 30 s.
///
/// - **The namespace drops, or can't connect,** the first time included.
///   Every topic is interrupted, with the handshake's status if the server
///   refused it. The lease is asked for the namespace again
///   ([RealtimeLease.ready]) after a backoff of the namespace's own, and
///   again after each ask that fails, whatever socket.io is doing about it
///   meanwhile. A connect, socket.io's or an ask's, subscribes every topic
///   again and starts that backoff over, unless a refusal holds it, as
///   below.
/// - **The server refuses the session,** with a 401 on the handshake or with
///   `auth:error`, after which it closes the socket. Every topic is
///   interrupted with status 401, and the session is reported to the
///   `sessionRejection` signal, to be re-read as after a REST 401 (#484).
///   The asks go on, each under the backoff's 30 s cap: if the session has
///   ended, its scope closes this, and if it hasn't, the topics come back by
///   themselves. A 403 on the handshake, an anonymous session, is asked
///   again as slowly, and reported nowhere. The slow asks and the one report
///   last until a topic joins or [retry] runs, so a refusal that stands is
///   reported once, not on every ask. A connect alone doesn't end them: a
///   server can take the handshake and still refuse every frame.
/// - **`topic:unavailable`, or a subscribe refused for now** (a 429, a 5xx,
///   or no status) interrupts its topic, which is subscribed again after a
///   backoff of the topic's own. That backoff starts over once the topic
///   joins.
/// - **[retry]** does it now. It does nothing unless a topic is interrupted.
///   Otherwise every backoff starts over, and no interrupted topic waits any
///   longer: a namespace that is down is asked for at once, and on one that
///   is connected each interrupted topic is subscribed again, unless its
///   subscribe is still waiting on an answer.
///
/// ## Unfollowing
///
/// A follower unfollows by cancelling its subscription, or by cancelling its
/// listen on the events, and either or both count once. The last follower's
/// going unsubscribes the topic, as `unsubscribe {topic, correlationId}`
/// with an id of its own, if its subscribe went out on this connect and the
/// namespace is connected. A subscribe that hadn't gone out is simply never
/// sent.
///
/// The server answers an unsubscribe only to refuse it. One refused for now
/// is sent again after a backoff of its own, unless its topic is followed
/// again or the connect ends first, and one refused for good is dropped.
/// [retry] leaves these alone.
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
    Random? random,
    this._newCorrelationId = uuidV4,
  }) : _random = random ?? Random();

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

  /// As many unsubscribes as [_unsubscribes] remembers: as many topics as
  /// the server lets one socket follow.
  static const int _unsubscribesKept = 200;

  /// Each followed topic, by name.
  final Map<String, _Topic> _topics = {};

  /// The unsubscribes sent on this connect, by topic, oldest first, so that
  /// a refusal of one can be mapped back to its topic and retried. The
  /// server answers one it takes with nothing, so each is kept until its
  /// topic is followed again, the connect ends, or [_unsubscribesKept] newer
  /// ones have gone out.
  final Map<String, _Unsubscribe> _unsubscribes = {};

  /// The lease on `live`, while any topic is followed.
  RealtimeLease? _lease;
  StreamSubscription<RealtimeFrame>? _frames;

  /// Counts the namespace's connects. A topic is subscribed at most once in
  /// each.
  int _connect = 0;

  /// Whether the namespace is connected, as far as its frames and
  /// [RealtimeLease.ready] have told: from a connect to the next disconnect.
  bool _connected = false;

  /// Why the namespace can't serve, as last told, while it is known to be
  /// down. A topic first followed meanwhile starts interrupted with it.
  LiveTopicInterrupted? _down;

  /// Paces the asks for a namespace that is down. Starts over each time it
  /// connects, unless a refusal holds it at its cap: see [_sessionRefused].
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
      // The subscribe to come is the later frame, and decides.
      _unsubscribes.remove(topic)?.stopWaiting();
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

  /// Ends every subscription's events, and stops every topic's wait to be
  /// subscribed again.
  void _endTopics() {
    final topics = [..._topics.values];
    _topics.clear();
    for (final topic in topics) {
      topic.stopWaiting();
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
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _letGoOfHold();
    for (final topic in _topics.values) {
      if (topic.interruption == null) continue;
      topic
        ..stopWaiting()
        ..backoff.reset()
        // A subscribe still waiting on its answer is this try already.
        ..due = topic.latestId == null;
    }
    if (_connected) {
      _scheduleFlush();
    } else {
      await _askReady();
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
    return _asked ??= _ask(lease);
  }

  Future<void> _ask(RealtimeLease lease) async {
    final ask = _asking = Object();
    Object? failure;
    try {
      // Through sync(), so that even a ready() that throws outright answers
      // in a later turn, once [_asked] holds this ask.
      await Future<void>.sync(lease.ready);
    } on Object catch (error) {
      failure = error;
    }
    // The lease was let go of or ended meanwhile, so no one wants its answer.
    if (!identical(ask, _asking)) return;
    _asking = null;
    _asked = null;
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

  /// The namespace couldn't connect, as [error] says: every topic is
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

  /// The server no longer honours the session, on the handshake or on
  /// `auth:error`. The session is reported, to be re-read as after a REST
  /// 401 (#484), and the asks go on at the backoff's cap: if the session has
  /// really ended the scope closes and this with it, and if it hasn't, the
  /// topics come back by themselves.
  ///
  /// Reported once for each hold. A refusal that stands is met again on
  /// every ask, and would otherwise have the session re-read each time, for
  /// as long as a topic is followed.
  ///
  /// The hold outlasts a connect, and ends with [_letGoOfHold] once a topic
  /// joins: a server can take the handshake and still refuse every frame,
  /// and socket.io reconnects the socket it closes after `auth:error` within
  /// a second or so, by itself.
  void _sessionRefused() {
    final signal = _sessionRejection;
    if (signal != null && !_reported) unawaited(_report(signal));
    _reported = true;
    _reconnectBackoff.holdAtCap();
  }

  /// Starts the reconnect backoff over, ending a hold, so that the next
  /// refusal of the session is reported again. A topic joined, which says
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

  /// The namespace can't serve, as [why] says. The connect it was on, if
  /// any, is over: the server forgets every subscription with it, and an
  /// answer to one sent before is out of date. Every topic is interrupted.
  void _namespaceDown(LiveTopicInterrupted why) {
    _connected = false;
    _down = why;
    _forgetUnsubscribes();
    for (final topic in _topics.values) {
      topic
        ..latestId = null
        ..stopWaiting();
      _interrupt(topic, why);
    }
  }

  /// [topic] isn't followed right now, as [why] says. Its followers hear so,
  /// unless it is what they were last told of this gap: a cause met again,
  /// as on each ask of a namespace that stays down, says nothing new. One
  /// with another code or status does.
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
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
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
  /// [RealtimeLease.ready] to say so subscribes every followed topic, and
  /// the other changes nothing. An ask still waiting its turn is called off.
  ///
  /// The reconnect backoff starts over, unless a refusal holds it: that
  /// lasts until a topic joins, as [_sessionRefused] says.
  void _connectOpened() {
    if (_connected) return;
    _connected = true;
    _connect += 1;
    _down = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    if (!_reconnectBackoff.held) _reconnectBackoff.reset();
    _log.debug('The live namespace connected');
    _scheduleFlush();
  }

  /// Subscribes, at the end of the turn, every followed topic not yet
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
    for (final topic in _topics.values) {
      if (topic.subscribedOn == _connect && !topic.due) continue;
      final id = _newCorrelationId();
      topic
        ..latestId = id
        ..subscribedOn = _connect
        ..due = false;
      _log.debug('Subscribing to a live topic', context: {'topic': topic.name});
      _send(lease, LiveWire.subscribe, topic.name, id);
    }
  }

  /// Sends `event {topic, correlationId}` on [lease]. A frame the socket
  /// can't take is logged and dropped, never thrown: most go out at the end
  /// of a turn or from a timer, where nothing would catch it.
  void _send(RealtimeLease lease, String event, String topic, String id) {
    try {
      lease.emit(event, {'topic': topic, 'correlationId': id});
    } on Object catch (error) {
      _log.debug(
        'Could not send a live frame',
        context: {'event': event, 'topic': topic},
        error: error,
      );
    }
  }

  /// [subscription] cancelled. The last follower's cancel unfollows its
  /// topic: see the class doc.
  void _unfollowed(_Subscription subscription) {
    final topic = subscription.entry;
    if (!topic.followers.remove(subscription) || topic.followers.isNotEmpty) {
      return;
    }
    // A topic already lost has no entry to remove.
    if (!identical(_topics[topic.name], topic)) return;
    _topics.remove(topic.name);
    topic.stopWaiting();
    final lease = _lease;
    try {
      if (lease != null &&
          lease.connected &&
          _connected &&
          topic.subscribedOn == _connect) {
        final unsubscribe = _Unsubscribe(
          topic.name,
          LiveBackoff(random: _random),
        );
        _unsubscribes[topic.name] = unsubscribe;
        if (_unsubscribes.length > _unsubscribesKept) {
          _unsubscribes.remove(_unsubscribes.keys.first)?.stopWaiting();
        }
        _sendUnsubscribe(lease, unsubscribe);
      }
    } finally {
      // Whatever became of the unsubscribe, the lease isn't kept for a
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
    _send(lease, LiveWire.unsubscribe, unsubscribe.topic, id);
  }

  /// The server refused the latest unsubscribe of a topic. One refused for
  /// now is sent again, with an id of its own, after a backoff. The wait is
  /// called off if the topic is followed again or the connect ends, as
  /// either takes the unsubscribe out of [_unsubscribes].
  void _unsubscribeRefused(_Unsubscribe unsubscribe, LiveRefusal refusal) {
    final context = {
      'topic': unsubscribe.topic,
      'statusCode': refusal.statusCode,
    };
    if (isFinalRefusal(refusal.statusCode)) {
      _log.debug('A live unsubscribe was refused for good', context: context);
      _unsubscribes.remove(unsubscribe.topic);
      return;
    }
    _log.debug('A live unsubscribe was refused for now', context: context);
    unsubscribe
      // Answered: the same refusal heard again retries nothing more.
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

  /// The followed topic [data] names, with the frame's body. Null, and
  /// logged, when it names no topic or one nobody follows.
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
    return (topic: topic, body: named.rest);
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
      ..latestId = null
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

  void _revoked(Object? data) {
    final followed = _followed(LiveWire.revoked, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    final code = body['code'];
    _lose(topic, LiveTopicLost(code: code is String ? code : null));
  }

  /// The server took the socket out of a topic, as it couldn't re-check
  /// access. Not final: the topic is subscribed again after its backoff.
  void _unavailable(Object? data) {
    final followed = _followed(LiveWire.unavailable, data);
    if (followed == null) return;
    final (:topic, :body) = followed;
    final code = body['code'];
    // An answer to a subscribe still out can no longer be trusted: the
    // server joins, and may take the socket out again before it answers.
    topic.latestId = null;
    _interrupt(topic, LiveTopicInterrupted(code: code is String ? code : null));
    _resubscribeLater(topic);
  }

  /// Subscribes [topic] again once its backoff's next delay has passed,
  /// unless that is already waiting. Without a connect there is nothing to
  /// wait for: the next one subscribes every topic.
  void _resubscribeLater(_Topic topic) {
    if (!_connected || topic.timer != null) return;
    topic.timer = Timer(topic.backoff.next(), () {
      topic
        ..timer = null
        ..due = true;
      _scheduleFlush();
    });
  }

  /// A refused frame, mapped back to its topic by its correlation id. Only
  /// a refusal of a topic's latest subscribe, or of its latest unsubscribe
  /// since, counts.
  ///
  /// A final refusal of a subscribe loses the topic, and any other
  /// interrupts it until it is subscribed again, after its backoff.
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
    if (!isFinalRefusal(refusal.statusCode)) {
      _log.debug(
        'A live subscribe was refused for now',
        context: {'topic': topic.name, 'statusCode': refusal.statusCode},
      );
      // Answered: the same refusal heard again retries nothing more.
      topic.latestId = null;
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

  /// Ends [topic] for good: each follower hears [lost], and its events are
  /// done. The server holds no subscription to undo.
  void _lose(_Topic topic, LiveTopicLost lost) {
    _log.debug(
      'Lost a live topic',
      context: {'topic': topic.name, 'statusCode': lost.statusCode},
    );
    _topics.remove(topic.name);
    topic.stopWaiting();
    for (final follower in topic.followers) {
      follower.end(lost);
    }
    topic.followers.clear();
    _releaseIfUnfollowed();
  }
}

/// One followed topic: its followers, and where it stands with the server.
final class _Topic {
  _Topic(this.name, this.backoff);

  final String name;

  /// Paces the topic's own retries, of a subscribe refused for now or after
  /// the server couldn't re-check access. Starts over once the topic joins.
  final LiveBackoff backoff;

  /// Waits out [backoff] before the topic is subscribed again.
  Timer? timer;

  /// Whether the topic is to be subscribed again on the connect its latest
  /// subscribe already went out on.
  bool due = false;

  /// Every follower, in the order they followed.
  final Set<_Subscription> followers = {};

  /// The correlation id of the latest subscribe, the only one whose answer
  /// counts. Null before one has gone out on this connect.
  String? latestId;

  /// The connect the latest subscribe went out on.
  int? subscribedOn;

  /// Whether the server took a subscribe, with [state] as the follower's
  /// state since.
  bool joined = false;
  Object? state;

  /// What the followers were last told of the gap the topic is in. Null
  /// while it isn't interrupted.
  LiveTopicInterrupted? interruption;

  /// Calls off the wait to subscribe again.
  void stopWaiting() {
    timer?.cancel();
    timer = null;
  }
}

/// One unsubscribe sent for a topic nobody follows any more, kept in case
/// the server refuses it.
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

  /// The topic joined, with [state].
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
