import 'dart:async';

import 'package:logging/logging.dart';
import 'package:observability/src/breadcrumbs/breadcrumb_session.dart';

/// The session some work started in, so that what it logs when it ends isn't
/// taken for the next session's (#1517).
///
/// A request can outlive its session: the user signs out or switches server
/// while it is out, and its failure is logged after the next session has
/// begun, naming the last one's server and household. So the work takes
/// [BreadcrumbOrigin.start] as it begins, and logs inside [run]. A record
/// from work that started in another session is in no report.
final class BreadcrumbOrigin {
  /// The session the work around this call started in, where there is some, or
  /// else the session now.
  factory BreadcrumbOrigin.start() {
    final outer = Zone.current[_zoneKey];
    return outer is BreadcrumbOrigin ? outer : BreadcrumbOrigin._now();
  }

  /// [BreadcrumbOrigin.start], for work that belongs to one server, such as a
  /// request to it. Work that starts once another server is the active one is
  /// in no report: the session then is not its own.
  ///
  /// Work that starts with no server active is marked as such, like any other.
  factory BreadcrumbOrigin.startOn(String serverId) {
    final started = BreadcrumbOrigin.start();
    final session = started._session;
    final another = session != null && session.serverId != serverId;
    return another ? unknown : started;
  }

  /// Whose trail [record] is part of: the session now, unless the work that
  /// logged it started in another.
  factory BreadcrumbOrigin.of(LogRecord record) {
    final now = BreadcrumbOrigin._now();
    // The record's zone. A log listener runs in the one it was added in.
    final started = record.zone?[_zoneKey];
    if (started is! BreadcrumbOrigin) return now;
    final same = started._readable && started._session == now._session;
    return same ? now : unknown;
  }

  factory BreadcrumbOrigin._now() {
    try {
      return BreadcrumbOrigin._(sessionSource?.call(), readable: true);
    } on Object {
      // Not logged: this can be inside a log call already.
      return unknown;
    }
  }

  const BreadcrumbOrigin._(this._session, {required this._readable});

  /// A session nothing could name. What it marks is in no report.
  static const BreadcrumbOrigin unknown = BreadcrumbOrigin._(
    null,
    readable: false,
  );

  /// Reads the session now, or null with no server active. Null until set,
  /// which reads as no server active. One for the app, as `Logger.root` is.
  ///
  /// It runs inside every log call. One that throws leaves that record's
  /// session unreadable. So does one that logs: `package:logging` refuses a
  /// record logged while another is being delivered, by throwing.
  static BreadcrumbSession? Function()? sessionSource;

  static final Object _zoneKey = Object();

  /// Null with no server active, which is not the same as not [_readable].
  final BreadcrumbSession? _session;
  final bool _readable;

  /// Runs [body], and whatever it starts, as work begun in this session.
  R run<R>(R Function() body) => runZoned(body, zoneValues: {_zoneKey: this});

  /// Whether what this marks belongs in a report from [session]: its own
  /// records, and those logged with no server active.
  bool isIn(BreadcrumbSession? session) =>
      _readable && (_session == null || _session == session);
}
