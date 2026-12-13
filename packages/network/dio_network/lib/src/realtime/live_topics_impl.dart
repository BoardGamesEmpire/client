import 'dart:async';

import 'package:dio_network/src/realtime/live_wire.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// [LiveTopics] over one lease on the session's `live` namespace (#1127).
///
/// ## The lease
///
/// The first follow of any topic takes the lease and waits for it to
/// connect. The lease is let go of at the end of the turn in which the last
/// topic was unfollowed, and only if nothing is followed by then, so a screen
/// that moves from one topic to another in one turn keeps the socket rather
/// than connecting the namespace again. [close] lets go of it at once.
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
///
/// A frame that can't be read, or is for no one, is logged at debug and
/// dropped. Nothing about a frame's payload is logged.
///
/// ## Unfollowing
///
/// A follower unfollows by cancelling its subscription, or by cancelling its
/// listen on the events, and either or both count once. The last follower's
/// going unsubscribes the topic, as `unsubscribe {topic, correlationId}`
/// with an id of its own, if its subscribe went out on this connect and the
/// namespace is connected. A subscribe that hadn't gone out is simply never
/// sent.
final class LiveTopicsImpl implements LiveTopics {
  LiveTopicsImpl(this._connection, {this._newCorrelationId = uuidV4});

  final RealtimeConnection _connection;

  /// Mints each frame's correlation id: a UUID, which is all the server
  /// accepts. A seam for tests.
  final String Function() _newCorrelationId;

  static final BgeLogger _log = BgeLogger('bge.network.live');

  /// Each followed topic, by name.
  final Map<String, _Topic> _topics = {};

  /// The lease on `live`, while any topic is followed.
  RealtimeLease? _lease;
  StreamSubscription<RealtimeFrame>? _frames;

  /// Counts the namespace's connects. A topic is subscribed at most once in
  /// each.
  int _connect = 0;

  /// Whether the namespace is connected, as far as its frames and
  /// [RealtimeLease.ready] have told: from a connect to the next disconnect.
  bool _connected = false;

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
      entry = _topics[topic] = _Topic(topic);
      _scheduleFlush();
    }
    final subscription = _Subscription(this, entry);
    entry.followers.add(subscription);
    if (entry.joined) subscription.joined(entry.state);
    return subscription;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final topics = [..._topics.values];
    _topics.clear();
    for (final topic in topics) {
      for (final follower in topic.followers) {
        follower.end();
      }
      topic.followers.clear();
    }
    final lease = _lease;
    if (lease != null) await _letGo(lease);
  }

  // Nothing interrupts a topic yet, so there is never anything to retry.
  @override
  Future<void> retry() async {}

  /// Takes the lease, unless it is held, listens to it, and waits for it to
  /// connect.
  void _holdLease() {
    if (_lease != null) return;
    final lease = _lease = _connection.lease(LiveWire.namespace);
    _frames = lease.frames.listen(_heard, onDone: () => _leaseEnded(lease));
    unawaited(_awaitReady(lease));
  }

  Future<void> _awaitReady(RealtimeLease lease) async {
    try {
      await lease.ready();
    } on Object catch (error) {
      if (identical(lease, _lease)) _readyFailed(error);
      return;
    }
    if (identical(lease, _lease) && lease.connected) _connectOpened();
  }

  /// The namespace couldn't connect, as [error] says. Logged and otherwise
  /// left alone: socket.io goes on retrying a connect that failed on the way,
  /// and the connect frame of the one that gets through subscribes. One the
  /// server refused stays down.
  void _readyFailed(Object error) {
    _log.debug(
      'The live namespace could not connect',
      context: {
        if (error is RealtimeUnavailableException)
          'statusCode': error.statusCode,
      },
    );
  }

  /// The lease's frames ended without its being let go of: the session's
  /// connection closed under it.
  void _leaseEnded(RealtimeLease lease) {
    if (!identical(lease, _lease)) return;
    _log.debug('The live lease ended with the connection');
    _lease = null;
    _frames = null;
    _connected = false;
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
    _connected = false;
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
        _connectEnded();
      case LiveWire.subscribed:
        _subscribed(data);
      case LiveWire.state:
        _stateChanged(data);
      case LiveWire.revoked:
        _revoked(data);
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
  /// the other changes nothing.
  void _connectOpened() {
    if (_connected) return;
    _connected = true;
    _connect += 1;
    _log.debug('The live namespace connected');
    _scheduleFlush();
  }

  /// The namespace dropped. The server forgets every subscription with it,
  /// and an answer to one sent before is out of date.
  void _connectEnded() {
    if (!_connected) return;
    _connected = false;
    _log.debug('The live namespace dropped');
    for (final topic in _topics.values) {
      topic.latestId = null;
    }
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
      if (topic.subscribedOn == _connect) continue;
      final id = _newCorrelationId();
      topic
        ..latestId = id
        ..subscribedOn = _connect;
      _log.debug('Subscribing to a live topic', context: {'topic': topic.name});
      lease.emit(LiveWire.subscribe, {
        'topic': topic.name,
        'correlationId': id,
      });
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
    final lease = _lease;
    if (lease != null &&
        lease.connected &&
        _connected &&
        topic.subscribedOn == _connect) {
      _log.debug(
        'Unsubscribing from a live topic',
        context: {'topic': topic.name},
      );
      lease.emit(LiveWire.unsubscribe, {
        'topic': topic.name,
        'correlationId': _newCorrelationId(),
      });
    }
    _releaseIfUnfollowed();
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
      ..joined = true
      ..state = body['state'];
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

  /// A refused frame. Only a refusal of a topic's latest subscribe counts,
  /// and only a final one changes anything.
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
      _log.debug(
        'Ignored a live refusal of a frame that is not a latest subscribe',
        context: {'pattern': refusal.pattern, 'statusCode': refusal.statusCode},
      );
      return;
    }
    if (!isFinalRefusal(refusal.statusCode)) {
      _log.debug(
        'A live subscribe was refused for now',
        context: {'topic': topic.name, 'statusCode': refusal.statusCode},
      );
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
    for (final follower in topic.followers) {
      follower.end(lost);
    }
    topic.followers.clear();
    _releaseIfUnfollowed();
  }
}

/// One followed topic: its followers, and where it stands with the server.
final class _Topic {
  _Topic(this.name);

  final String name;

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
  @override
  Future<void> cancel() async {
    if (_events.isClosed) return;
    end();
    _live._unfollowed(this);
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
