import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:observability/src/logging/bge_log_level.dart';

part 'breadcrumb.freezed.dart';
part 'breadcrumb.g.dart';

/// A captured log record, sanitised and frozen for inclusion in a
/// feedback report (issue #8).
///
/// Produced by the BreadcrumbBuffer from `LogRecord`s; never constructed
/// from raw user input. By the time a record becomes a [Breadcrumb] its
/// [message] has been through email-pattern masking and its
/// [sanitizedContext] through key-based field redaction — PII can't sneak
/// into a buffered crumb via a forgotten `info` call.
///
/// The JSON shape is the wire shape: a report sends these as its
/// `breadcrumbs`, which the backend reads as `BreadcrumbDto`. A queued report
/// is stored in the same shape. That DTO documents the time as UTC, so
/// [timestamp] is written in UTC (#623).
@freezed
abstract class Breadcrumb with _$Breadcrumb {
  const factory Breadcrumb({
    /// When the underlying record was emitted, in UTC.
    ///
    /// A report queued before #623 holds times with no zone. Those decode as
    /// local, and are converted when they are written out again.
    @JsonKey(toJson: _utcIso8601) required DateTime timestamp,

    /// The record's level, collapsed onto the BGE five-level scheme.
    required BgeLogLevel level,

    /// Hierarchical name of the emitting logger (e.g.
    /// `bge.storage.sync_queue`).
    required String loggerName,

    /// The log message, post email-pattern masking.
    required String message,

    /// The structured context map, post key-based redaction. Null when
    /// the record carried no context.
    Map<String, dynamic>? sanitizedContext,
  }) = _Breadcrumb;

  factory Breadcrumb.fromJson(Map<String, dynamic> json) =>
      _$BreadcrumbFromJson(json);
}

String _utcIso8601(DateTime time) => time.toUtc().toIso8601String();
