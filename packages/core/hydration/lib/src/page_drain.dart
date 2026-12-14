import 'package:network_interface/network_interface.dart';

/// How a page walk ended (#783).
sealed class PagesEnd<T> {
  const PagesEnd();
}

/// A page's request threw; nothing after it was asked for.
final class PagesFetchFailed<T> extends PagesEnd<T> {
  const PagesFetchFailed({
    required this.page,
    required this.error,
    required this.stackTrace,
  });

  /// The page whose request threw.
  final int page;
  final Object error;
  final StackTrace stackTrace;
}

/// The hydrator's page step said stop.
final class PagesStopped<T> extends PagesEnd<T> {
  const PagesStopped({required this.page});

  /// The page whose step said stop.
  final int page;
}

/// A page said it was the last (`hasMore: false`), after the hydrator's page
/// step took it.
final class PagesLast<T> extends PagesEnd<T> {
  const PagesLast({required this.result, required this.page});

  /// The last page, as it came back.
  final PaginatedResult<T> result;
  final int page;
}

/// A page said there was another past the server's own `totalPages`, which
/// is not an answer to follow.
final class PagesOverran<T> extends PagesEnd<T> {
  const PagesOverran({required this.result, required this.page});

  /// The page that claimed another, as it came back.
  final PaginatedResult<T> result;
  final int page;
}

/// Reads pages from 1, following `hasMore`, and hands each to [take] (#783).
///
/// The page loop the hydrators shared copies of: it asks for a page, hands
/// it over, and goes on only while the page says there is more. What stays
/// with the hydrator is everything about its data: its session check, its
/// writes, its purge, its outcomes and its log wording. This only says how
/// the walk ended.
///
/// Never throws: a throwing [fetch] ends as [PagesFetchFailed], and [take]
/// and [pastPageOne] must not throw. Any throw from [fetch] counts, not only
/// a data source's own exceptions: one validates paging locally and throws an
/// `ArgumentError` before it spends a round trip.
///
/// The order per page is fixed:
///
/// 1. [fetch];
/// 2. [take], and a `false` ends [PagesStopped];
/// 3. a page that is not followed by more ends [PagesLast];
/// 4. a page that says more past the server's own `totalPages` ends
///    [PagesOverran];
/// 5. for page 1, [pastPageOne], and a `false` ends [PagesStopped];
/// 6. the next page.
Future<PagesEnd<T>> drainPages<T>({
  required Future<PaginatedResult<T>> Function(int page) fetch,

  /// Writes one page; false stops the walk ([PagesStopped]).
  required Future<bool> Function(PaginatedResult<T> result, int page) take,

  /// Runs once, for page 1, after its past-the-last-page check and before
  /// page 2 is asked for; false stops the walk.
  Future<bool> Function(PaginatedResult<T> pageOne)? pastPageOne,
}) async {
  var page = 1;
  while (true) {
    final PaginatedResult<T> result;
    try {
      result = await fetch(page);
    } on Object catch (error, stackTrace) {
      return PagesFetchFailed(
        page: page,
        error: error,
        stackTrace: stackTrace,
      );
    }

    if (!await take(result, page)) return PagesStopped(page: page);

    if (!result.meta.hasMore) return PagesLast(result: result, page: page);

    // A `hasMore` past the server's own last page is a response that
    // contradicts itself, and following it could walk for ever.
    if (page >= result.meta.totalPages) {
      return PagesOverran(result: result, page: page);
    }

    if (page == 1 && pastPageOne != null && !await pastPageOne(result)) {
      return PagesStopped(page: page);
    }

    page++;
  }
}
