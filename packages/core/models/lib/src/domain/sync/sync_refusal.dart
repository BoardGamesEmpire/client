import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:models/src/domain/common/quota_refusal.dart';

/// Why the server refused a change parked in the sync queue (#1498).
///
/// It holds what a screen can word and no more: never the server's message or
/// a URL.
final class SyncRefusal extends Equatable {
  const SyncRefusal({
    this.status,
    this.code,
    this.quota,
    this.inviteeId,
    this.firstSend = false,
  });

  /// The HTTP status, or null for a refusal with none.
  final int? status;

  /// The server's code for the refusal, when the app knows it.
  final String? code;

  /// The limit that refused the change, or null when none did.
  final QuotaRefusal? quota;

  /// For a refused event create: the invitee the server named, by id (#590).
  final String? inviteeId;

  /// For a refused event create: whether it was refused on the send made as
  /// it was queued, which the user waited for, and not on a later one (#590).
  /// Such a create has yet to be counted in analytics (#976).
  final bool firstSend;

  /// The refusal as the queue stores it: a JSON object without the nulls. A
  /// limit that named nothing is stored under its code, which is all that
  /// reads it back as one.
  String encode() => jsonEncode({
    'status': ?status,
    'code':
        ?(code ?? (quota == const QuotaRefusal() ? QuotaRefusal.code : null)),
    'resource': ?quota?.resource,
    'scope': ?quota?.scope,
    'limit': ?quota?.limit,
    'invitee_id': ?inviteeId,
    if (firstSend) 'first_send': true,
  });

  /// The refusal [text] holds, or null for null, for text that isn't a JSON
  /// object, and for one with no field this build reads. Never throws: a
  /// damaged value, or a newer build's, must not hide its change. A value of
  /// the wrong type is read as absent, and so is a limit below 0.
  static SyncRefusal? decode(String? text) {
    if (text == null) return null;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?>) return null;
    final status = _read<int>(json, 'status');
    final code = _read<String>(json, 'code');
    final resource = _read<String>(json, 'resource');
    final scope = _read<String>(json, 'scope');
    final limit = switch (json['limit']) {
      final int limit when limit >= 0 => limit,
      _ => null,
    };
    final inviteeId = _read<String>(json, 'invitee_id');
    // A limit that named nothing is stored as its code alone. The status
    // alone isn't one: a proxy's 402 has no code.
    final limited =
        code == QuotaRefusal.code ||
        resource != null ||
        scope != null ||
        limit != null;
    if (status == null && code == null && !limited && inviteeId == null) {
      return null;
    }
    return SyncRefusal(
      status: status,
      code: code,
      quota: limited
          ? QuotaRefusal(resource: resource, scope: scope, limit: limit)
          : null,
      inviteeId: inviteeId,
      firstSend: json['first_send'] == true,
    );
  }

  static T? _read<T>(Map<String, Object?> json, String key) {
    final value = json[key];
    return value is T ? value : null;
  }

  @override
  List<Object?> get props => [status, code, quota, inviteeId, firstSend];

  /// Leaves out [inviteeId]: a printed object can reach a log or a crash
  /// report.
  @override
  String toString() =>
      'SyncRefusal(status: $status, code: $code, limit: ${quota != null})';
}

/// [SyncRefusal] in an entry's JSON, as the text [SyncRefusal.encode] writes.
class SyncRefusalConverter implements JsonConverter<SyncRefusal?, String?> {
  const SyncRefusalConverter();

  @override
  SyncRefusal? fromJson(String? json) => SyncRefusal.decode(json);

  @override
  String? toJson(SyncRefusal? object) => object?.encode();
}
