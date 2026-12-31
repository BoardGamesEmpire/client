import 'package:dio/dio.dart';
import 'package:observability/observability.dart';

/// Where a request's [RequestOptions.extra] keeps its [BreadcrumbOrigin].
const String _originKey = 'bge.breadcrumb_origin';

/// Keeps the session [options]' request starts in, for [requestOrigin]
/// (#1517). The first interceptor to see a request decides it: one that waits
/// before passing the request on would otherwise lose the session it began in.
void keepRequestOrigin(RequestOptions options) =>
    options.extra.putIfAbsent(_originKey, BreadcrumbOrigin.start);

/// The session [options]' request started in, to log its end under. A request
/// [keepRequestOrigin] never saw can't say, so its line is in no report.
BreadcrumbOrigin requestOrigin(RequestOptions options) =>
    switch (options.extra[_originKey]) {
      final BreadcrumbOrigin origin => origin,
      _ => BreadcrumbOrigin.unknown,
    };
