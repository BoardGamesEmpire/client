import 'package:dio/dio.dart';
import 'package:observability/observability.dart';

/// Where a request's [RequestOptions.extra] keeps its [BreadcrumbOrigin].
const String _originKey = 'bge.breadcrumb_origin';

/// Keeps the session [options]' request starts in, for [requestOrigin]
/// (#1517). The first interceptor to see a request decides it: one that waits
/// before passing the request on would otherwise lose the session it began in.
///
/// [serverId] is the server the request goes to. One sent while another server
/// is active is in no report ([BreadcrumbOrigin.startOn]). Null where there is
/// only one server, as on web.
void keepRequestOrigin(RequestOptions options, {String? serverId}) =>
    options.extra.putIfAbsent(
      _originKey,
      () => serverId == null
          ? BreadcrumbOrigin.start()
          : BreadcrumbOrigin.startOn(serverId),
    );

/// The session [options]' request started in, to log its end under. A request
/// [keepRequestOrigin] never saw can't say, so its line is in no report.
BreadcrumbOrigin requestOrigin(RequestOptions options) =>
    switch (options.extra[_originKey]) {
      final BreadcrumbOrigin origin => origin,
      _ => BreadcrumbOrigin.unknown,
    };
