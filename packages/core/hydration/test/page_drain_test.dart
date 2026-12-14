import 'package:hydration/hydration.dart';
import 'package:network_interface/network_interface.dart';
import 'package:test/test.dart';

/// A page of [items] numbered [page], in a list of [totalPages] pages.
PaginatedResult<String> _page(
  int page,
  List<String> items, {
  required bool hasMore,
  int totalPages = 3,
}) => PaginatedResult(
  items: items,
  meta: PaginationMeta(
    page: page,
    limit: 2,
    total: 6,
    totalPages: totalPages,
    hasMore: hasMore,
  ),
);

void main() {
  late List<int> fetched;
  late List<int> taken;

  setUp(() {
    fetched = [];
    taken = [];
  });

  Future<bool> take(PaginatedResult<String> result, int page) async {
    taken.add(page);
    return true;
  }

  test('one page that says it is the last ends PagesLast(page 1) after '
      'take', () async {
    final end = await drainPages<String>(
      fetch: (page) async {
        fetched.add(page);
        return _page(page, ['a'], hasMore: false, totalPages: 1);
      },
      take: take,
    );

    expect(end, isA<PagesLast<String>>());
    final last = end as PagesLast<String>;
    expect(last.page, 1);
    expect(last.result.items, ['a']);
    expect(fetched, [1]);
    expect(taken, [1]);
  });

  test('follows hasMore to the last page', () async {
    final end = await drainPages<String>(
      fetch: (page) async {
        fetched.add(page);
        return _page(page, ['p$page'], hasMore: page < 3);
      },
      take: take,
    );

    expect(taken, [1, 2, 3]);
    expect(fetched, [1, 2, 3]);
    expect(end, isA<PagesLast<String>>());
    expect((end as PagesLast<String>).page, 3);
  });

  test('a fetch that throws ends PagesFetchFailed with its page and error, '
      'and takes nothing more', () async {
    final end = await drainPages<String>(
      fetch: (page) async {
        fetched.add(page);
        if (page == 2) throw ArgumentError('bad page');
        return _page(page, ['p$page'], hasMore: true);
      },
      take: take,
    );

    expect(end, isA<PagesFetchFailed<String>>());
    final failed = end as PagesFetchFailed<String>;
    expect(failed.page, 2);
    expect(failed.error, isA<ArgumentError>());
    expect(failed.stackTrace, isNotNull);
    expect(taken, [1]);
    expect(fetched, [1, 2]);
  });

  test('take saying stop ends PagesStopped before hasMore is read', () async {
    final end = await drainPages<String>(
      fetch: (page) async {
        fetched.add(page);
        return _page(page, ['p$page'], hasMore: true);
      },
      take: (result, page) async {
        taken.add(page);
        return false;
      },
    );

    expect(end, isA<PagesStopped<String>>());
    expect((end as PagesStopped<String>).page, 1);
    expect(fetched, [1]);
    expect(taken, [1]);
  });

  test('hasMore past totalPages ends PagesOverran without running '
      'pastPageOne', () async {
    var pastPageOneRan = false;

    final end = await drainPages<String>(
      fetch: (page) async {
        fetched.add(page);
        return _page(page, ['p$page'], hasMore: true, totalPages: 1);
      },
      take: take,
      pastPageOne: (pageOne) async {
        pastPageOneRan = true;
        return true;
      },
    );

    expect(end, isA<PagesOverran<String>>());
    final overran = end as PagesOverran<String>;
    expect(overran.page, 1);
    expect(overran.result.items, ['p1']);
    expect(pastPageOneRan, isFalse);
    expect(fetched, [1]);
  });

  group('pastPageOne', () {
    test('runs once, for page 1, before page 2 is asked for', () async {
      final seen = <String>[];

      await drainPages<String>(
        fetch: (page) async {
          seen.add('fetch $page');
          return _page(page, ['p$page'], hasMore: page < 3);
        },
        take: (result, page) async {
          seen.add('take $page');
          return true;
        },
        pastPageOne: (pageOne) async {
          seen.add('pastPageOne ${pageOne.meta.page}');
          return true;
        },
      );

      expect(seen, [
        'fetch 1',
        'take 1',
        'pastPageOne 1',
        'fetch 2',
        'take 2',
        'fetch 3',
        'take 3',
      ]);
    });

    test(
      'returning false stops the walk, and page 2 is never fetched',
      () async {
        final end = await drainPages<String>(
          fetch: (page) async {
            fetched.add(page);
            return _page(page, ['p$page'], hasMore: true);
          },
          take: take,
          pastPageOne: (pageOne) async => false,
        );

        expect(end, isA<PagesStopped<String>>());
        expect((end as PagesStopped<String>).page, 1);
        expect(fetched, [1]);
      },
    );

    test('is not run for a page 1 that is the last', () async {
      var ran = false;

      await drainPages<String>(
        fetch: (page) async =>
            _page(page, ['a'], hasMore: false, totalPages: 1),
        take: take,
        pastPageOne: (pageOne) async {
          ran = true;
          return true;
        },
      );

      expect(ran, isFalse);
    });
  });
}
