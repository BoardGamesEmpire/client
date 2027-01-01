import 'dart:convert';

const JsonEncoder _json = JsonEncoder.withIndent('  ', _asText);

/// For what JSON has no way to write, such as an infinite number.
Object? _asText(Object? value) => value.toString();

/// [value] as JSON, indented for reading.
String serverLogJson(Map<String, Object?> value) => _json.convert(value);

/// A record's fields, laid out for reading (#1527).
///
/// The parts a reader looks for first each have a place of their own, and
/// [rest] keeps everything else under its own name. A part is taken only when
/// it is of the type the server's own logger writes, so a field that isn't is
/// still there to read in [rest]: nothing is left out. An empty text stays
/// there too, as its place would show nothing.
final class ServerLogDetails {
  const ServerLogDetails._({
    required this.context,
    required this.error,
    required this.asked,
    required this.answered,
    required this.traceId,
    required this.rest,
  });

  factory ServerLogDetails.of(Map<String, Object?> fields) {
    final rest = {...fields};
    final request = _takeRequest(rest);

    return ServerLogDetails._(
      context: _take<String>(rest, 'context'),
      error: _takeError(rest),
      asked: request?.asked,
      answered: request?.answered,
      traceId: _take<String>(rest, 'trace_id'),
      rest: rest,
    );
  }

  /// The part of the code that logged it, such as `ImportService`.
  final String? context;

  /// The error it was logged with. `text` is its type, message and code, as
  /// many as there are, and null when there are none.
  final ({String? text, String? stack})? error;

  /// The request it is about: its method and path.
  final String? asked;

  /// How [asked] was answered: the status and how long it took, as many as
  /// there are. Null when there are none.
  final String? answered;

  /// [asked] and [answered] in one line.
  String? get request => asked == null ? null : [asked, ?answered].join(' · ');

  /// The trace it belongs to, for looking the rest of it up.
  final String? traceId;

  /// Every field not shown above.
  final Map<String, Object?> rest;
}

/// Takes [key] out of [from] when it is a [T], and not an empty text.
T? _take<T extends Object>(Map<String, Object?> from, String key) {
  final value = from[key];
  if (value is! T || value == '') return null;
  from.remove(key);
  return value;
}

/// Runs [take] on a copy of the object at [key] in [from], and puts back what
/// it leaves. An object it takes nothing from stays as it is, an empty one
/// included.
R? _takeFrom<R extends Object>(
  Map<String, Object?> from,
  String key,
  R? Function(Map<String, Object?> object) take,
) {
  final value = from[key];
  if (value is! Map) return null;
  final object = {
    for (final MapEntry(:key, :value) in value.entries) '$key': value,
  };
  final taken = take(object);
  if (taken == null) return null;
  if (object.isEmpty) {
    from.remove(key);
  } else {
    from[key] = object;
  }
  return taken;
}

({String? text, String? stack})? _takeError(Map<String, Object?> from) =>
    _takeFrom(from, 'err', (error) {
      final type = _take<String>(error, 'type');
      final message = _take<String>(error, 'message');
      final code = _take<String>(error, 'code') ?? _take<num>(error, 'code');
      final stack = _take<String>(error, 'stack');
      if (type == null && message == null && code == null && stack == null) {
        return null;
      }

      final named = [?type, ?message].join(': ');
      final text = switch (code) {
        null => named,
        _ when named.isEmpty => '$code',
        _ => '$named ($code)',
      };
      return (text: text.isEmpty ? null : text, stack: stack);
    });

({String asked, String? answered})? _takeRequest(Map<String, Object?> from) {
  final asked = _takeFrom(from, 'req', (request) {
    // Neither without the other.
    if ((request['method'], request['url'])
        case (final String method, final String url)
        when method.isNotEmpty && url.isNotEmpty) {
      request
        ..remove('method')
        ..remove('url');
      return '$method $url';
    }
    return null;
  });
  if (asked == null) return null;

  final status = _takeFrom(
    from,
    'res',
    (response) => _take<int>(response, 'statusCode'),
  );
  final duration = switch (from['responseTime']) {
    final num duration when duration.isFinite => duration.round(),
    _ => null,
  };
  if (duration != null) from.remove('responseTime');

  final answered = [
    if (status != null) '$status',
    if (duration != null) '$duration ms',
  ].join(' · ');
  return (asked: asked, answered: answered.isEmpty ? null : answered);
}
