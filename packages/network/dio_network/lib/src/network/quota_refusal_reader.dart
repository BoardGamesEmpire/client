import 'package:dio_network/src/network/api_error_envelope.dart';
import 'package:dio_network/src/network/remote_failure.dart';
import 'package:models/domain.dart';

/// The limit [refusal] hit, or null when it is not a limit: any status but a
/// 402, or a 402 that is not the API's own, such as a proxy's (#1498).
///
/// A 402 that names nothing is still a limit, with every field null.
QuotaRefusal? readQuotaRefusal(RemoteRefusal refusal) {
  if (refusal.status != 402 || !refusal.fromApi) return null;
  final body = probeJsonBody(refusal.body);
  return QuotaRefusal(
    resource: apiErrorField(body, 'resource'),
    scope: apiErrorField(body, 'scope'),
    limit: _count(body is Map ? body['limit'] : null),
  );
}

/// [value] as a count, sent as a number or as its digits, or null.
int? _count(Object? value) {
  final count = switch (value) {
    final int number => number,
    final String digits => int.tryParse(digits, radix: 10),
    _ => null,
  };
  return count == null || count < 0 ? null : count;
}
