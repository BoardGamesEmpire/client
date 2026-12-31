import 'dart:async';
import 'dart:collection';

import 'package:logging/logging.dart';
import 'package:observability/src/breadcrumbs/breadcrumb.dart';
import 'package:observability/src/breadcrumbs/breadcrumb_session.dart';
import 'package:observability/src/logging/bge_log_level.dart';
import 'package:observability/src/logging/context_log_message.dart';
import 'package:observability/src/redaction/redaction.dart';

/// Bounded ring buffer of sanitised [Breadcrumb]s captured from
/// `Logger.root` (issue #8).
///
/// When a crash or bug report is assembled, [snapshotFor] supplies what is
/// left of its session's trail among the last [capacity] log records.
/// Sanitisation happens at capture —
/// not at emit — so local dev consoles keep full fidelity while anything
/// that could leave the device is scrubbed:
///
/// - Messages run through [Redaction.redactEmailsIn].
/// - Context maps (from [ContextLogMessage] payloads, or a raw `Map`
///   logged directly) run through [Redaction.redactJsonFields] against
///   `redactedContextFields`.
/// - Stack traces are NOT buffered: `LogRecord.error` / `stackTrace` stay
///   on the live record for console handlers. Error text reaches the
///   buffer only if the caller put it in the message, where the email
///   masking applies.
///
/// Capture is level-gated by `Logger.root.level` like any other root
/// listener — records filtered out by the root level never reach the
/// buffer.
///
/// ## Whose trail a record is part of (#1517)
///
/// The buffer lasts as long as the app, through sign-outs and server
/// switches, so each record is marked with the session [sessionSource] names
/// as it is logged. The mark stays in memory beside the crumb. One whose
/// session can't be read is in no report's trail, since nothing says whose
/// it is.
class BreadcrumbBuffer {
  /// Creates a buffer holding at most [capacity] crumbs.
  ///
  /// [redactedContextFields] REPLACES (not extends) the defaults when
  /// supplied; callers wanting both spread them:
  /// `{...BreadcrumbBuffer.defaultRedactedContextFields, 'extra'}`.
  BreadcrumbBuffer({
    int capacity = defaultCapacity,
    Set<String> redactedContextFields = defaultRedactedContextFields,
  }) : assert(capacity > 0, 'capacity must be positive'),
       _capacity = capacity,
       _redactedContextFields = Set.unmodifiable(redactedContextFields);

  /// Default ring size per issue #8.
  static const int defaultCapacity = 100;

  /// Context keys scrubbed by default. Key-based (exact, case-sensitive)
  /// because context values aren't pattern-scanned — only messages are.
  static const Set<String> defaultRedactedContextFields = {
    'accessToken',
    'apiKey',
    'authorization',
    'cookie',
    'email',
    'password',
    'refreshToken',
    'secret',
    'sessionToken',
    'token',
  };

  final int _capacity;
  final Set<String> _redactedContextFields;
  final Queue<_Entry> _buffer = Queue<_Entry>();
  StreamSubscription<LogRecord>? _subscription;

  /// Reads the session now, or null with no server active. Null until set,
  /// which reads as no server active.
  ///
  /// It runs inside every log call. One that throws leaves that record's
  /// session unreadable. So does one that logs: `package:logging` refuses a
  /// record logged while another is being delivered, by throwing.
  BreadcrumbSession? Function()? sessionSource;

  /// Maximum number of crumbs retained.
  int get capacity => _capacity;

  /// Current number of buffered crumbs.
  int get length => _buffer.length;

  /// Whether the buffer is currently subscribed to `Logger.root`.
  bool get isAttached => _subscription != null;

  /// Starts capturing from `Logger.root.onRecord`, each record [where]
  /// keeps, or every one. Idempotent — calling while attached is a no-op
  /// (no duplicate subscription), and keeps the first call's [where].
  void attach({bool Function(LogRecord record)? where}) {
    if (_subscription != null) return;
    _subscription = Logger.root.onRecord.listen(
      where == null
          ? add
          : (record) {
              if (where(record)) add(record);
            },
    );
  }

  /// Stops capturing. Buffered crumbs are retained; call [clear] to drop
  /// them.
  Future<void> detach() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  /// Sanitises [record] into a [Breadcrumb] and appends it, evicting the
  /// oldest entries beyond [capacity]. Public so tests and synthetic
  /// capture paths can feed records without going through `Logger.root`.
  void add(LogRecord record) {
    _buffer.add(_toEntry(record));
    while (_buffer.length > _capacity) {
      _buffer.removeFirst();
    }
  }

  /// A point-in-time, unmodifiable copy of the buffer, oldest first,
  /// whatever session each crumb is from. A report takes [snapshotFor]
  /// instead.
  List<Breadcrumb> snapshot() =>
      List.unmodifiable([for (final entry in _buffer) entry.crumb]);

  /// The crumbs logged under [session], and those logged with no server
  /// active, oldest first, as an unmodifiable copy. With null, only the
  /// latter.
  List<Breadcrumb> snapshotFor(BreadcrumbSession? session) =>
      List.unmodifiable([
        for (final entry in _buffer)
          if (entry.readable &&
              (entry.session == null || entry.session == session))
            entry.crumb,
      ]);

  /// Drops all buffered crumbs without detaching.
  void clear() => _buffer.clear();

  /// Substituted for [Breadcrumb.message] when a raw `Map` is the log
  /// payload — `record.message` derives from `map.toString()`, which
  /// only the email pattern masks. The structured map is still
  /// captured (and redacted) in [Breadcrumb.sanitizedContext].
  static const String rawMapMessagePlaceholder = '<context map>';

  _Entry _toEntry(LogRecord record) {
    BreadcrumbSession? session;
    var readable = true;
    try {
      session = sessionSource?.call();
    } on Object {
      // Not logged: this is inside a log call already.
      readable = false;
    }
    return (
      crumb: _toBreadcrumb(record),
      session: session,
      readable: readable,
    );
  }

  Breadcrumb _toBreadcrumb(LogRecord record) {
    final object = record.object;
    Map<String, dynamic>? context;
    var rawMapPayload = false;
    if (object is ContextLogMessage) {
      context = object.context;
    } else if (object is Map<String, dynamic>) {
      context = object;
      rawMapPayload = true;
    } else if (object is Map) {
      context = object.map((key, value) => MapEntry(key.toString(), value));
      rawMapPayload = true;
    }
    return Breadcrumb(
      timestamp: record.time.toUtc(),
      level: BgeLogLevel.fromLevel(record.level),
      loggerName: record.loggerName,
      message: rawMapPayload
          ? rawMapMessagePlaceholder
          : Redaction.redactEmailsIn(record.message),
      sanitizedContext: context == null
          ? null
          : Redaction.redactJsonFields(context, _redactedContextFields),
    );
  }
}

/// A crumb and the session it was logged in: null with no server active,
/// which is not the same as one that couldn't be read.
typedef _Entry = ({
  Breadcrumb crumb,
  BreadcrumbSession? session,
  bool readable,
});
